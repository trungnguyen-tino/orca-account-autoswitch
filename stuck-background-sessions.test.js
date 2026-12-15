'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawn } = require('node:child_process');
const { lastLimitNotice, accountIdsResettingAt, findStuckBackgroundSessions } = require('./stuck-background-sessions');

// Entries shaped like the end of the "Thiết kế trang chủ Phase 7" transcript (Claude Code 2.1.330, 22/11).
const NOTICE = "You've hit your 5-hour limit · resets 12:10am (Asia/Saigon)";
const limitError = JSON.stringify({ type: 'assistant', isApiErrorMessage: true, message: { role: 'assistant', content: [{ type: 'text', text: NOTICE }] } });
const answer = JSON.stringify({ type: 'assistant', message: { role: 'assistant', content: [{ type: 'text', text: 'Xong phase 7.' }] } });
const prompt = (text) => JSON.stringify({ type: 'user', message: { role: 'user', content: text } });
const toolResult = JSON.stringify({ type: 'user', message: { role: 'user', content: [{ type: 'tool_result', tool_use_id: 't1', content: 'ok' }] } });
const bookkeeping = ['file-history-snapshot', 'cost-state', 'last-prompt', 'tools-used'].map((type) => JSON.stringify({ type }));
const exitCommand = [
  prompt('<local-command-caveat>The command below was run directly in Claude Code, not sent to you</local-command-caveat>'),
  prompt('<command-name>/exit</command-name>\n<command-message>exit</command-message>'),
  prompt('<local-command-stdout>(no content)</local-command-stdout>')
];

test('a transcript ending on the limit error is stuck, through bookkeeping and local commands after it', () => {
  assert.equal(lastLimitNotice(['{"type":"assis', prompt('làm tiếp'), limitError, '']), NOTICE);
  assert.equal(lastLimitNotice([prompt('làm tiếp'), limitError, bookkeeping[0], ...exitCommand, ...bookkeeping.slice(1), '']), NOTICE);
});

test('a session that got a prompt, a tool result or an answer after the error is not stuck', () => {
  assert.equal(lastLimitNotice([limitError, prompt('Acc Claude vừa được đổi. Làm tiếp việc đang dở.')]), null);
  assert.equal(lastLimitNotice([limitError, prompt('tiếp'), answer, toolResult]), null);
  assert.equal(lastLimitNotice([limitError, prompt('tiếp'), answer]), null);
  assert.equal(lastLimitNotice([]), null);
});

test('only Claude Code\'s own limit error counts, not other API errors', () => {
  const overloaded = JSON.stringify({ type: 'assistant', isApiErrorMessage: true, message: { content: [{ type: 'text', text: 'API Error: 529 Overloaded' }] } });
  assert.equal(lastLimitNotice([overloaded]), null);
  const older = JSON.stringify({ type: 'assistant', isApiErrorMessage: true, message: { content: [{ type: 'text', text: "You've hit your session limit · resets 4:40am (Asia/Saigon)" }] } });
  assert.equal(lastLimitNotice([older]), "You've hit your session limit · resets 4:40am (Asia/Saigon)");
});

test('the stuck account is the one whose window resets at the notice\'s clock time', () => {
  const at = (h, m, s = 0) => new Date(2026, 10, 23, h, m, s).getTime();
  const windows = {
    work1: { session: { used: 100, resetsAt: at(0, 10, 0) + 26 }, weekly: { used: 40, resetsAt: at(20, 0) } },
    work2: { session: { used: 54, resetsAt: at(0, 39, 59) }, weekly: null },
    rounded: { session: { used: 10, resetsAt: at(4, 0) - 400 }, weekly: null }, // 3:59:59.6 → 4:00
    broken: null
  };
  assert.deepEqual(accountIdsResettingAt(NOTICE, windows), ['work1']);
  assert.deepEqual(accountIdsResettingAt("You've hit your 5-hour limit · resets 12:40am (Asia/Saigon)", windows), ['work2']);
  assert.deepEqual(accountIdsResettingAt("You've hit your session limit · resets 4am (Asia/Saigon)", windows), ['rounded']);
  assert.deepEqual(accountIdsResettingAt("You've hit your weekly limit · resets Nov 23, 8pm (Asia/Saigon)", windows), ['work1']);
  assert.deepEqual(accountIdsResettingAt("You've hit your 5-hour limit · resets 9:15pm", windows), []);
});

/** A live process whose `ps eww` line looks like a Claude session: args, then the environment. */
function fakeSession(args, env) {
  return spawn(process.execPath, ['-e', 'setTimeout(() => {}, 30000)', '--', ...args], { env: { ...process.env, ...env }, stdio: 'ignore' });
}

test('running background sessions stuck at a limit are found; foreground sessions and warm spares are not', async (t) => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'bg-stuck-'));
  const sessionsDir = path.join(root, 'sessions');
  const projectsDir = path.join(root, 'projects');
  fs.mkdirSync(sessionsDir);
  fs.mkdirSync(path.join(projectsDir, '-Volumes-DATA-DemoWorkspace'), { recursive: true });
  const ids = { stuck: '1b8ef5f5-8180-4cf9-a448-998af3721c38', working: '2c9f06a6-9291-4dfa-b559-aa9b0832d49d', foreground: '3da017b7-a3a2-4e0b-8c6a-bba0c943e5ae' };
  const transcript = (id, lines) => fs.writeFileSync(path.join(projectsDir, '-Volumes-DATA-DemoWorkspace', `${id}.jsonl`), `${lines.join('\n')}\n`);
  transcript(ids.stuck, [prompt('tiếp'), limitError, ...exitCommand]);
  transcript(ids.working, [limitError, prompt('tiếp')]);
  transcript(ids.foreground, [limitError]);

  const children = [
    [fakeSession(['--session-id', ids.stuck], { CLAUDE_CODE_SESSION_KIND: 'bg' }), 'Thiết kế trang chủ Phase 7'],
    [fakeSession(['--session-id', ids.working], { CLAUDE_CODE_SESSION_KIND: 'bg' }), 'đang chạy'],
    [fakeSession(['--session-id', ids.foreground], {}), 'pane thường'],
    [fakeSession(['--bg-spare'], { CLAUDE_CODE_SESSION_KIND: 'bg' }), 'spare']
  ];
  t.after(() => {
    for (const [child] of children) child.kill();
    fs.rmSync(root, { recursive: true, force: true });
  });
  // ps must see the new program and environment, not the forked test runner.
  await Promise.all(children.map(([child]) => new Promise((resolve) => child.once('spawn', resolve))));
  for (const [child, name] of children) {
    fs.writeFileSync(path.join(sessionsDir, `${child.pid}.json`), JSON.stringify({ pid: child.pid, name, cwd: '/Volumes/DATA/DemoWorkspace' }));
  }
  fs.writeFileSync(path.join(sessionsDir, '999999.json'), '{}'); // process long gone

  assert.deepEqual(findStuckBackgroundSessions({ sessionsDir, projectsDir }), [
    { sessionId: ids.stuck, name: 'Thiết kế trang chủ Phase 7', cwd: '/Volumes/DATA/DemoWorkspace', notice: NOTICE }
  ]);
});
