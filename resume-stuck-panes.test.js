'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { claudePanesIn, showsUsageLimit } = require('./resume-stuck-panes');

const pane = (handle, extra = {}) => ({ handle, agentIdentity: 'claude', connected: true, writable: true, orphaned: false, ...extra });

test('only live, writable Claude panes on the given login are candidates', () => {
  const panes = [
    pane('shared'),
    pane('own-profile'),
    pane('shared', { agentIdentity: null }),
    pane('shared', { connected: false }),
    pane('shared', { writable: false }),
    pane('shared', { orphaned: true })
  ];
  assert.deepEqual(claudePanesIn(panes, new Set(['shared'])), [pane('shared')]);
});

// Screens captured from a Claude Code 2.1.309 pane in Orca 1.4.237.
const SEP = '─'.repeat(40);
test('a session waiting at the usage limit is stuck', () => {
  assert.equal(showsUsageLimit([
    '❯ Trả lời đúng một từ: MOT',
    "  ⎿  You've hit your session limit · resets 4:40am (Asia/Saigon)",
    '⏺ Usage limit reached · continuing automatically at 4:40am · esc to cancel',
    '✻ Churned for 0s · done 2:06 AM',
    SEP, '❯', SEP,
    '  ⚠ Usage limit reached · limit resets 4:40am',
    '    Continuing automatically at 4:40am · esc to cancel',
    '  ⏵⏵ auto mode on (shift+tab to cycle) · ← 11 agents',
    '', ''
  ]), true);
});

test('a teammate stopped by the limit, with no waiting footer, is stuck', () => {
  assert.equal(showsUsageLimit([
    "● Teammate @spa-pos failed: You've hit your session limit · resets 2:40am (Asia/Saigon)",
    SEP, '❯', SEP, '  ⏵⏵ auto mode on'
  ]), true);
});

test('a notice already followed by newer work is not stuck', () => {
  assert.equal(showsUsageLimit([
    "  ⎿  You've hit your session limit · resets 4:40am",
    '❯ tiếp tục', '⏺ Đang chạy test', '  ⎿  ok 1', '  ⎿  ok 2', '  ⎿  ok 3', '  ⎿  ok 4', '⏺ Xong.',
    SEP, '❯', SEP, '  ⏵⏵ auto mode on'
  ]), false);
});
