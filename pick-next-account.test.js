'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { decideSwitch, firstAvailable, ruleMatches, isBusinessHours, effectiveUsedPercent, usageWindows, isExpired } = require('./pick-next-account');

const MON_0900 = new Date(2026, 9, 12, 9, 0).getTime(); // Monday
const MON_2000 = new Date(2026, 9, 12, 20, 0).getTime();
const SAT_1000 = new Date(2026, 9, 17, 10, 0).getTime();

const config = {
  businessHours: { days: [1, 2, 3, 4, 5], start: '08:00', end: '17:30' },
  maxStaleMinutes: 30,
  priority: [
    { email: 'marketing@example.com', capBusinessHours: 70, capOffHours: 95 },
    { email: 'dev@example.com', capBusinessHours: 90, capOffHours: 95 },
    { email: 'billing@example.com', capBusinessHours: 90, capOffHours: 95 },
    { email: 'gmail@x.com', capBusinessHours: 95, capOffHours: 95 }
  ]
};
const accounts = [
  { id: 'mkt', email: 'marketing@example.com' },
  { id: 'dev', email: 'dev@example.com' },
  { id: 'bil', email: 'billing@example.com' },
  { id: 'gml', email: 'gmail@x.com' },
  { id: 'other', email: 'not-in-config@x.com' }
];

/** Orca rateLimits shape; `ageMin` = minutes since Orca last refreshed it. */
function limits(now, session, { weekly = null, ageMin = 1, status = 'ok', resetsAt = now + 3_600_000 } = {}) {
  return {
    status,
    updatedAt: now - ageMin * 60_000,
    session: session === null ? null : { usedPercent: session, resetsAt },
    weekly: weekly === null ? null : { usedPercent: weekly, resetsAt: now + 86_400_000 }
  };
}

function decide(now, activeAccountId, usage) {
  return decideSwitch({ accounts, activeAccountId, usageById: new Map(Object.entries(usage)), config, now });
}

test('business hours: weekdays 08:00 inclusive to 17:30 exclusive, local time', () => {
  const bh = config.businessHours;
  assert.equal(isBusinessHours(new Date(2026, 9, 12, 8, 0).getTime(), bh), true);
  assert.equal(isBusinessHours(new Date(2026, 9, 12, 7, 59).getTime(), bh), false);
  assert.equal(isBusinessHours(new Date(2026, 9, 12, 17, 29).getTime(), bh), true);
  assert.equal(isBusinessHours(new Date(2026, 9, 12, 17, 30).getTime(), bh), false);
  assert.equal(isBusinessHours(SAT_1000, bh), false);
});

test('stays on marketing below 70% during business hours', () => {
  const r = decide(MON_0900, 'mkt', { mkt: limits(MON_0900, 69) });
  assert.equal(r.action, 'stay');
});

test('at 70% in business hours switches to first eligible account by priority', () => {
  const r = decide(MON_0900, 'mkt', {
    mkt: limits(MON_0900, 70),
    dev: limits(MON_0900, 100),
    bil: limits(MON_0900, 10),
    gml: limits(MON_0900, 0)
  });
  assert.deepEqual([r.action, r.toId], ['switch', 'bil']);
});

test('off hours and weekends use the off-hours cap (marketing 80% stays)', () => {
  assert.equal(decide(MON_2000, 'mkt', { mkt: limits(MON_2000, 80) }).action, 'stay');
  assert.equal(decide(SAT_1000, 'mkt', { mkt: limits(SAT_1000, 80) }).action, 'stay');
});

test('sticky: does not return to a higher-priority account while active is under cap', () => {
  const r = decide(MON_2000, 'dev', { dev: limits(MON_2000, 50), mkt: limits(MON_2000, 0) });
  assert.equal(r.action, 'stay');
});

test('skips errored candidates; an old reading still blocks while its window has not reset', () => {
  const r = decide(MON_0900, 'mkt', {
    mkt: limits(MON_0900, 75),
    dev: limits(MON_0900, 96, { ageMin: 120 }),
    bil: limits(MON_0900, 0, { status: 'error' }),
    gml: limits(MON_0900, 5)
  });
  assert.deepEqual([r.action, r.toId], ['switch', 'gml']);
});

// 2026-10-11 07:51–10:40: billing sat at 100% for hours because dev/support were "stale"
// (Orca stops refreshing accounts that have not been active), although their 5h window had reset.
test('switches to an account whose old reading is past its reset time', () => {
  const r = decide(MON_0900, 'bil', {
    bil: limits(MON_0900, 100),
    mkt: limits(MON_0900, 80),
    dev: limits(MON_0900, 100, { ageMin: 390, resetsAt: MON_0900 - 290 * 60_000 })
  });
  assert.deepEqual([r.action, r.toId], ['switch', 'dev']);
  assert.match(r.reason, /dev@example\.com ~0%/);
});

test('a window that already reset counts as 0%', () => {
  assert.equal(effectiveUsedPercent(limits(MON_0900, 100, { resetsAt: MON_0900 - 1 }), MON_0900), 0);
});

test('weekly window also blocks a candidate (5h free but weekly 99%)', () => {
  const r = decide(MON_0900, 'mkt', {
    mkt: limits(MON_0900, 80),
    dev: limits(MON_0900, 0, { weekly: 99 }),
    bil: limits(MON_0900, 0, { weekly: 40 })
  });
  assert.deepEqual([r.action, r.toId], ['switch', 'bil']);
});

test('never touches an active account missing from config.priority', () => {
  const r = decide(MON_0900, 'other', { other: limits(MON_0900, 100), dev: limits(MON_0900, 0) });
  assert.equal(r.action, 'stay');
});

test('stays when the active account usage cannot be trusted', () => {
  const r = decide(MON_0900, 'mkt', { mkt: limits(MON_0900, 99, { status: 'error' }), dev: limits(MON_0900, 0) });
  assert.equal(r.action, 'stay');
});

test('global switch off: never switches, even over cap', () => {
  const r = decideSwitch({
    accounts,
    activeAccountId: 'mkt',
    usageById: new Map(Object.entries({ mkt: limits(MON_0900, 99), dev: limits(MON_0900, 0) })),
    config: { ...config, enabled: false },
    now: MON_0900
  });
  assert.equal(r.action, 'off');
});

test('accounts with enabled:false are skipped as candidates', () => {
  const r = decideSwitch({
    accounts,
    activeAccountId: 'mkt',
    usageById: new Map(Object.entries({ mkt: limits(MON_0900, 80), dev: limits(MON_0900, 0), bil: limits(MON_0900, 0) })),
    config: { ...config, priority: config.priority.map((p) => (p.email === 'dev@example.com' ? { ...p, enabled: false } : p)) },
    now: MON_0900
  });
  assert.deepEqual([r.action, r.toId], ['switch', 'bil']);
});

test('an active account with enabled:false is left alone', () => {
  const r = decideSwitch({
    accounts,
    activeAccountId: 'mkt',
    usageById: new Map(Object.entries({ mkt: limits(MON_0900, 99), dev: limits(MON_0900, 0) })),
    config: { ...config, priority: config.priority.map((p) => (p.email === 'marketing@example.com' ? { ...p, enabled: false } : p)) },
    now: MON_0900
  });
  assert.equal(r.action, 'stay');
});

test('stays when every candidate is over its cap', () => {
  const r = decide(MON_0900, 'mkt', {
    mkt: limits(MON_0900, 90),
    dev: limits(MON_0900, 95),
    bil: limits(MON_0900, 100),
    gml: limits(MON_0900, 96)
  });
  assert.equal(r.action, 'stay');
  assert.match(r.reason, /không còn acc khả dụng/);
});

test('numbers Orca kept while the usage endpoint was rate limited count as an old reading; other errors do not', () => {
  const rateLimited = { ...limits(MON_0900, 10), status: 'error', usageMetadata: { failureKind: 'rate-limited' } };
  const signedOut = { ...limits(MON_0900, 10), status: 'error', usageMetadata: { failureKind: 'stale-token' } };
  assert.equal(effectiveUsedPercent(rateLimited, MON_0900), 10);
  assert.equal(effectiveUsedPercent(signedOut, MON_0900), null);
  const r = decide(MON_0900, 'mkt', { mkt: limits(MON_0900, 75), dev: rateLimited });
  assert.deepEqual([r.action, r.toId], ['switch', 'dev']);
  assert.match(r.reason, /~10%/);
});

test('an account with a session still running on its own profile login is never chosen', () => {
  const r = decideSwitch({
    accounts,
    activeAccountId: 'mkt',
    usageById: new Map(Object.entries({ mkt: limits(MON_0900, 75), dev: limits(MON_0900, 0), bil: limits(MON_0900, 10) })),
    config,
    now: MON_0900,
    busyIds: new Set(['dev'])
  });
  assert.deepEqual([r.action, r.toId], ['switch', 'bil']);
});

test('usageWindows: % and next reset per window; a passed reset shows 0% with no time', () => {
  const ahead = MON_0900 + 3_600_000;
  const w = usageWindows({
    status: 'ok',
    updatedAt: MON_0900,
    session: { usedPercent: 91, resetsAt: ahead },
    weekly: { usedPercent: 100, resetsAt: MON_0900 - 1 },
    fableWeekly: { usedPercent: 4, resetsAt: ahead }
  }, MON_0900);
  assert.deepEqual(w, {
    session: { used: 91, resetsAt: ahead },
    weekly: { used: 0, resetsAt: null },
    fableWeekly: { used: 4, resetsAt: ahead }
  });
  assert.equal(usageWindows({ status: 'ok', updatedAt: MON_0900, session: { usedPercent: 0, resetsAt: null } }, MON_0900).weekly, null);
  assert.equal(usageWindows({ status: 'error', updatedAt: MON_0900 }, MON_0900), null);
});

// 2026-10-14: one email was two Orca accounts (personal org + a team org);
// keyed by email alone, the second one was invisible.
test('one email in two organizations: rules tell the accounts apart by organizationUuid', () => {
  const twoOrgs = [
    { id: 'bn-own', email: 'bn@x.com', organizationUuid: 'org-own', organizationName: 'Personal' },
    { id: 'bn-team', email: 'bn@x.com', organizationUuid: 'org-team', organizationName: 'Team Org' }
  ];
  const r = decideSwitch({
    accounts: twoOrgs,
    activeAccountId: 'bn-own',
    usageById: new Map(Object.entries({ 'bn-own': limits(MON_0900, 96), 'bn-team': limits(MON_0900, 10) })),
    config: {
      ...config,
      priority: [
        { email: 'bn@x.com', organizationUuid: 'org-own', capBusinessHours: 95, capOffHours: 95 },
        { email: 'bn@x.com', organizationUuid: 'org-team', capBusinessHours: 95, capOffHours: 95 }
      ]
    },
    now: MON_0900
  });
  assert.deepEqual([r.action, r.toId], ['switch', 'bn-team']);
  assert.match(r.reason, /bn@x\.com \(Personal\) 96% .* → bn@x\.com \(Team Org\) 10%/);
});

test('a rule without organizationUuid still matches its account by email', () => {
  assert.equal(ruleMatches({ email: 'a@x' }, { email: 'a@x', organizationUuid: 'o1' }), true);
  assert.equal(ruleMatches({ email: 'a@x', organizationUuid: 'o1' }, { email: 'a@x', organizationUuid: 'o2' }), false);
});

test('an "until" date is usable through that whole day, expired from the next midnight', () => {
  const rule = { until: '2026-10-12' };
  assert.equal(isExpired(rule, new Date(2026, 9, 12, 23, 59).getTime()), false);
  assert.equal(isExpired(rule, new Date(2026, 9, 13, 0, 0).getTime()), true);
  assert.equal(isExpired({}, MON_0900), false);
});

test('an expired account is never chosen, and is moved off at once when in use (even under its cap)', () => {
  const expiring = { ...config, priority: config.priority.map((r) => (r.email === 'dev@example.com' ? { ...r, until: '2026-10-11' } : r)) };
  const usage = new Map(Object.entries({ mkt: limits(MON_0900, 75), dev: limits(MON_0900, 0), bil: limits(MON_0900, 10) }));
  const pick = firstAvailable({ accounts, usageById: usage, config: expiring, now: MON_0900, excludeIds: new Set(['mkt']) });
  assert.equal(pick.account.id, 'bil');
  const r = decideSwitch({ accounts, activeAccountId: 'dev', usageById: usage, config: expiring, now: MON_0900 });
  assert.deepEqual([r.action, r.toId], ['switch', 'bil']); // mkt 75% is over its 70% business-hours cap
  assert.match(r.reason, /hết hạn dùng \(2026-10-11\)/);
});
