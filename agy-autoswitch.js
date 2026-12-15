'use strict';
// Auto-switch and quota snapshot for Antigravity (agy) accounts managed by Orca.
// Unlike Claude's shared Keychain slot, agy has no "System default": the native agy token file is always
// whichever saved account is selected. Switching goes through Orca's `accounts.antigravitySelect` RPC with
// `movesRunningSessions: true` so native chats switch at their next turn, new CLI sessions use the new
// account immediately, running TUI terminals are not interrupted, and Orca raises no modal prompt.
// Caps follow the Gemini model group (max of Gemini 5h and Gemini weekly); Claude/GPT buckets are included
// in `windows` for display in the menu bar app.
const fs = require('node:fs');
const path = require('node:path');
const {
  decideSwitch,
  applyUsageFloors,
  effectiveUsedPercent,
  windowUsedPercent,
  hasReading,
  isStale
} = require('./pick-next-account');

const AGY_SLOT_PATH = path.join(__dirname, 'agy-slot.json');
const AGY_SWITCH_REQUEST_PATH = path.join(__dirname, 'agy-switch-request.json');
const AGY_SELECT_TIMEOUT_MS = 90_000; // matches Orca's ANTIGRAVITY_ACCOUNT_ACTION_TIMEOUT_MS

const fresher = (a, b) => ((a?.updatedAt ?? 0) >= (b?.updatedAt ?? 0) ? a : b);
const isGeminiBucket = (b) => (b?.id ? /^gemini(?:-|$)/i.test(b.id) : /^gemini\b/i.test(b?.group ?? ''));

function pickBucketWindow(buckets, windowMinutes) {
  const matching = buckets.filter((b) => b && b.windowMinutes === windowMinutes && typeof b.usedPercent === 'number');
  if (matching.length === 0) return null;
  const top = matching.reduce((a, b) => (b.usedPercent > a.usedPercent ? b : a));
  return { usedPercent: top.usedPercent, resetsAt: top.resetsAt ?? null };
}

/**
 * Maps an Orca Antigravity rateLimits reading onto `{ session, weekly, otherSession, otherWeekly }`
 * where `session` / `weekly` are the Gemini 5h / weekly buckets (used for cap decisions and floors)
 * and `otherSession` / `otherWeekly` are the Claude & GPT 5h / weekly buckets (for display).
 */
function normalizeAgyLimits(limits) {
  if (!limits) return null;
  if (!Array.isArray(limits.buckets) || limits.buckets.length === 0) {
    return {
      ...limits,
      session: limits.session ?? null,
      weekly: limits.weekly ?? null,
      otherSession: limits.otherSession ?? null,
      otherWeekly: limits.otherWeekly ?? null
    };
  }
  const gemini = limits.buckets.filter(isGeminiBucket);
  const other = limits.buckets.filter((b) => !isGeminiBucket(b));
  const primary = gemini.length > 0 ? gemini : limits.buckets;
  return {
    ...limits,
    session: pickBucketWindow(primary, 300),
    weekly: pickBucketWindow(primary, 10080),
    otherSession: gemini.length > 0 ? pickBucketWindow(other, 300) : null,
    otherWeekly: gemini.length > 0 ? pickBucketWindow(other, 10080) : null
  };
}

/** Per-window view for the menu bar app: Gemini 5h/weekly + Claude & GPT 5h/weekly. */
function agyUsageWindows(limits, now) {
  if (!hasReading(limits)) return null;
  const view = (win) => (win ? { used: windowUsedPercent(win, now), resetsAt: win.resetsAt > now ? win.resetsAt : null } : null);
  return {
    geminiSession: view(limits.session),
    geminiWeekly: view(limits.weekly),
    otherSession: view(limits.otherSession),
    otherWeekly: view(limits.otherWeekly)
  };
}

/** Merges `rateLimits.antigravityAccounts` with the live `rateLimits.antigravity` reading and applies 5h floors. */
function buildAgyUsageMap({ accounts, rateLimits, floors, now }) {
  const raw = new Map();
  for (const entry of rateLimits?.antigravityAccounts ?? []) {
    if (entry?.accountId && entry.rateLimits) {
      raw.set(entry.accountId, normalizeAgyLimits(entry.rateLimits));
    }
  }
  const activeLimits = rateLimits?.antigravity;
  const activeId = activeLimits?.usageMetadata?.readingAccount?.accountId ?? activeLimits?.usageMetadata?.account?.id;
  if (activeId && accounts.some((a) => a.id === activeId)) {
    raw.set(activeId, fresher(normalizeAgyLimits(activeLimits), raw.get(activeId)));
  }
  return applyUsageFloors(raw, floors, now);
}

function readSlotState(slotPath) {
  try {
    return JSON.parse(fs.readFileSync(slotPath, 'utf8'));
  } catch {
    return { floors: {} };
  }
}

function writeSlotState(slotPath, state) {
  fs.writeFileSync(`${slotPath}.tmp`, JSON.stringify(state, null, 2));
  fs.renameSync(`${slotPath}.tmp`, slotPath);
}

async function selectAgyAccount(client, accountId) {
  await client.call(
    'accounts.antigravitySelect',
    { target: { runtime: 'host' }, accountId, movesRunningSessions: true },
    { timeoutMs: AGY_SELECT_TIMEOUT_MS }
  );
}

const agyLabel = (a) => (a ? (a.displayName ? `${a.email} (${a.displayName})` : a.email) : 'không có');

/**
 * Runs one Antigravity check/switch cycle and returns the `state.json.agy` snapshot.
 * Errors inside this block are logged as `[agy-error]` and never abort the main Claude run.
 */
async function runAgyAutoswitch({
  client,
  rateLimits,
  config,
  refreshAsked = false,
  dryRun = false,
  now = Date.now(),
  log = () => {},
  takeRequest = () => null,
  switchRequestPath = AGY_SWITCH_REQUEST_PATH,
  slotPath = AGY_SLOT_PATH
}) {
  try {
    let liveRateLimits = rateLimits;
    if (refreshAsked) {
      const refreshed = await client.call('accounts.list', { refreshProvider: 'antigravity' });
      liveRateLimits = refreshed?.result?.rateLimits ?? liveRateLimits;
    }
    const { result: agyList } = await client.call('accounts.antigravityList', { runtime: 'host' });
    const accounts = agyList?.accounts ?? [];
    const activeAccountId = agyList?.activeAccountId ?? agyList?.selectedAccountId ?? null;

    const slotState = readSlotState(slotPath);
    const floored = buildAgyUsageMap({ accounts, rateLimits: liveRateLimits, floors: slotState.floors, now });
    if (!dryRun) writeSlotState(slotPath, { ...slotState, floors: floored.floors });

    const usageById = floored.usageById;
    const accountList = accounts.map(({ id, email, displayName }) => ({
      id,
      email,
      ...(displayName ? { displayName } : {})
    }));
    const usage = Object.fromEntries(accounts.map((a) => [a.id, effectiveUsedPercent(usageById.get(a.id), now)]));
    const windows = Object.fromEntries(accounts.map((a) => [a.id, agyUsageWindows(usageById.get(a.id), now)]));
    const stale = accounts.filter((a) => isStale(usageById.get(a.id), now, config.maxStaleMinutes)).map((a) => a.id);

    const finish = (action, reason, currentId = activeAccountId) => {
      log(`agy-${action}`, reason);
      return { action, reason, activeAccountId: currentId, accounts: accountList, usage, stale, windows };
    };

    const switchAsked = takeRequest(switchRequestPath, now)?.accountId;
    const requested = accounts.find((a) => a.id === switchAsked);
    if (requested) {
      const reason = `chọn trên menubar: ${agyLabel(requested)}`;
      if (dryRun) return finish('dry-run', `sẽ ${reason}`);
      if (agyList?.activeAccountId === requested.id && agyList?.selectedAccountId === requested.id) {
        return finish('stay', `${reason} (đang dùng)`, requested.id);
      }
      await selectAgyAccount(client, requested.id);
      return finish('switch', reason, requested.id);
    }

    const agyConfig = {
      enabled: config.agy?.enabled === true,
      businessHours: config.businessHours,
      maxStaleMinutes: config.maxStaleMinutes,
      priority: config.agy?.priority ?? []
    };
    if (accounts.length === 0) {
      return finish(agyConfig.enabled ? 'stay' : 'off', agyConfig.enabled ? 'chưa có acc agy nào trong Orca' : 'tự đổi acc đang TẮT');
    }

    const decision = decideSwitch({ accounts, activeAccountId, usageById, config: agyConfig, now });
    if (decision.action !== 'switch') return finish(decision.action, decision.reason);
    if (dryRun) return finish('dry-run', `sẽ đổi: ${decision.reason}`);

    await selectAgyAccount(client, decision.toId);
    return finish('switch', decision.reason, decision.toId);
  } catch (err) {
    const reason = `${err.code ?? ''} ${err.message}`.trim();
    log('agy-error', reason);
    return { action: 'error', reason };
  }
}

module.exports = {
  normalizeAgyLimits,
  agyUsageWindows,
  buildAgyUsageMap,
  runAgyAutoswitch,
  AGY_SLOT_PATH,
  AGY_SWITCH_REQUEST_PATH
};
