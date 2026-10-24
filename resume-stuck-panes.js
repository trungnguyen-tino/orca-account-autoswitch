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
// Session limit, weekly limit, and the auto-resume footer Claude Code shows while it waits.
const LIMIT_NOTICE = /hit your (?:session |weekly |)limit|usage limit reached|continuing automatically at/i;
// Stopped teammates and sub-agents do not resume with their lead: the lead has to message them again.
const RESUME_TEXT = 'Acc Claude vừa được đổi vì acc cũ hết hạn mức. Làm tiếp việc đang dở. '
  + 'Teammate hoặc sub-agent nào đã dừng vì hết hạn mức (session/usage limit) thì nhắn lại cho từng cái chạy tiếp '
  + 'đúng việc đang làm; cái nào không nhắn được thì chạy lại việc đó.';

function orca(args) {
  return JSON.parse(execFileSync(ORCA_CLI, [...args, '--json'], { encoding: 'utf8', timeout: 20_000, stdio: ['ignore', 'pipe', 'ignore'] }));
}

/**
 * Orca pane handles of the Claude processes running on one config folder: Claude Code writes
 * <config dir>/sessions/<pid>.json, and each process inherits its pane's ORCA_TERMINAL_HANDLE.
 */
function paneHandlesOf(sessionsDir) {
  const handles = new Set();
  let files = [];
  try {
    files = fs.readdirSync(sessionsDir).filter((f) => /^\d+\.json$/.test(f));
  } catch {
    return handles;
  }
  for (const file of files) {
    let command;
    try {
      command = execFileSync('ps', ['eww', '-o', 'command=', '-p', String(Number.parseInt(file, 10))], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] });
    } catch {
      continue; // process gone: a leftover session file
    }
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

/**
 * True when a usage-limit notice is among the last lines of the rendered screen (the waiting footer,
 * or the error right above the prompt). Orca's list `preview` is only the last emitted line, often
 * blank or a spinner, so the screen is read instead; an older notice is pushed out by newer output.
 */
function showsUsageLimit(screenLines) {
  const meaningful = screenLines.map((l) => l.trim()).filter((l) => l && !/^[─━-]+$/.test(l));
  return meaningful.slice(-8).some((l) => LIMIT_NOTICE.test(l));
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

module.exports = { claudePanesIn, showsUsageLimit, findStuckPanes, resumePanes, SHARED_SESSIONS_DIR };
