'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { nextAccountToPrime, nextLoginToRefresh, parseHelloOutput, primeRecord } = require('./prime-reset-windows');

const NOW = new Date(2026, 9, 14, 15, 1).getTime();
const HOUR = 3_600_000;

const config = {
  priority: [
    { email: 'a@x', capBusinessHours: 90, capOffHours: 95 },
    { email: 'b@x', capBusinessHours: 95, capOffHours: 95 },
    { email: 'c@x', capBusinessHours: 95, capOffHours: 95, enabled: false }
  ]
};
const accounts = [
  { id: 'A', email: 'a@x' },
  { id: 'B', email: 'b@x' },
  { id: 'C', email: 'c@x' }
];

/** Orca rateLimits: 5h window ending at `sessionEnds`, optional weekly %. */
function limits(sessionEnds, { weekly = null, status = 'ok' } = {}) {
  return {
    status,
    updatedAt: NOW - HOUR,
    session: sessionEnds === null ? null : { usedPercent: 100, resetsAt: sessionEnds },
    weekly: weekly === null ? null : { usedPercent: weekly, resetsAt: NOW + 48 * HOUR }
  };
}

function next(usage, primes = {}) {
  return nextAccountToPrime({ accounts, usageById: new Map(Object.entries(usage)), config, primes, now: NOW })?.id ?? null;
}

test('primes the first account in priority order whose 5h window has ended', () => {
  assert.equal(next({ A: limits(NOW + HOUR), B: limits(NOW - 60_000) }), 'B');
  assert.equal(next({ A: limits(NOW - 60_000), B: limits(NOW - 60_000) }), 'A');
});

test('an account that never had a window (no reset time) is due', () => {
  assert.equal(next({ A: limits(NOW + HOUR), B: limits(null) }), 'B');
});

test('nothing to do while every window is running', () => {
  assert.equal(next({ A: limits(NOW + HOUR), B: limits(NOW + 2 * HOUR) }), null);
});

test('our own prime counts as a running window even when Orca still shows the old reset', () => {
  assert.equal(next({ A: limits(NOW - HOUR) }, { A: { primedAt: NOW - HOUR, resetsAt: NOW + 4 * HOUR } }), null);
});

test('skips accounts out of rotation, with usage errors, or with the weekly window at every cap', () => {
  assert.equal(next({ C: limits(NOW - HOUR) }), null);
  assert.equal(next({ A: limits(NOW - HOUR, { status: 'error' }) }), null);
  assert.equal(next({ A: limits(NOW - HOUR, { weekly: 95 }), B: limits(NOW - HOUR, { weekly: 94 }) }), 'B');
});

test('waits until retryAt after a failed prime', () => {
  assert.equal(next({ A: limits(NOW - HOUR) }, { A: { failedAt: NOW - 60_000, retryAt: NOW + 14 * 60_000 } }), null);
  assert.equal(next({ A: limits(NOW - HOUR) }, { A: { failedAt: NOW - HOUR, retryAt: NOW - 1 } }), 'A');
});

// Real output of `claude -p hello --output-format stream-json --verbose` (Claude Code 2.1.299, 2026-10-14).
const HELLO_OK = [
  '{"type":"system","subtype":"init","model":"claude-haiku-5-5","apiKeySource":"none"}',
  '{"type":"rate_limit_event","rate_limit_info":{"status":"allowed","resetsAt":1791986400,"rateLimitType":"five_hour","overageStatus":"rejected","isUsingOverage":false,"unifiedWindows":{"five_hour":{"utilization":0.19,"resetsAt":1791986400}}}}',
  '{"type":"result","subtype":"success","is_error":false,"result":"Hello! What can I help you with today?"}'
].join('\n');

test('parses a successful hello and the new 5h reset time', () => {
  assert.deepEqual(parseHelloOutput(HELLO_OK), { ok: true, resetsAt: 1791986400 * 1000 });
});

test('a hello without a successful result is a failure', () => {
  const limited = '{"type":"rate_limit_event","rate_limit_info":{"status":"rejected","resetsAt":1791990000,"rateLimitType":"five_hour"}}\n{"type":"result","subtype":"success","is_error":true}';
  assert.deepEqual(parseHelloOutput(limited), { ok: false, resetsAt: 1791990000 * 1000 });
  assert.deepEqual(parseHelloOutput('not json'), { ok: false, resetsAt: null });
});

test('records the new window, or when to try again', () => {
  assert.deepEqual(primeRecord({ ok: true, resetsAt: NOW + 5 * HOUR }, NOW), { primedAt: NOW, resetsAt: NOW + 5 * HOUR });
  assert.deepEqual(primeRecord({ ok: true, resetsAt: null }, NOW), { primedAt: NOW, resetsAt: NOW + 5 * HOUR });
  assert.equal(primeRecord({ ok: false, resetsAt: NOW + 2 * HOUR, error: 'limit' }, NOW).retryAt, NOW + 2 * HOUR);
  assert.equal(primeRecord({ ok: false, resetsAt: null, error: 'exit 1' }, NOW).retryAt, NOW + 15 * 60_000);
});

test('the login that runs out first is refreshed, expired ones included; fresh or missing ones never', () => {
  const login = (id, expiresAt) => ({ account: { id }, expiresAt });
  const logins = [login('fresh', NOW + 5 * HOUR), login('soon', NOW + 3 * 60_000), login('later', NOW + 30 * 60_000), login('expired', NOW - HOUR), login('none', null)];
  assert.equal(nextLoginToRefresh(logins, NOW).id, 'expired');
  assert.equal(nextLoginToRefresh([login('soon', NOW + 3 * 60_000), login('fresh', NOW + 5 * HOUR)], NOW).id, 'soon');
  // Claude Code refreshes only in the last ~5 minutes: a login with 30 minutes left is not due yet.
  assert.equal(nextLoginToRefresh([login('later', NOW + 30 * 60_000)], NOW), null);
  assert.equal(nextLoginToRefresh([login('fresh', NOW + 5 * HOUR), login('none', null)], NOW), null);
});

test('an account past its "until" date is never primed', () => {
  const expired = { priority: [{ ...config.priority[0], until: '2026-10-13' }, config.priority[1]] };
  const usage = new Map([['A', limits(null)], ['B', limits(null)]]);
  assert.equal(nextAccountToPrime({ accounts, usageById: usage, config: expired, primes: {}, now: NOW }).id, 'B');
});
