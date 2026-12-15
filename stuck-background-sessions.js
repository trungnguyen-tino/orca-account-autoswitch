'use strict';
// Background sessions (/bg, or ← in agent view) stopped at a usage limit. The Claude Code daemon runs
// them on its own copy of the login and re-reads the Keychain only when that copy is due for refresh
// (~8 h, ~/.claude/daemon.log "auth: proactive refresh"), so a move of the shared login never reaches
// them (22/11 20:10–21:12: "Thiết kế trang chủ Phase 7" kept answering "resets 12:10am", account A's
// window, through six moves). Nothing here can unstick one, so they are only reported: the session is
// stopped (`claude agents`) and resumed in a normal pane, where it runs on the shared login.
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { liveSessionProcesses, isBackgroundSession, SHARED_SESSIONS_DIR } = require('./resume-stuck-panes');

const PROJECTS_DIR = path.join(os.homedir(), '.claude', 'projects');
// Limit notices sit at the very end of a transcript; tool outputs earlier on can be megabytes.
const TAIL_BYTES = 256 * 1024;
// "You've hit your 5-hour limit · resets 12:10am (Asia/Saigon)" (2.1.330), "… session limit · …" (older).
const LIMIT_ERROR = /You[’']ve hit your (?:[\w-]+ )?limit · resets /;

/**
 * The limit notice a transcript ends on, or null: its last assistant entry is Claude Code's limit
 * error and no prompt was sent after it (local commands such as /exit are stored wrapped in "<…>" tags
 * and do not count). `lines` are JSONL lines, oldest first.
 */
function lastLimitNotice(lines) {
  for (let i = lines.length - 1; i >= 0; i -= 1) {
    let entry;
    try {
      entry = JSON.parse(lines[i]);
    } catch {
      continue; // blank line, or the cut first line of a tail
    }
    const content = entry.message?.content;
    const text = typeof content === 'string' ? content
      : Array.isArray(content) ? content.map((part) => part?.text ?? '').join(' ') : '';
    if (entry.type === 'user' && !text.trimStart().startsWith('<')) return null;
    if (entry.type === 'assistant') return entry.isApiErrorMessage && LIMIT_ERROR.test(text) ? text.trim() : null;
  }
  return null;
}

/**
 * Accounts whose 5h or weekly window resets at the clock time a notice names ("resets 12:10am"), i.e.
 * the account the session is stuck on. Claude Code prints that time rounded to the minute, in local time.
 */
function accountIdsResettingAt(notice, windows) {
  const time = notice.match(/resets .*?\b(\d{1,2})(?::(\d{2}))?\s*([ap]m)\b/i);
  if (!time) return [];
  const minute = ((Number(time[1]) % 12) + (time[3].toLowerCase() === 'pm' ? 12 : 0)) * 60 + Number(time[2] ?? 0);
  const sameClockTime = (resetsAt) => {
    const at = new Date(Math.round(resetsAt / 60_000) * 60_000);
    const diff = Math.abs(at.getHours() * 60 + at.getMinutes() - minute);
    return Math.min(diff, 1440 - diff) <= 1;
  };
  return Object.entries(windows ?? {})
    .filter(([, w]) => [w?.session, w?.weekly].some((win) => win?.resetsAt && sameClockTime(win.resetsAt)))
    .map(([id]) => id);
}

function transcriptPath(sessionId, projectsDir) {
  for (const dir of fs.readdirSync(projectsDir)) {
    const file = path.join(projectsDir, dir, `${sessionId}.jsonl`);
    if (fs.existsSync(file)) return file;
  }
  return null;
}

function tailLines(file) {
  const fd = fs.openSync(file, 'r');
  try {
    const { size } = fs.fstatSync(fd);
    const length = Math.min(size, TAIL_BYTES);
    const buffer = Buffer.alloc(length);
    fs.readSync(fd, buffer, 0, length, size - length);
    return buffer.toString('utf8').split('\n');
  } finally {
    fs.closeSync(fd);
  }
}

/** Running background sessions whose transcript ends on a usage-limit notice: { sessionId, name, cwd, notice }. */
function findStuckBackgroundSessions({ sessionsDir = SHARED_SESSIONS_DIR, projectsDir = PROJECTS_DIR } = {}) {
  const stuck = [];
  for (const { file, command } of liveSessionProcesses(sessionsDir)) {
    // No --session-id: a foreground session, or a spare the daemon keeps warm for the next /bg.
    const sessionId = isBackgroundSession(command) && command.match(/--session-id ([0-9a-f-]{36})\b/)?.[1];
    if (!sessionId) continue;
    const transcript = transcriptPath(sessionId, projectsDir);
    const notice = transcript && lastLimitNotice(tailLines(transcript));
    if (!notice) continue;
    let info = {};
    try {
      info = JSON.parse(fs.readFileSync(file, 'utf8'));
    } catch {
      // name and folder unknown; the session id is enough to resume it
    }
    stuck.push({ sessionId, name: info.name ?? sessionId, cwd: info.cwd ?? '', notice });
  }
  return stuck;
}

module.exports = { lastLimitNotice, accountIdsResettingAt, findStuckBackgroundSessions };
