'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { effectiveUsedPercent } = require('./pick-next-account');
const {
  normalizeAgyLimits,
  agyUsageWindows,
  buildAgyUsageMap,
  runAgyAutoswitch
} = require('./agy-autoswitch');

const MON_0900 = new Date(2026, 9, 12, 9, 0).getTime();

function agyReading({
  gemini5h = 0,
  gemini5hReset = MON_0900 + 3_600_000,
  geminiWeekly = 0,
  geminiWeeklyReset = MON_0900 + 86_400_000,
  other5h = 0,
  other5hReset = null,
  otherWeekly = 0,
  otherWeeklyReset = null,
  updatedAt = MON_0900,
  status = 'ok',
  accountId = null
} = {}) {
  const buckets = [];
  if (geminiWeekly !== null) {
    buckets.push({ id: 'gemini-weekly', group: 'Gemini Models', usedPercent: geminiWeekly, windowMinutes: 10080, resetsAt: geminiWeeklyReset });
  }
  if (gemini5h !== null) {
    buckets.push({ id: 'gemini-5h', group: 'Gemini Models', usedPercent: gemini5h, windowMinutes: 300, resetsAt: gemini5hReset });
  }
  if (otherWeekly !== null) {
    buckets.push({ id: '3p-weekly', group: 'Claude and GPT models', usedPercent: otherWeekly, windowMinutes: 10080, resetsAt: otherWeeklyReset });
  }
  if (other5h !== null) {
    buckets.push({ id: '3p-5h', group: 'Claude and GPT models', usedPercent: other5h, windowMinutes: 300, resetsAt: other5hReset });
  }
  return {
    provider: 'antigravity',
    status,
    updatedAt,
    buckets,
    ...(accountId ? { usageMetadata: { readingAccount: { accountId } } } : {})
  };
}

test('normalizeAgyLimits splits Gemini buckets for cap logic and Claude/GPT buckets for display', () => {
  // Mirrors bob@example.com: Gemini weekly 100% (gemini-5h omitted), Claude/GPT weekly only 10%.
  const raw = agyReading({ gemini5h: null, geminiWeekly: 100, other5h: 0, otherWeekly: 10, otherWeeklyReset: MON_0900 + 86_400_000 });
  const norm = normalizeAgyLimits(raw);
  assert.equal(norm.session, null);
  assert.equal(norm.weekly.usedPercent, 100);
  assert.equal(effectiveUsedPercent(norm, MON_0900), 100);

  const win = agyUsageWindows(norm, MON_0900);
  assert.deepEqual(win, {
    geminiSession: null,
    geminiWeekly: { used: 100, resetsAt: MON_0900 + 86_400_000 },
    otherSession: { used: 0, resetsAt: null },
    otherWeekly: { used: 10, resetsAt: MON_0900 + 86_400_000 }
  });
});

test('Claude/GPT 100% does not trigger cap when Gemini quota is still free', () => {
  const norm = normalizeAgyLimits(agyReading({ gemini5h: 15, geminiWeekly: 20, other5h: 100, otherWeekly: 100 }));
  assert.equal(effectiveUsedPercent(norm, MON_0900), 20);
});

test('buildAgyUsageMap takes fresher live antigravity reading and preserves 3p windows across 5h floors', () => {
  const accounts = [{ id: 'a1', email: 'a1@gmail.com' }];
  const older = agyReading({ gemini5h: 40, geminiWeekly: 20, otherWeekly: 12, updatedAt: MON_0900 - 120_000 });
  const newerLive = agyReading({ gemini5h: 85, geminiWeekly: 24, otherWeekly: 15, updatedAt: MON_0900, accountId: 'a1' });

  const first = buildAgyUsageMap({
    accounts,
    rateLimits: { antigravity: newerLive, antigravityAccounts: [{ accountId: 'a1', rateLimits: older }] },
    floors: {},
    now: MON_0900
  });
  assert.equal(first.usageById.get('a1').session.usedPercent, 85);
  assert.equal(first.floors.a1.used, 85);

  // Next run only sees the stale 40% reading: floor keeps Gemini 5h at 85% and keeps otherWeekly intact.
  const second = buildAgyUsageMap({
    accounts,
    rateLimits: { antigravityAccounts: [{ accountId: 'a1', rateLimits: older }] },
    floors: first.floors,
    now: MON_0900 + 60_000
  });
  assert.equal(second.usageById.get('a1').session.usedPercent, 85);
  assert.equal(second.usageById.get('a1').otherWeekly.usedPercent, 12);
});

test('runAgyAutoswitch switches on Gemini cap, skips exhausted candidates, and passes movesRunningSessions', async () => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'agy-test-'));
  const slotPath = path.join(tmp, 'agy-slot.json');
  const calls = [];
  const logs = [];
  const accounts = [
    { id: 'p', email: 'alice@example.com' },
    { id: 'l', email: 'bob@example.com' },
    { id: 't', email: 'carol@example.com' }
  ];
  const client = {
    async call(method, params, options) {
      calls.push({ method, params, options });
      if (method === 'accounts.antigravityList') {
        return { result: { accounts, activeAccountId: 'p', selectedAccountId: 'p' } };
      }
      if (method === 'accounts.antigravitySelect') {
        return { result: { accounts, activeAccountId: params.accountId, selectedAccountId: params.accountId } };
      }
      throw new Error(`unexpected ${method}`);
    }
  };
  const rateLimits = {
    antigravityAccounts: [
      { accountId: 'p', rateLimits: agyReading({ gemini5h: 96, geminiWeekly: 24 }) },
      { accountId: 'l', rateLimits: agyReading({ gemini5h: null, geminiWeekly: 100, otherWeekly: 10 }) },
      { accountId: 't', rateLimits: agyReading({ gemini5h: 0, geminiWeekly: 0 }) }
    ]
  };
  const config = {
    businessHours: { days: [1, 2, 3, 4, 5], start: '08:00', end: '17:30' },
    maxStaleMinutes: 30,
    agy: {
      enabled: true,
      priority: [
        { email: 'alice@example.com', enabled: true, capBusinessHours: 95, capOffHours: 95 },
        { email: 'bob@example.com', enabled: true, capBusinessHours: 95, capOffHours: 95 },
        { email: 'carol@example.com', enabled: true, capBusinessHours: 95, capOffHours: 95 }
      ]
    }
  };

  const state = await runAgyAutoswitch({
    client,
    rateLimits,
    config,
    now: MON_0900,
    slotPath,
    log: (tag, msg) => logs.push([tag, msg])
  });

  assert.equal(state.action, 'switch');
  assert.equal(state.activeAccountId, 't');
  assert.match(state.reason, /alice@example\.com 96% ≥ trần 95% .* → carol@example\.com 0%/);
  const selectCall = calls.find((c) => c.method === 'accounts.antigravitySelect');
  assert.deepEqual(selectCall.params, { target: { runtime: 'host' }, accountId: 't', movesRunningSessions: true });
  assert.equal(selectCall.options.timeoutMs, 90_000);
  assert.equal(logs[0][0], 'agy-switch');
  fs.rmSync(tmp, { recursive: true, force: true });
});

test('runAgyAutoswitch honours manual switch request even when agy auto-switch is off, and refreshes when asked', async () => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'agy-hand-'));
  const slotPath = path.join(tmp, 'agy-slot.json');
  const reqPath = path.join(tmp, 'agy-switch-request.json');
  fs.writeFileSync(reqPath, JSON.stringify({ accountId: 't', requestedAt: MON_0900 }));

  const calls = [];
  const accounts = [
    { id: 'p', email: 'alice@example.com' },
    { id: 't', email: 'carol@example.com' }
  ];
  const client = {
    async call(method, params) {
      calls.push({ method, params });
      if (method === 'accounts.list') {
        return { result: { rateLimits: { antigravityAccounts: [{ accountId: 't', rateLimits: agyReading({ gemini5h: 5 }) }] } } };
      }
      if (method === 'accounts.antigravityList') {
        return { result: { accounts, activeAccountId: 'p', selectedAccountId: 'p' } };
      }
      if (method === 'accounts.antigravitySelect') {
        return { result: {} };
      }
      throw new Error(`unexpected ${method}`);
    }
  };

  const state = await runAgyAutoswitch({
    client,
    rateLimits: {},
    config: { businessHours: { days: [1], start: '08:00', end: '17:00' }, maxStaleMinutes: 30, agy: { enabled: false, priority: [] } },
    refreshAsked: true,
    now: MON_0900,
    slotPath,
    switchRequestPath: reqPath,
    takeRequest: (file) => JSON.parse(fs.readFileSync(file, 'utf8'))
  });

  assert.equal(state.action, 'switch');
  assert.equal(state.activeAccountId, 't');
  assert.equal(state.usage.t, 5);
  assert.deepEqual(calls.map((c) => c.method), ['accounts.list', 'accounts.antigravityList', 'accounts.antigravitySelect']);
  assert.deepEqual(calls[0].params, { refreshProvider: 'antigravity' });
  fs.rmSync(tmp, { recursive: true, force: true });
});

test('runAgyAutoswitch isolates RPC errors so Claude rotation never crashes', async () => {
  const logs = [];
  const client = {
    async call() {
      throw new Error('Orca chưa hỗ trợ Antigravity');
    }
  };
  const state = await runAgyAutoswitch({
    client,
    rateLimits: {},
    config: { businessHours: { days: [], start: '08:00', end: '17:00' }, maxStaleMinutes: 30 },
    now: MON_0900,
    log: (tag, msg) => logs.push([tag, msg])
  });
  assert.deepEqual(state, { action: 'error', reason: 'Orca chưa hỗ trợ Antigravity' });
  assert.equal(logs[0][0], 'agy-error');
});
