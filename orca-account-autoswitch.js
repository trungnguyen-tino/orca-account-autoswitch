'use strict';
// Auto-switch the Claude account every Orca pane uses by usage %, business hours and priority.
// Run with Orca's bundled Node: ELECTRON_RUN_AS_NODE=1 /Applications/Orca.app/Contents/MacOS/Orca orca-account-autoswitch.js [--dry-run | --restore-system-default]
// Orca is kept on "System default" so every pane starts on one shared login (~/.claude); switching
// moves an account's login into it (shared-login-slot.js), so running sessions follow without a restart.
// Sessions still pinned to an old profile folder get another account hosted there when they hit a limit.
// Uses Orca's internal runtime RPC (accounts.list / accounts.selectClaude), not a public API:
// any unexpected response leaves the account untouched.
const fs = require('node:fs');
const path = require('node:path');
// Orca 1.4.279 moved this from out/cli/runtime-client.js (same class and call() API).
const { RuntimeClient } = require('/Applications/Orca.app/Contents/Resources/app.asar.unpacked/out/cli/runtime/client.js');
const { decideSwitch, firstAvailable, sameUsageWindow, applyUsageFloors, ruleMatches, inRotation, isBusinessHours, effectiveUsedPercent, isStale, usageWindows } = require('./pick-next-account');
const { nextAccountToPrime, nextLoginToRefresh, LOGIN_REFRESH_MARGIN_MS, runHello, primeRecord } = require('./prime-reset-windows');
const slot = require('./shared-login-slot');
const { findStuckPanes, resumePanes, SHARED_SESSIONS_DIR } = require('./resume-stuck-panes');
const { findStuckBackgroundSessions, accountIdsResettingAt } = require('./stuck-background-sessions');
const { writeHistorySummary } = require('./usage-history');
const { runAgyAutoswitch } = require('./agy-autoswitch');

const dryRun = process.argv.includes('--dry-run');
const restore = process.argv.includes('--restore-system-default');
const STATE_PATH = path.join(__dirname, 'state.json');
const PRIMES_PATH = path.join(__dirname, 'primes.json');
const SWITCH_REQUEST_PATH = path.join(__dirname, 'switch-request.json');
const REFRESH_REQUEST_PATH = path.join(__dirname, 'refresh-request.json');
const LOG_PATH = path.join(require('node:os').homedir(), 'Library/Logs/orca-account-autoswitch.log');
const LOGIN_REFRESH_PATH = path.join(__dirname, 'login-refresh.json');
const LOGIN_RETRY_MS = 30 * 60_000;
const REQUEST_TTL_MS = 10 * 60_000;
// Claude Code caches its Keychain read for 30 s: stuck panes are prompted only once the new login shows.
const RESUME_DELAY_MS = 35_000;
// After a login moved, its panes keep the old limit notice on screen for a while: no second move
// for the same login is triggered by that notice until this has passed.
const RESCUE_COOLDOWN_MS = 10 * 60_000;

function log(tag, message) {
  const ts = new Date().toLocaleString('sv-SE'); // "YYYY-MM-DD HH:MM:SS" local time
  console.log(`${ts} [${tag}] ${message}`);
}

/** tmp + rename so readers (the menu bar app, the next run) never see a partial file. */
function writeJson(file, data) {
  fs.writeFileSync(`${file}.tmp`, JSON.stringify(data, null, 2));
  fs.renameSync(`${file}.tmp`, file);
}

/** Last-run snapshot for the menu bar app. */
function writeState(state) {
  writeJson(STATE_PATH, { updatedAt: Date.now(), ...state });
}

function readPrimes() {
  try {
    return JSON.parse(fs.readFileSync(PRIMES_PATH, 'utf8'));
  } catch {
    return {};
  }
}

const accountName = (a) => (a ? `${a.email} (${a.organizationName})` : 'không có');
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
const fresher = (a, b) => ((a?.updatedAt ?? 0) >= (b?.updatedAt ?? 0) ? a : b);

/**
 * One-shot requests from the menu bar app: switch-request.json ({ accountId, requestedAt }) for
 * "Dùng acc này", refresh-request.json ({ requestedAt }) for "Làm mới số liệu". Taken (and removed)
 * here; requests older than REQUEST_TTL_MS are dropped. A dry run only peeks.
 */
function takeRequest(file, now) {
  let request;
  try {
    request = JSON.parse(fs.readFileSync(file, 'utf8'));
  } catch {
    return null;
  }
  if (!dryRun) fs.rmSync(file, { force: true });
  return now - (request.requestedAt ?? 0) < REQUEST_TTL_MS ? request : null;
}

/** Orca back on System default (accountId null): new panes start on the shared login. */
async function selectSystemDefault(client) {
  const { result } = await client.call('accounts.selectClaude', { accountId: null });
  if (result?.activeAccountId !== null) {
    throw new Error(`Orca không về System default (active = ${result?.activeAccountId})`);
  }
}

/**
 * Panes stopped at a usage limit, or none this run when Orca's CLI does not answer in time (Orca busy or
 * just restarted: 21/11 10:32 and 11:53 `orca terminal list` timed out and the whole run failed, blanking
 * the menu bar). The pane check alone is never allowed to stop a run.
 */
function stuckPanesOrNone(sessionsDir) {
  try {
    return findStuckPanes(sessionsDir);
  } catch (err) {
    log('pane-error', `không đọc được pane qua orca CLI (${`${err.code ?? ''} ${err.message}`.trim()}) — lượt này bỏ qua bước dò pane`);
    return [];
  }
}

/**
 * Background sessions stopped at a usage limit, with the accounts whose window resets at the time their
 * notice names (stuck-background-sessions.js): shown in the menu bar, logged once when first seen. A
 * switch cannot reach them. Never allowed to stop a run.
 */
function stuckBackgroundSessions(accounts, windows) {
  let found;
  try {
    found = findStuckBackgroundSessions().map((s) => ({ ...s, accountIds: accountIdsResettingAt(s.notice, windows) }));
  } catch (err) {
    log('bg-error', `không đọc được phiên nền (${err.message})`);
    return [];
  }
  let seen = [];
  try {
    seen = JSON.parse(fs.readFileSync(STATE_PATH, 'utf8')).backgroundStuck ?? [];
  } catch {
    // first run, or the last one failed
  }
  for (const s of found) {
    if (seen.some((x) => x.sessionId === s.sessionId && x.notice === s.notice)) continue;
    const who = s.accountIds.map((id) => accountName(accounts.find((a) => a.id === id))).join(' / ') || 'acc không rõ';
    log('bg-stuck', `phiên nền "${s.name}" (${s.cwd}) kẹt hạn mức của ${who}: ${s.notice} — đổi acc không tới phiên nền; `
      + `dừng nó trong \`claude agents\` rồi mở lại trong pane thường: cd '${s.cwd}' && claude -r ${s.sessionId}`);
  }
  return found;
}

/** Moves `toId` into the shared login, then prompts the panes that stopped at the old account's limit. */
async function switchShared({ client, sharedState, accounts, toId, orcaActiveId }) {
  await slot.moveIntoShared(sharedState, accounts, toId);
  if (orcaActiveId !== null) await selectSystemDefault(client);
  await sleep(RESUME_DELAY_MS);
  const resumed = resumePanes(stuckPanesOrNone(SHARED_SESSIONS_DIR));
  if (resumed.length) log('resume', `gõ tiếp vào ${resumed.length} pane: ${resumed.join(' | ')}`);
  return resumed.length ? ` · gõ tiếp ${resumed.length} pane` : '';
}

/**
 * Old profile folders with running sessions (opened before the shared login, or while an account was
 * picked in Orca): a folder whose panes are stopped at a usage limit hosts the next available account
 * and its panes are prompted to go on; a folder with no session left gets its owner's login back.
 */
async function tendOldProfiles({ sharedState, accounts, busyOwners, usageById, config, now }) {
  const byId = (id) => accounts.find((a) => a.id === id);
  for (const ownerId of Object.keys(sharedState.hosted ?? {})) {
    if (busyOwners.has(ownerId)) continue;
    if (dryRun) {
      log('dry-run', `sẽ trả login gốc cho khe cũ của ${accountName(byId(ownerId))}`);
      continue;
    }
    await slot.releaseOldProfile(sharedState, accounts, ownerId);
    log('release', `khe cũ của ${accountName(byId(ownerId))} hết phiên chạy → trả lại login gốc`);
  }
  for (const ownerId of busyOwners) {
    const hosted = sharedState.hosted?.[ownerId];
    if (hosted && !dryRun) {
      const note = await slot.syncHosted(sharedState, accounts, ownerId);
      if (note) {
        slot.writeState(sharedState);
        log('sync', `khe cũ của ${accountName(byId(ownerId))}: ${note}`);
      }
    }
    const inUse = [sharedState.liveAccountId, ownerId, ...Object.values(sharedState.hosted ?? {}).map((h) => h.liveAccountId)];
    // A hosted account at its cap moves out before its sessions stop, as on the shared login.
    if (hosted) {
      const others = new Set([...inUse, ...busyOwners].filter((id) => id !== hosted.liveAccountId));
      const atCap = decideSwitch({ accounts, activeAccountId: hosted.liveAccountId, usageById, config, now, busyIds: others });
      if (atCap.action === 'switch') {
        if (dryRun) {
          log('dry-run', `sẽ đổi khe cũ của ${accountName(byId(ownerId))}: ${atCap.reason}`);
        } else {
          await slot.hostInOldProfile(sharedState, accounts, ownerId, atCap.toId);
          log('switch', `khe cũ của ${accountName(byId(ownerId))}: ${atCap.reason}`);
        }
        continue;
      }
    }
    if (hosted && now - hosted.movedAt < RESCUE_COOLDOWN_MS) continue;
    const stuck = stuckPanesOrNone(path.join(slot.profileHome(ownerId), 'sessions'));
    if (stuck.length === 0) continue;

    const pick = firstAvailable({ accounts, usageById, config, now, excludeIds: new Set(inUse), busyIds: busyOwners });
    const who = `khe cũ của ${accountName(byId(ownerId))} (${stuck.length} pane hết hạn mức)`;
    if (!pick.account) {
      log('stay', `${who}: không còn acc khả dụng [${pick.skipped.join('; ')}]`);
      continue;
    }
    if (dryRun) {
      log('dry-run', `sẽ cho ${who} dùng ${pick.reason}`);
      continue;
    }
    await slot.hostInOldProfile(sharedState, accounts, ownerId, pick.account.id);
    await sleep(RESUME_DELAY_MS);
    const resumed = resumePanes(stuck);
    log('rescue', `${who} → ${pick.reason} · gõ tiếp ${resumed.length} pane: ${resumed.join(' | ')}`);
  }
}

/**
 * Starts the next 5h window of at most one idle account per run (prime-reset-windows.js), as that
 * account itself through its own profile folder. Accounts in use on a login, and owners whose folder
 * hosts another account, are never primed.
 */
function primeResetWindow({ accounts, skipIds, usageById, config, primes, now }) {
  const idle = accounts.filter((a) => !skipIds.has(a.id));
  const account = nextAccountToPrime({ accounts: idle, usageById, config, primes, now });
  if (!account) return false;
  const name = accountName(account);
  if (dryRun) {
    log('dry-run', `sẽ mồi khung 5h: ${name}`);
    return true;
  }

  const hello = runHello(slot.profileHome(account.id));
  primes[account.id] = primeRecord(hello, now);
  writeJson(PRIMES_PATH, primes);
  const until = (ms) => new Date(ms).toLocaleTimeString('vi-VN', { hour: '2-digit', minute: '2-digit' });
  if (hello.ok) log('prime', `${name}: đã gửi hello, khung 5h mới reset lúc ${until(primes[account.id].resetsAt)}`);
  else log('prime-error', `${name}: ${hello.error} — thử lại lúc ${until(primes[account.id].retryAt)}`);
  return true;
}

/**
 * Keeps idle accounts in rotation signed in: at most one per run, the login running out first gets a
 * hello as that account (prime-reset-windows.js nextLoginToRefresh), which makes Claude Code refresh it
 * in the account's own profile folder. Accounts out of rotation get no automatic request (Sếp 24/10):
 * their login lapses and shows LỖI until rotation is switched back on. A login that did not come back
 * is retried after LOGIN_RETRY_MS.
 */
function keepLoginFresh({ accounts, skipIds, primes, config, now }) {
  let attempts = {};
  try {
    attempts = JSON.parse(fs.readFileSync(LOGIN_REFRESH_PATH, 'utf8'));
  } catch {
    // no attempt failed yet
  }
  const logins = [];
  for (const account of accounts) {
    if (skipIds.has(account.id) || account.needsSignIn || (attempts[account.id]?.retryAt ?? 0) > now) continue;
    const rule = config.priority.find((r) => ruleMatches(r, account));
    if (!rule || !inRotation(rule, now)) continue;
    try {
      logins.push({ account, expiresAt: slot.ownLoginExpiresAt(account.id) });
    } catch {
      // Keychain item unreadable this time
    }
  }
  const account = nextLoginToRefresh(logins, now);
  if (!account) return;
  const name = accountName(account);
  if (dryRun) return log('dry-run', `sẽ làm mới đăng nhập: ${name}`);

  const hello = runHello(slot.profileHome(account.id));
  if (hello.ok) {
    primes[account.id] = primeRecord(hello, now);
    writeJson(PRIMES_PATH, primes);
  }
  const expiresAt = slot.ownLoginExpiresAt(account.id);
  if (expiresAt && expiresAt - Date.now() > LOGIN_REFRESH_MARGIN_MS) {
    delete attempts[account.id];
    log('login', `${name}: đã làm mới đăng nhập (còn ${Math.round((expiresAt - Date.now()) / 3_600_000)} giờ)`);
  } else {
    attempts[account.id] = { failedAt: now, retryAt: now + LOGIN_RETRY_MS, error: hello.error ?? null };
    log('login-error', `${name}: chưa làm mới được đăng nhập (${hello.error ?? 'không rõ'}) — thử lại sau 30 phút; nếu vẫn lỗi thì đăng nhập lại acc này trong Orca`);
  }
  writeJson(LOGIN_REFRESH_PATH, attempts);
}

async function main() {
  const config = JSON.parse(fs.readFileSync(path.join(__dirname, 'config.json'), 'utf8'));
  const client = new RuntimeClient();
  const sharedState = slot.readState();

  // Every account's usage is re-read only every 5 minutes: once a minute for 13 accounts got Anthropic's
  // usage endpoint answering "rate limited" (24/10). Orca keeps refreshing the account in use itself.
  // "Làm mới số liệu" in the menu bar asks for a re-read right away.
  const refreshAsked = takeRequest(REFRESH_REQUEST_PATH, Date.now()) !== null;
  const { result } = await client.call('accounts.list', { refreshUsage: refreshAsked || new Date().getMinutes() % 5 === 0 });
  if (refreshAsked) log('refresh', 'đọc lại usage mọi acc theo yêu cầu trên menubar');
  const { accounts, activeAccountId: orcaActiveId } = result.claude;
  // "Lịch sử theo ngày" for the menu bar, rebuilt from this log; never allowed to stop a run.
  if (!dryRun) {
    try {
      writeHistorySummary({ logPath: LOG_PATH, accounts, now: Date.now() });
    } catch (err) {
      log('history-error', err.message);
    }
  }
  if (restore) {
    await slot.restoreSystemDefault(sharedState, accounts);
    return log('restore', 'System default (~/.claude) đã nhận lại login gốc; chọn acc trong Orca để xoay lại');
  }

  const usageById = new Map(result.rateLimits.inactiveClaudeAccounts.map((x) => [x.accountId, x.rateLimits]));
  // Orca reads an old profile folder's usage with the login it holds: a reading taken after the last
  // move there is the hosted account's own; an older one still belongs to the previous account.
  for (const [ownerId, hosted] of Object.entries(sharedState.hosted ?? {})) {
    const viaOwner = usageById.get(ownerId);
    if ((viaOwner?.updatedAt ?? 0) > hosted.movedAt) {
      usageById.set(hosted.liveAccountId, fresher(viaOwner, usageById.get(hosted.liveAccountId)));
    }
    usageById.delete(ownerId);
  }
  // On System default Orca reads the shared login, i.e. the live account; a reading taken before the
  // last move still belongs to the previous account. So can a later one, from a session still finishing
  // with the previous login (24/10 16:09: 18% read as 95% → needless switch): the live account's own
  // profile item holds the same login, and a reading whose 5h window differs from it is dropped.
  const activeLimits = result.rateLimits.claude;
  const provenance = activeLimits?.usageMetadata?.authProvenance;
  if (orcaActiveId === null && sharedState.liveAccountId && !provenance?.startsWith('managed:')
    && (activeLimits?.updatedAt ?? 0) > sharedState.movedAt
    && sameUsageWindow(activeLimits, usageById.get(sharedState.liveAccountId), Date.now())) {
    usageById.set(sharedState.liveAccountId, activeLimits);
  }
  // Usage only grows inside a 5h window: the highest % seen per account stays its lower bound until the
  // window resets, so a stale reading cannot bring back an account that just ran dry (applyUsageFloors).
  const floored = applyUsageFloors(usageById, sharedState.floors, Date.now());
  for (const [id, limits] of floored.usageById) usageById.set(id, limits);
  sharedState.floors = floored.floors;
  if (!dryRun) slot.writeState(sharedState);

  const now = Date.now();
  // Owners whose own profile folder still runs sessions, and accounts hosted in such folders.
  const busyOwners = slot.busyAccountIds(accounts.map((a) => a.id));
  const hostedIds = Object.values(sharedState.hosted ?? {}).map((h) => h.liveAccountId);
  const busyIds = new Set([...busyOwners, ...hostedIds]);
  // Keyed by Orca account id: one email can be several accounts (one per organization). `plan` (team,
  // max_5x, pro…) tells the plans apart in the menu bar; owners lending their folder keep theirs parked.
  const lentIds = new Set(Object.keys(sharedState.hosted ?? {}));
  const accountList = accounts.map(({ id, email, organizationUuid, organizationName }) => ({ id, email, organizationUuid, organizationName, plan: slot.ownPlan(id, lentIds.has(id)) }));
  const usage = Object.fromEntries(accounts.map((a) => [a.id, effectiveUsedPercent(usageById.get(a.id), now)]));
  const windows = Object.fromEntries(accounts.map((a) => [a.id, usageWindows(usageById.get(a.id), now)]));
  const stale = accounts.filter((a) => isStale(usageById.get(a.id), now, config.maxStaleMinutes)).map((a) => a.id);
  const primes = readPrimes();
  const backgroundStuck = stuckBackgroundSessions(accounts, windows);
  const agy = await runAgyAutoswitch({
    client,
    rateLimits: result.rateLimits,
    config,
    refreshAsked,
    dryRun,
    now,
    log,
    takeRequest
  });
  const report = (action, reason, activeAccountId) => {
    log(action, reason);
    writeState({ action, reason, activeAccountId, accounts: accountList, businessHours: isBusinessHours(now, config.businessHours), usage, stale, windows, primes, hosted: sharedState.hosted ?? {}, backgroundStuck, agy });
  };

  // A pick in the menu bar app or in Orca's own account list (or the first run after the upgrade) is a
  // hand switch: that account moves into the shared login and Orca goes back to System default.
  const switchAsked = takeRequest(SWITCH_REQUEST_PATH, now)?.accountId;
  const requestedId = accounts.some((a) => a.id === switchAsked) ? switchAsked : null;
  const pickedId = requestedId ?? orcaActiveId;
  if (pickedId !== null) {
    const picked = accounts.find((a) => a.id === pickedId);
    const busy = busyIds.has(pickedId) ? ' (acc đang dùng ở khe khác: token dùng 2 chỗ tới khi phiên đó thoát)' : '';
    const where = requestedId ? 'chọn trên menubar' : 'chọn trong Orca';
    const reason = `${where}: ${accountName(picked)} → khe chung${orcaActiveId !== null ? ', Orca về System default' : ''}${busy}`;
    if (dryRun) return report('dry-run', `sẽ ${reason}`, sharedState.liveAccountId);
    if (sharedState.liveAccountId === pickedId) {
      if (orcaActiveId !== null) await selectSystemDefault(client);
      return report('stay', reason, pickedId);
    }
    const note = await switchShared({ client, sharedState, accounts, toId: pickedId, orcaActiveId });
    return report('switch', `${reason}${note}`, pickedId);
  }

  if (config.enabled !== false) await tendOldProfiles({ sharedState, accounts, busyOwners, usageById, config, now });

  const live = accounts.find((a) => a.id === sharedState.liveAccountId);
  if (live && !dryRun) {
    const synced = await slot.syncLiveLogin(sharedState, live);
    if (synced) {
      slot.writeState(sharedState);
      log('sync', `${accountName(live)}: ${synced}`);
    }
  }

  let decision = decideSwitch({ accounts, activeAccountId: sharedState.liveAccountId, usageById, config, now, busyIds });
  // Usage readings lag: panes already stopped at the live account's limit switch it even under its cap.
  const liveRule = live && config.priority.find((r) => ruleMatches(r, live));
  if (decision.action === 'stay' && liveRule && liveRule.enabled !== false && now - sharedState.movedAt >= RESCUE_COOLDOWN_MS) {
    const stuck = stuckPanesOrNone(SHARED_SESSIONS_DIR);
    if (stuck.length) {
      const pick = firstAvailable({ accounts, usageById, config, now, excludeIds: new Set([live.id]), busyIds });
      decision = pick.account
        ? { action: 'switch', toId: pick.account.id, reason: `${accountName(live)}: ${stuck.length} pane báo hết hạn mức → ${pick.reason}` }
        : { action: 'stay', reason: `${accountName(live)}: ${stuck.length} pane báo hết hạn mức nhưng không còn acc khả dụng [${pick.skipped.join('; ')}]` };
    }
  }
  if (decision.action !== 'switch') {
    // One Orca action per run: priming only on runs that did not switch ('off' = master switch is off).
    if (decision.action === 'stay') {
      // Never a hello as an account in use on a login, or as an owner whose folder hosts another one.
      const skipIds = new Set([sharedState.liveAccountId, ...hostedIds, ...Object.keys(sharedState.hosted ?? {})]);
      const primed = config.primeResets && primeResetWindow({ accounts, skipIds, usageById, config, primes, now });
      if (!primed) keepLoginFresh({ accounts, skipIds, primes, config, now });
    }
    return report(decision.action, decision.reason, sharedState.liveAccountId);
  }
  if (dryRun) return report('dry-run', `sẽ đổi: ${decision.reason}`, sharedState.liveAccountId);

  const note = await switchShared({ client, sharedState, accounts, toId: decision.toId, orcaActiveId });
  report('switch', `${decision.reason}${note}`, decision.toId);
}

main().catch((err) => {
  const reason = `${err.code ?? ''} ${err.message}`.trim();
  log('error', reason);
  writeState({ action: 'error', reason });
  process.exitCode = 1;
});
