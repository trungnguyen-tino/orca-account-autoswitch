'use strict';
// Pure decision logic: should Orca's active Claude account change, and to which one?
// No I/O here so every rule (business hours, caps, old readings, priority) is unit-testable.

/** Minutes since local midnight for "HH:MM". */
function parseClock(hhmm) {
  const [h, m] = hhmm.split(':').map(Number);
  return h * 60 + m;
}

/** True when `now` (local time) falls inside config.businessHours. */
function isBusinessHours(now, businessHours) {
  const d = new Date(now);
  if (!businessHours.days.includes(d.getDay())) return false;
  const minutes = d.getHours() * 60 + d.getMinutes();
  return minutes >= parseClock(businessHours.start) && minutes < parseClock(businessHours.end);
}

/** Used % of one usage window; a window that has already reset counts as 0. */
function windowUsedPercent(win, now) {
  if (!win) return 0;
  if (win.resetsAt != null && win.resetsAt <= now) return 0;
  return win.usedPercent ?? 0;
}

/**
 * True when Orca has numbers for the account: a fresh reading, or the last one kept while Anthropic's
 * usage endpoint answers "rate limited" (Orca then retries later; the numbers count as old). Rate limited
 * with nothing kept (Orca restarted since its last reading, 15/11 11:27) is no reading, not 0%.
 */
function hasReading(limits) {
  if (!limits) return false;
  if (limits.status === 'ok') return true;
  return limits.usageMetadata?.failureKind === 'rate-limited' && Boolean(limits.session || limits.weekly);
}

/**
 * Highest used % across the 5h session and weekly windows, or null when there is no
 * usable data (missing or provider error). Orca stops refreshing accounts that have not
 * been active for a while, so old readings still count: inside a window usage only grows,
 * so the last reading is a lower bound, and a window past its reset time counts as 0.
 * A wrong guess fixes itself on the next run, once the chosen account is active and live.
 */
function effectiveUsedPercent(limits, now) {
  if (!hasReading(limits) || !limits.updatedAt) return null;
  return Math.max(windowUsedPercent(limits.session, now), windowUsedPercent(limits.weekly, now));
}

/** Per-window view for the menu bar: used % and the next reset (null once it has passed). */
function usageWindows(limits, now) {
  if (!hasReading(limits)) return null;
  const view = (win) => (win ? { used: windowUsedPercent(win, now), resetsAt: win.resetsAt > now ? win.resetsAt : null } : null);
  return { session: view(limits.session), weekly: view(limits.weekly), fableWeekly: view(limits.fableWeekly) };
}

/**
 * A config.priority rule names an account by email and, when present, organizationUuid:
 * one email can belong to several organizations, each a separate Orca account.
 */
function ruleMatches(rule, account) {
  return rule.email === account.email && (!rule.organizationUuid || rule.organizationUuid === account.organizationUuid);
}

/**
 * True when a rule's `until` date (YYYY-MM-DD, local, inclusive) has passed: the subscription behind
 * that account ends and it is not renewed (personal plans, 24/10), so from the next day it is
 * treated like rotation off — never chosen, primed or kept signed in, and moved off when in use.
 */
function isExpired(rule, now) {
  if (!rule.until) return false;
  const [y, m, d] = rule.until.split('-').map(Number);
  return now >= new Date(y, m - 1, d + 1).getTime();
}

/** In rotation: switched on and not past its `until` date. */
function inRotation(rule, now) {
  return rule.enabled !== false && !isExpired(rule, now);
}

/** True when Orca last read this account more than maxStaleMinutes ago, or kept old numbers (shown with "~"). */
function isStale(limits, now, maxStaleMinutes) {
  return !limits?.updatedAt || limits.status !== 'ok' || now - limits.updatedAt > maxStaleMinutes * 60_000;
}

const SESSION_WINDOW_MS = 5 * 3_600_000;

/**
 * True when `reading` is a successful reading with no 5h window at all, taken while a 5h window ending at
 * `endsAt` was running: the account's plan has no 5h limit (Claude Ultra), so that window isn't its own.
 */
function noSessionWindowDuring(reading, endsAt) {
  return reading?.status === 'ok' && reading.session === null && reading.updatedAt > endsAt - SESSION_WINDOW_MS;
}

/**
 * True when two readings can be the same account: each account has its own 5h window, so readings
 * whose running windows end more than 10 minutes apart come from different accounts, and so do a
 * running window and a reading taken meanwhile of a plan without one (14/11 00:23: billing's 100% read
 * on the shared login right after the move was taken as the Ultra account's, which then sat at 100%).
 * Without a running window on either side there is nothing to compare.
 */
function sameUsageWindow(a, b, now) {
  const endA = a?.session?.resetsAt;
  const endB = b?.session?.resetsAt;
  if ((endA > now && noSessionWindowDuring(b, endA)) || (endB > now && noSessionWindowDuring(a, endB))) return false;
  if (!(endA > now) || !(endB > now)) return true;
  return Math.abs(endA - endB) <= 10 * 60_000;
}

/**
 * Usage only grows inside a 5h window, so the highest % seen for an account stays a lower bound until
 * that window resets, even when Orca's later reading of it is older (24/10 16:35–16:44: an account read
 * at 98% while in use came back as a candidate at its stale 69%, was switched to again and ran out).
 * Readings record floors; floors raise readings of the same (or an older, finished) window.
 *
 * @param {Map<string, object>} usageById  accountId -> Orca rateLimits object
 * @param {Object<string, {used: number, resetsAt: number}>} floors  saved from earlier runs
 * @returns {{floors: object, usageById: Map<string, object>}} floors still running, raised readings
 */
function applyUsageFloors(usageById, floors, now) {
  const sameWindow = (a, b) => Math.abs(a - b) <= 10 * 60_000;
  const next = {};
  for (const [id, floor] of Object.entries(floors ?? {})) if (floor.resetsAt > now) next[id] = floor;
  for (const [id, limits] of usageById) {
    const session = limits?.session;
    if (!hasReading(limits) || !(session?.resetsAt > now)) continue;
    const floor = next[id];
    const newerWindow = !floor || (!sameWindow(floor.resetsAt, session.resetsAt) && session.resetsAt > floor.resetsAt);
    if (newerWindow || (sameWindow(floor.resetsAt, session.resetsAt) && session.usedPercent > floor.used)) {
      next[id] = { used: session.usedPercent, resetsAt: session.resetsAt };
    }
  }
  const raised = new Map(usageById);
  for (const [id, floor] of Object.entries(next)) {
    const limits = raised.get(id);
    if (!hasReading(limits)) continue;
    // The plan has no 5h window (Claude Ultra): a floor for one can only have come from another account.
    if (noSessionWindowDuring(limits, floor.resetsAt)) {
      delete next[id];
      continue;
    }
    const session = limits.session;
    const running = session?.resetsAt > now;
    if (running && !sameWindow(session.resetsAt, floor.resetsAt)) continue; // a newer window than the floor's
    if (running && session.usedPercent >= floor.used) continue;
    raised.set(id, { ...limits, session: { ...(session ?? {}), usedPercent: floor.used, resetsAt: floor.resetsAt } });
  }
  return { floors: next, usageById: raised };
}

/** Labels, caps and usage readers shared by decideSwitch and firstAvailable. */
function readers({ accounts, usageById, config, now }) {
  const businessHours = isBusinessHours(now, config.businessHours);
  return {
    period: businessHours ? 'giờ hành chính' : 'ngoài giờ',
    // Email alone is ambiguous when it belongs to several organizations: name the organization too.
    label: (a) => (accounts.filter((b) => b.email === a.email).length > 1 ? `${a.email} (${a.organizationName})` : a.email),
    capOf: (rule) => (businessHours ? rule.capBusinessHours : rule.capOffHours),
    usedOf: (id) => effectiveUsedPercent(usageById.get(id), now),
    shown: (id, used) => `${isStale(usageById.get(id), now, config.maxStaleMinutes) ? '~' : ''}${used}%`
  };
}

/**
 * First account in config.priority that can take over a login: in rotation, not in `excludeIds`,
 * not in use elsewhere (`busyIds`), with a readable usage under its own cap.
 *
 * @returns {{account?: object, reason?: string, skipped: string[]}} reason = "<label> <used>%" of the pick
 */
function firstAvailable({ accounts, usageById, config, now, excludeIds = new Set(), busyIds = new Set() }) {
  const { label, capOf, usedOf, shown } = readers({ accounts, usageById, config, now });
  const skipped = [];
  for (const rule of config.priority) {
    const account = accounts.find((a) => ruleMatches(rule, a));
    if (!account || excludeIds.has(account.id) || !inRotation(rule, now)) continue;
    const { id } = account;
    const used = usedOf(id);
    if (busyIds.has(id)) {
      skipped.push(`${label(account)}: đang dùng ở khe khác`);
    } else if (used === null) {
      skipped.push(`${label(account)}: dữ liệu lỗi`);
    } else if (used >= capOf(rule)) {
      skipped.push(`${label(account)}: ${shown(id, used)}`);
    } else {
      return { account, reason: `${label(account)} ${shown(id, used)}`, skipped };
    }
  }
  return { skipped };
}

/**
 * Sticky policy: stay on the active account until it reaches its cap for the current
 * period, then move to the first account in config.priority that is still under its own cap.
 * Accounts missing from config.priority or with `enabled: false` are never touched or chosen; an
 * account past its `until` date is never chosen and moved off when in use;
 * `config.enabled: false` turns the whole rotation off.
 *
 * @param {object} p
 * @param {{id: string, email: string, organizationUuid?: string, organizationName?: string}[]} p.accounts
 *                                                    managed Claude accounts from Orca
 * @param {string|null} p.activeAccountId
 * @param {Map<string, object>} p.usageById            accountId -> Orca rateLimits object
 * @param {object} p.config                            parsed config.json
 * @param {number} p.now                               epoch ms
 * @param {Set<string>} [p.busyIds]                    accounts in use on another login (an old profile
 *                                                    folder, see shared-login-slot.js): never chosen
 * @returns {{action: 'off'|'stay'|'switch', toId?: string, reason: string}}
 */
function decideSwitch({ accounts, activeAccountId, usageById, config, now, busyIds = new Set() }) {
  if (config.enabled === false) return { action: 'off', reason: 'tự đổi acc đang TẮT' };
  const { period, label, capOf, usedOf } = readers({ accounts, usageById, config, now });

  const activeAccount = accounts.find((a) => a.id === activeAccountId);
  const activeEmail = activeAccount && label(activeAccount);
  const activeRule = activeAccount && config.priority.find((r) => ruleMatches(r, activeAccount));
  if (!activeRule) {
    return { action: 'stay', reason: `acc đang dùng (${activeEmail ?? activeAccountId ?? 'không có'}) không nằm trong config.priority` };
  }
  if (isExpired(activeRule, now)) {
    const pick = firstAvailable({ accounts, usageById, config, now, excludeIds: new Set([activeAccountId]), busyIds });
    return pick.account
      ? { action: 'switch', toId: pick.account.id, reason: `${activeEmail} hết hạn dùng (${activeRule.until}) → ${pick.reason}` }
      : { action: 'stay', reason: `${activeEmail} hết hạn dùng (${activeRule.until}) nhưng không còn acc khả dụng [${pick.skipped.join('; ')}]` };
  }
  if (activeRule.enabled === false) {
    return { action: 'stay', reason: `${activeEmail} đang tắt xoay, không đụng tới` };
  }
  const activeUsed = usedOf(activeAccountId);
  if (activeUsed === null) {
    return { action: 'stay', reason: `${activeEmail}: không đọc được usage tin cậy` };
  }
  const activeCap = capOf(activeRule);
  if (activeUsed < activeCap) {
    return { action: 'stay', reason: `${activeEmail} ${activeUsed}% < trần ${activeCap}% (${period})` };
  }

  const pick = firstAvailable({ accounts, usageById, config, now, excludeIds: new Set([activeAccountId]), busyIds });
  if (pick.account) {
    return { action: 'switch', toId: pick.account.id, reason: `${activeEmail} ${activeUsed}% ≥ trần ${activeCap}% (${period}) → ${pick.reason}` };
  }
  return {
    action: 'stay',
    reason: `${activeEmail} ${activeUsed}% ≥ trần ${activeCap}% nhưng không còn acc khả dụng [${pick.skipped.join('; ')}]`
  };
}

module.exports = { decideSwitch, firstAvailable, hasReading, sameUsageWindow, applyUsageFloors, ruleMatches, isExpired, inRotation, isBusinessHours, effectiveUsedPercent, windowUsedPercent, isStale, usageWindows };
