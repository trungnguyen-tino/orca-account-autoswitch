'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { quietClaudePanes, screenText, buildPrompt, parseDecisions, reportPath, IDLE_MS } = require('./night-watch');

const NOW = new Date(2026, 9, 24, 2, 40).getTime();
const pane = (handle, quietFor, extra = {}) => ({ handle, agentIdentity: 'claude', connected: true, writable: true, orphaned: false, lastOutputAt: NOW - quietFor, ...extra });

test('only Claude panes quiet for 5 minutes are reviewed', () => {
  const panes = [pane('quiet', IDLE_MS), pane('busy', 60_000), pane('shell', IDLE_MS, { agentIdentity: null }), pane('closed', IDLE_MS, { connected: false })];
  assert.deepEqual(quietClaudePanes(panes, NOW).map((p) => p.handle), ['quiet']);
});

test('screen text drops blanks and separators', () => {
  assert.deepEqual(screenText(['❯ chạy test', '', '─────', '⏺ Xong.  ']), ['❯ chạy test', '⏺ Xong.']);
});

test('the prompt carries the safety rules and every pane under its code', () => {
  const prompt = buildPrompt([{ id: 'P1', title: 'Lane A', lines: ['⏺ Xong bước 1'] }, { id: 'P2', title: 'Lane B', lines: ['? Deploy prod?'] }]);
  assert.match(prompt, /TUYỆT ĐỐI KHÔNG duyệt/);
  assert.match(prompt, /### P1 — Lane A/);
  assert.match(prompt, /### P2 — Lane B/);
});

test('decisions come from structured output, or from JSON inside the text', () => {
  const decisions = [{ pane: 'P1', action: 'send', message: 'làm tiếp', reason: 'dừng giữa chừng' }];
  assert.deepEqual(parseDecisions(JSON.stringify({ structured_output: { decisions } })), decisions);
  assert.deepEqual(parseDecisions(JSON.stringify({ result: `Đây:\n${JSON.stringify({ decisions })}` })), decisions);
  assert.throws(() => parseDecisions(JSON.stringify({ is_error: true, result: 'limit' })), /limit/);
});

test('a night report is named after the evening it started', () => {
  assert.match(reportPath(new Date(2026, 9, 24, 2, 40).getTime()), /2026-10-23\.md$/);
  assert.match(reportPath(new Date(2026, 9, 23, 23, 10).getTime()), /2026-10-23\.md$/);
});
