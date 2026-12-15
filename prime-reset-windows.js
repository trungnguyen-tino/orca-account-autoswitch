'use strict';
// Mồi khung 5h: a 5-hour window only starts at an account's first request after the previous one
// ended. Sending one tiny "hello" right after the reset starts the next window immediately instead
// of whenever the account is next used, so windows run back to back (24h / 5h ≈ 4.8 resets a day)
// and an account that runs out mid-day comes back sooner.
const { spawnSync } = require('node:child_process');
const os = require('node:os');
const path = require('node:path');
const { ruleMatches, windowUsedPercent, hasReading, inRotation } = require('./pick-next-account');

const FIVE_HOURS_MS = 5 * 3_600_000;
const RETRY_AFTER_FAILURE_MS = 15 * 60_000;
// Logins of idle accounts run out after ~8 h and Orca does not refresh them ("Claude usage has
// expired. Start Claude in this account"), so their usage turns into LỖI. A hello as the account makes
// Claude Code refresh the login in its own profile folder. Claude Code only refreshes a login with
// less than ~5 minutes left (a hello 45 minutes early refreshed nothing, 24/10), so it is sent inside
// that window; runs come about every minute, and an already expired login is refreshed as well.
const LOGIN_REFRESH_MARGIN_MS = 4 * 60_000;
const CLAUDE = path.join(os.homedir(), '.local/bin/claude'); // launchd's PATH has no ~/.local/bin
// Smallest request that still counts as using the account: Haiku, no tools, MCP, settings, hooks
// or slash commands, no transcript (~3k input tokens, a few seconds).
const HELLO_ARGS = [
  '-p', 'hello', '--model', 'haiku', '--tools', '', '--strict-mcp-config', '--setting-sources', '',
  '--no-session-persistence', '--disable-slash-commands', '--output-format', 'stream-json', '--verbose'
];

/**
 * First account, in priority order, whose 5h window is not running and that is worth priming, or null.
 * Skipped: accounts out of rotation (`enabled: false` or past their `until` date), accounts Orca reports errors for, accounts
 * whose weekly usage is already at every cap (a fresh 5h window could not be used), and accounts
 * whose last prime failed less than 15 minutes ago.
 *
 * @param {object} p
 * @param {object} p.primes  accountId -> { primedAt?, resetsAt?, retryAt?, error? } (epoch ms), from primes.json
 */
function nextAccountToPrime({ accounts, usageById, config, primes, now }) {
  for (const rule of config.priority) {
    if (!inRotation(rule, now)) continue;
    const account = accounts.find((a) => ruleMatches(rule, a));
    const limits = account && usageById.get(account.id);
    if (!hasReading(limits)) continue;
    if (windowUsedPercent(limits.weekly, now) >= Math.max(rule.capBusinessHours, rule.capOffHours)) continue;
    const prime = primes[account.id] ?? {};
    // Orca stops refreshing idle accounts, so its reset time can be older than our own prime's.
    const windowEndsAt = Math.max(limits.session?.resetsAt ?? 0, prime.resetsAt ?? 0);
    if (windowEndsAt > now || (prime.retryAt ?? 0) > now) continue;
    return account;
  }
  return null;
}

/** Reads `claude -p --output-format stream-json`: did the hello go through, and when does the 5h window end? */
function parseHelloOutput(stdout) {
  let resetsAt = null;
  let result = null;
  for (const line of stdout.split('\n')) {
    let msg;
    try {
      msg = JSON.parse(line);
    } catch {
      continue;
    }
    if (msg.type === 'rate_limit_event') {
      const info = msg.rate_limit_info ?? {};
      const seconds = info.unifiedWindows?.five_hour?.resetsAt ?? (info.rateLimitType === 'five_hour' ? info.resetsAt : null);
      if (seconds) resetsAt = seconds * 1000;
    }
    if (msg.type === 'result') result = msg;
  }
  return { ok: result?.subtype === 'success' && !result.is_error, resetsAt };
}

/**
 * Sends the hello as the account whose Orca profile folder is `configDir`: Claude Code reads the login
 * of that folder's own Keychain item, so no Orca selection changes and no running session is touched.
 */
function runHello(configDir) {
  const env = { ...process.env, CLAUDE_CONFIG_DIR: configDir };
  const run = spawnSync(CLAUDE, HELLO_ARGS, { cwd: os.tmpdir(), env, encoding: 'utf8', timeout: 45_000 });
  if (run.error) return { ok: false, resetsAt: null, error: run.error.message };
  const parsed = parseHelloOutput(run.stdout ?? '');
  return parsed.ok ? parsed : { ...parsed, error: (run.stderr || `exit ${run.status}`).trim().slice(0, 200) };
}

/** What primes.json records for one hello: when the window now ends, or when to try again. */
function primeRecord(hello, now) {
  if (hello.ok) return { primedAt: now, resetsAt: hello.resetsAt ?? now + FIVE_HOURS_MS };
  // Still rate limited: the reported reset is the next useful moment; otherwise back off.
  return { failedAt: now, error: hello.error, retryAt: hello.resetsAt > now ? hello.resetsAt : now + RETRY_AFTER_FAILURE_MS };
}

/**
 * The account whose login runs out first among those expiring within LOGIN_REFRESH_MARGIN_MS
 * (already expired included), or null.
 *
 * @param {{account: object, expiresAt: number|null}[]} logins  own-profile login expiry per account
 */
function nextLoginToRefresh(logins, now) {
  const due = logins.filter((l) => l.expiresAt != null && l.expiresAt - now < LOGIN_REFRESH_MARGIN_MS);
  due.sort((a, b) => a.expiresAt - b.expiresAt);
  return due[0]?.account ?? null;
}

module.exports = { nextAccountToPrime, nextLoginToRefresh, LOGIN_REFRESH_MARGIN_MS, parseHelloOutput, runHello, primeRecord };
