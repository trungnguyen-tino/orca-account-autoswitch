'use strict';
// A Claude session stopped at a usage limit waits for THAT account's reset ("Continuing automatically
// at 2:40am") and does not retry when its login changes. A new prompt is what makes it send again,
// now with the new account, so after a login move every Orca pane on that login (the shared one, or
// an old profile folder) whose screen ends with a usage-limit notice gets one "continue" prompt.
// Panes on a login that did not change are left alone: they would only hit the same limit again and
// lose their automatic resume. Panes are found through the `orca` CLI (terminal list/read/send).
const { execFileSync } = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const ORCA_CLI = '/Applications/Orca.app/Contents/Resources/bin/orca';
const SHARED_SESSIONS_DIR = path.join(os.homedir(), '.claude', 'sessions');
// The lines Claude Code itself prints when a request hits a usage limit — only in its own shapes, so a
// conversation that merely talks about limits is not taken for a stuck one (24/10 16:57: an answer
// quoting "Usage limit reached" triggered a needless switch):
//   ⎿  You've hit your session limit · resets 4:40am (Asia/Saigon)
//   ● Teammate @frontend failed: You've hit your session limit · resets 2:40am (Asia/Saigon)
//   ● Agent "Phase 12a" failed: … API error: You've hit your session limit · resets 5:10pm …
//   ⏺ Usage limit reached again · continuing automatically at 5:10pm · esc to cancel
const LIMIT_NOTICE = [
  /^(?:⎿\s*)?You[’']ve hit your (?:\w+ )?limit · resets /,
  /^[⏺●]\s*(?:Teammate|Agent)\b.* failed: .*You[’']ve hit your (?:\w+ )?limit · resets /,
  /^[⏺●]\s*Usage limit reached(?: again)? · continuing automatically /
];
const isLimitNotice = (line) => LIMIT_NOTICE.some((re) => re.test(line));
// Stopped teammates and sub-agents do not resume with their lead: the lead has to message them again.
const RESUME_TEXT = 'Acc Claude vừa được đổi vì acc cũ hết hạn mức. Làm tiếp việc đang dở. '
  + 'Teammate hoặc sub-agent nào đã dừng vì hết hạn mức (session/usage limit) thì nhắn lại cho từng cái chạy tiếp '
  + 'đúng việc đang làm; cái nào không nhắn được thì chạy lại việc đó.';

function orca(args) {
  return JSON.parse(execFileSync(ORCA_CLI, [...args, '--json'], { encoding: 'utf8', timeout: 20_000, stdio: ['ignore', 'pipe', 'ignore'] }));
}

/**
 * The Claude processes still running on one config folder: Claude Code writes
 * <config dir>/sessions/<pid>.json; `command` is the process's command line followed by its environment.
 */
function liveSessionProcesses(sessionsDir) {
  let files = [];
  try {
    files = fs.readdirSync(sessionsDir).filter((f) => /^\d+\.json$/.test(f));
  } catch {
    return [];
  }
  const processes = [];
  for (const file of files) {
    try {
      const command = execFileSync('ps', ['eww', '-o', 'command=', '-p', String(Number.parseInt(file, 10))], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] });
      processes.push({ file: path.join(sessionsDir, file), command });
    } catch {
      // process gone: a leftover session file
    }
  }
  return processes;
}

/**
 * A background session (/bg, or ← in agent view) runs under the Claude Code daemon, which gives it the
 * daemon's own copy of the login: a login move never reaches it, so prompting it only meets the same
 * limit again (stuck-background-sessions.js reports those). It also carries the ORCA_TERMINAL_HANDLE of
 * whichever pane started the daemon, not a pane of its own (22/11: every background session pointed at
 * one closed pane in one project and was taken for a stuck pane after each of six moves).
 */
const isBackgroundSession = (command) => /\bCLAUDE_CODE_SESSION_KIND=bg\b/.test(command);

/** Orca pane handles of the foreground Claude processes running on one config folder (ORCA_TERMINAL_HANDLE). */
function paneHandlesOf(sessionsDir) {
  const handles = new Set();
  for (const { command } of liveSessionProcesses(sessionsDir)) {
    if (isBackgroundSession(command)) continue;
    const handle = command.match(/\bORCA_TERMINAL_HANDLE=(term_[0-9a-f-]+)/)?.[1];
    if (handle) handles.add(handle);
  }
  return handles;
}

/** Live, writable Claude panes among `handles`. */
function claudePanesIn(terminals, handles) {
  return terminals.filter((t) => t.agentIdentity === 'claude' && t.connected && t.writable && !t.orphaned
    && handles.has(t.handle));
}

// The footer Claude Code shows only while it waits for a reset, under the input box ("⚠ Usage limit
// reached · limit resets 5:10pm" / "Continuing automatically at 5:10pm · esc to cancel").
const WAITING_FOOTER = /^(?:⚠\s*Usage limit reached|Continuing automatically at)/;

/**
 * Claude Code wraps long lines itself, so one message spans several screen rows; a continuation row
 * starts with a letter, digit or quote, a new item with a marker (⏺ ● ⎿ ❯ ✻ - …). Rows are joined back
 * into items so a notice split over rows is still seen whole.
 */
function joinWrappedRows(rows) {
  const items = [];
  for (const row of rows) {
    if (items.length && /^[\p{L}\p{N}"“'(]/u.test(row)) items[items.length - 1] += ` ${row}`;
    else items.push(row);
  }
  return items;
}

/**
 * True when the rendered screen shows the session stopped at a usage limit: the waiting footer under
 * the input box (anywhere below it — a lead's agent panel can push it far from the bottom, 24/10), or one
 * of Claude Code's own limit notices answering the latest prompt, among the last items of the
 * conversation (which ends at the input line, the last "❯"). Orca's list `preview` is only the last
 * emitted line, often blank or a spinner, so the screen is read instead.
 */
function showsUsageLimit(screenLines) {
  const meaningful = screenLines.map((l) => l.trim()).filter((l) => l && !/^[─━-]+$/.test(l));
  const input = meaningful.findLastIndex((l) => l.startsWith('❯'));
  if (input >= 0 && meaningful.slice(input + 1).some((l) => WAITING_FOOTER.test(l))) return true;
  const conversation = joinWrappedRows(input >= 0 ? meaningful.slice(0, input) : meaningful);
  const lastPrompt = conversation.findLastIndex((l) => l.startsWith('❯'));
  return conversation.slice(lastPrompt + 1).slice(-8).some(isLimitNotice);
}

function readScreen(handle) {
  return orca(['terminal', 'read', '--terminal', handle, '--screen']).result?.terminal?.tail ?? [];
}

/** Claude panes running on the config folder `sessionsDir` belongs to that are stopped at a usage limit. */
function findStuckPanes(sessionsDir = SHARED_SESSIONS_DIR) {
  const handles = paneHandlesOf(sessionsDir);
  if (handles.size === 0) return [];
  return claudePanesIn(orca(['terminal', 'list']).result?.terminals ?? [], handles).filter((pane) => {
    try {
      return showsUsageLimit(readScreen(pane.handle));
    } catch {
      return false; // pane closed meanwhile
    }
  });
}

/** Sends the continue prompt to each pane; returns the panes it reached (or would, on a dry run). */
function resumePanes(panes, { dryRun = false } = {}) {
  const reached = [];
  for (const pane of panes) {
    if (!dryRun) {
      try {
        orca(['terminal', 'send', '--terminal', pane.handle, '--text', RESUME_TEXT, '--enter']);
      } catch {
        continue; // pane closed meanwhile
      }
    }
    reached.push(pane.title || pane.handle);
  }
  return reached;
}

module.exports = { claudePanesIn, showsUsageLimit, findStuckPanes, resumePanes, liveSessionProcesses, isBackgroundSession, SHARED_SESSIONS_DIR };
