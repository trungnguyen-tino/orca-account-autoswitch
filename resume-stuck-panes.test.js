'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { claudePanesIn, showsUsageLimit, isBackgroundSession } = require('./resume-stuck-panes');

test('background sessions are told apart by the environment Claude Code gives them (22/11)', () => {
  const env = (kind) => `/Users/x/.local/share/claude/versions/2.1.330 --session-id 1b8ef5f5-8180-4cf9-a448-998af3721c38 HOME=/Users/x ${kind} ORCA_TERMINAL_HANDLE=term_d06e5b9d`;
  assert.equal(isBackgroundSession(env('CLAUDE_CODE_SESSION_KIND=bg')), true);
  assert.equal(isBackgroundSession('claude bg-spare --bg-spare /tmp/s.sock CLAUDE_CODE_SESSION_KIND=bg HOME=/Users/x'), true);
  assert.equal(isBackgroundSession(env('CLAUDE_CODE_ENTRYPOINT=cli')), false);
  assert.equal(isBackgroundSession(env('CLAUDE_CODE_SESSION_KIND=bgx')), false);
});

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
    "● Teammate @frontend failed: You've hit your session limit · resets 2:40am (Asia/Saigon)",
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

test('a lead whose agent panel pushes the waiting footer far from the bottom is stuck (24/10 16:44)', () => {
  assert.equal(showsUsageLimit([
    '❯ tôi bị reset máy bạn xem các sub agent các cái nào lỗi cho chạy tiếp đc ko ?',
    '⏺ Usage limit reached again · continuing automatically at 5:10pm · esc to cancel',
    "  ⎿  You've hit your session limit · resets 5:10pm (Asia/Saigon)",
    '✻ Cooked for 14h 12m 39s · done 4:44 PM · 1 shell still running',
    SEP, '❯', SEP,
    '  ⚠ Usage limit reached · limit resets 5:10pm',
    '    Continuing automatically at 5:10pm · esc to cancel · /usage-credits to continue now',
    '  ⏵⏵ bypass permissions on · 1 shell · ← 11 agents',
    '  ⏺ main',
    ...Array.from({ length: 9 }, (_, i) => `  ◯ agent-${i}  Working on step ${i}   1m · ↓ 300k tokens`),
    '  ↓ 2 more'
  ]), true);
});

test('a resumed lead with old limit lines above its latest prompt and a busy agent panel is not stuck', () => {
  assert.equal(showsUsageLimit([
    '⏺ Usage limit reached again · continuing automatically at 5:10pm · esc to cancel',
    "  ⎿  You've hit your session limit · resets 5:10pm (Asia/Saigon)",
    '❯ Acc Claude vừa được đổi vì acc cũ hết hạn mức. Làm tiếp việc đang dở.',
    '⏺ Em đang soát các agent.',
    SEP, '❯', SEP,
    '  ⏵⏵ bypass permissions on · ← 11 agents',
    '  ⏺ main',
    '  ◯ v7p3-p2  Adding liveBilling switch   1m 4s · ↓ 631.6k tokens'
  ]), false);
});

test('a conversation that only talks about usage limits is not stuck (24/10 16:57)', () => {
  assert.equal(showsUsageLimit([
    '❯ Đã đóng hết thử làm sao fix luôn triệt để các vấn đề',
    '⏺ Chào Sếp Trung — đã sửa triệt để.',
    '  2. Pane của lead có nhiều agent giờ được gõ tiếp: tool tìm dòng "⚠ Usage limit reached / Continuing',
    '  automatically at…" trên cả màn hình; câu "You\'ve hit your session limit" cũ không tính.',
    '  Kiểm tra: 77/77 test đạt.',
    SEP, '❯', SEP, '  ⏵⏵ bypass permissions on'
  ]), false);
});

test('a sub-agent stopped by the limit after the latest prompt is stuck, even when its notice wraps', () => {
  assert.equal(showsUsageLimit([
    '❯ chạy tiếp',
    '● Agent "Phase 12a: API and tests" failed: Agent terminated early due to an API',
    'error: You\'ve hit your session limit · resets 5:10pm (Asia/Saigon) (error type rate_limit, HTTP',
    '429, request id req_011CgLqkGy8x8uZ1CWkQfUJP, model sent to the API: claude-opus-5-5)',
    SEP, '❯', SEP, '  ⏵⏵ bypass permissions on'
  ]), true);
});

test('footer words written in the conversation, above the input box, do not count', () => {
  assert.equal(showsUsageLimit([
    '❯ giải thích dòng chân',
    '⏺ Dòng chân là:',
    '⚠ Usage limit reached · limit resets 5:10pm',
    'Continuing automatically at 5:10pm · esc to cancel',
    SEP, '❯', SEP, '  ⏵⏵ bypass permissions on'
  ]), false);
});
