'use strict';
// "Lịch sử theo ngày": per account and day, how much of its 5h windows was used, how long it was the
// account in use, and how often the rotation switched to it — rebuilt from the autoswitch log, which
// has held the account in use and its % every minute (plus every switch) since 11/10/2026.
// Written to history-summary.json for the menu bar app.
const fs = require('node:fs');
const path = require('node:path');

const SUMMARY_PATH = path.join(__dirname, 'history-summary.json');
const MAX_GAP_MINUTES = 5; // a longer gap between runs (Mac asleep, Orca closed) is not time in use
const WINDOW_RESET_DROP = 30; // a fall bigger than this means a new 5h window; smaller ones are noise
const FIVE_HOURS = 5 * 3_600_000;
// Right after a switch Orca keeps reporting the outgoing account's % for the incoming one for a while
// (24/10: switched in at 1%, read as 94% a minute later, then 32%).
const LINGER_MS = 20 * 60_000;
const pct = (s) => Number(s.replace('~', ''));

// One log line: "2026-10-24 16:05:57 [switch] <text>".
const LINE = /^(\d{4}-\d{2}-\d{2}) (\d{2}):(\d{2}):(\d{2}) \[([\w-]+)\] (.*)$/;
// [stay] <account> 46% < trần 95% (…)  /  [stay] <account> 100% ≥ trần 95% nhưng không còn acc …
const STAY = /^(.+?) (~?\d+)% (?:<|≥) trần /;
// [switch] [khe cũ của <owner>: ]<from> 97% ≥ trần 95% (…) → <to> 0%
const SWITCH_AT_CAP = /^(?:khe cũ của (.+?): )?(.+?) (~?\d+)% ≥ trần .*? → (.+?) (~?\d+)%/;
// [switch] <from>: 1 pane báo hết hạn mức → <to> 31%
const SWITCH_STUCK = /^(.+?): \d+ pane báo hết hạn mức → (.+?) (~?\d+)%/;
// [switch] <from> hết hạn dùng (2026-11-04) → <to> 12%
const SWITCH_EXPIRED = /^(.+?) hết hạn dùng \(.+?\) → (.+?) (~?\d+)%/;
// [switch] chọn trên menubar: <to> → khe chung…  /  chọn trong Orca: <to> → khe chung…
const SWITCH_BY_HAND = /^chọn (?:trên menubar|trong Orca): (.+?) → khe chung/;
// [rescue] khe cũ của <owner> (1 pane hết hạn mức) → <to> 0% · …
const RESCUE = /^khe cũ của (.+?) \(\d+ pane hết hạn mức\) → (.+?) (~?\d+)%/;

function emptyDay(date) {
  return { date, switches: 0, accounts: {} };
}

/**
 * Rebuilds per-day usage from log lines. Two timelines run side by side: the shared login (a [stay]
 * line every run, so its % is followed minute by minute) and the old profile folder (known only at
 * its switches). A rise of the account in use counts as used; a big fall is a new window.
 *
 * @param {string[]} lines  log lines, oldest first
 * @returns {Object<string, {date, switches, accounts: Object<string, {used, liveMinutes, switchesTo}>}>}
 */
function summarizeLog(lines) {
  const days = {};
  const entry = (date, account) => {
    days[date] ??= emptyDay(date);
    return (days[date].accounts[account] ??= { used: 0, liveMinutes: 0, switchesTo: 0 });
  };
  const shared = { account: null, last: null, at: null, linger: null };
  const old = { account: null, last: null };
  // Highest % seen per account lately, from either timeline. Logged readings swing between fresh and
  // stale (and a switch can land on a stale %), so a small fall within 5 h is the old reading, not a
  // new window — without this the swings were counted again and again (650% in a day).
  const known = {};
  const seen = (account, value, at) => {
    const k = known[account];
    const v = k && at - k.at < FIVE_HOURS && value < k.pct && k.pct - value <= WINDOW_RESET_DROP ? k.pct : value;
    known[account] = { pct: v, at };
    return v;
  };
  // Adds the rise from `from` to `to` (a fall bigger than WINDOW_RESET_DROP is a fresh window).
  const consume = (date, account, from, to) => {
    if (from == null || to == null) return;
    if (to >= from) entry(date, account).used += to - from;
    else if (from - to > WINDOW_RESET_DROP) entry(date, account).used += to;
  };
  const switched = (date, to) => {
    days[date] ??= emptyDay(date);
    days[date].switches += 1;
    entry(date, to).switchesTo += 1;
  };

  for (const raw of lines) {
    const m = LINE.exec(raw);
    if (!m) continue;
    const [, date, hh, mm, ss, tag, text] = m;
    const at = new Date(`${date}T${hh}:${mm}:${ss}`).getTime();

    if (tag === 'stay') {
      const s = STAY.exec(text);
      if (!s) continue;
      const [, account, used] = s;
      const l = shared.linger;
      if (l && account === shared.account && at < l.until && Math.abs(pct(used) - l.value) <= 6 && pct(used) > (shared.last ?? 0) + 10) {
        continue; // the outgoing account's % still showing for this one
      }
      const value = seen(account, pct(used), at);
      if (account === shared.account) {
        consume(date, account, shared.last, value);
        if (shared.at != null) entry(date, account).liveMinutes += Math.min((at - shared.at) / 60_000, MAX_GAP_MINUTES);
      }
      Object.assign(shared, { account, last: value, at });
      continue;
    }
    if (tag === 'rescue') {
      const r = RESCUE.exec(text);
      if (!r) continue;
      if (old.account) consume(date, old.account, old.last, seen(old.account, 100, at)); // its panes stopped: it ran out
      Object.assign(old, { account: r[2], last: seen(r[2], pct(r[3]), at) });
      switched(date, r[2]);
      continue;
    }
    if (tag === 'release') {
      Object.assign(old, { account: null, last: null });
      continue;
    }
    if (tag !== 'switch') continue;

    const cap = SWITCH_AT_CAP.exec(text);
    if (cap) {
      const [, owner, from, used, to, toUsed] = cap;
      const line = owner ? old : shared;
      const fromValue = seen(from, pct(used), at);
      if (from === line.account) consume(date, from, line.last, fromValue);
      Object.assign(line, { account: to, last: seen(to, pct(toUsed), at), at: owner ? undefined : at });
      if (!owner) shared.linger = { value: fromValue, until: at + LINGER_MS };
      switched(date, to);
      continue;
    }
    const stuck = SWITCH_STUCK.exec(text);
    if (stuck) {
      if (stuck[1] === shared.account) consume(date, stuck[1], shared.last, seen(stuck[1], 100, at)); // its panes stopped: it ran out
      Object.assign(shared, { account: stuck[2], last: seen(stuck[2], pct(stuck[3]), at), at, linger: { value: 100, until: at + LINGER_MS } });
      switched(date, stuck[2]);
      continue;
    }
    const expired = SWITCH_EXPIRED.exec(text);
    if (expired) {
      Object.assign(shared, { account: expired[2], last: seen(expired[2], pct(expired[3]), at), at });
      switched(date, expired[2]);
      continue;
    }
    const byHand = SWITCH_BY_HAND.exec(text);
    if (byHand) {
      Object.assign(shared, { account: byHand[1], last: null, at });
      switched(date, byHand[1]);
    }
  }
  return days;
}

/**
 * Log labels ("email" or "email (organization)") → Orca account ids where one account matches; a bare
 * email shared by several organizations (logs before 14/10) stays a label.
 */
function labelToAccountId(accounts) {
  const map = new Map();
  for (const a of accounts) {
    map.set(`${a.email} (${a.organizationName})`, a.id);
    if (accounts.filter((b) => b.email === a.email).length === 1) map.set(a.email, a.id);
  }
  return map;
}

/** history-summary.json: the last `dayCount` days, newest first, accounts keyed by Orca id when known. */
function buildSummary(days, accounts, dayCount, now) {
  const ids = labelToAccountId(accounts);
  const out = [];
  for (let i = 0; i < dayCount; i++) {
    const d = new Date(now);
    d.setDate(d.getDate() - i);
    const date = d.toLocaleDateString('sv-SE');
    const day = days[date] ?? emptyDay(date);
    const byAccount = {};
    for (const [label, e] of Object.entries(day.accounts)) {
      const key = ids.get(label) ?? label;
      const into = (byAccount[key] ??= { used: 0, liveMinutes: 0, switchesTo: 0 });
      into.used += e.used;
      into.liveMinutes += e.liveMinutes;
      into.switchesTo += e.switchesTo;
    }
    for (const e of Object.values(byAccount)) {
      e.used = Math.round(e.used);
      e.liveMinutes = Math.round(e.liveMinutes);
    }
    out.push({ date, switches: day.switches, accounts: byAccount });
  }
  return { generatedAt: now, days: out };
}

/** Re-reads the whole log (≈2 MB for two weeks, a few ms) and rewrites history-summary.json. */
function writeHistorySummary({ logPath, accounts, now, dayCount = 7 }) {
  const lines = fs.readFileSync(logPath, 'utf8').split('\n');
  const summary = buildSummary(summarizeLog(lines), accounts, dayCount, now);
  fs.writeFileSync(`${SUMMARY_PATH}.tmp`, JSON.stringify(summary));
  fs.renameSync(`${SUMMARY_PATH}.tmp`, SUMMARY_PATH);
}

module.exports = { summarizeLog, buildSummary, labelToAccountId, writeHistorySummary };
