'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { summarizeLog, buildSummary } = require('./usage-history');

// Lines in the exact shapes the autoswitch log has used since 11/10.
const log = [
  '2026-10-23 23:50:00 [stay] a@x 40% < trần 95% (ngoài giờ)',
  '2026-10-23 23:51:00 [stay] a@x 50% < trần 95% (ngoài giờ)',
  '2026-10-24 00:01:00 [stay] a@x 60% < trần 95% (ngoài giờ)', // 10-minute gap counts as 5
  '2026-10-24 00:02:00 [switch] a@x 96% ≥ trần 95% (ngoài giờ) → b@x (Org B) 10%',
  '2026-10-24 00:03:00 [stay] b@x (Org B) 20% < trần 95% (ngoài giờ)',
  '2026-10-24 00:04:00 [switch] b@x (Org B): 2 pane báo hết hạn mức → a@x 5%',
  '2026-10-24 00:05:00 [stay] a@x 3% < trần 95% (ngoài giờ)', // small fall: noise, not a new window
  '2026-10-24 05:05:00 [stay] a@x 1% < trần 95% (ngoài giờ)',
  '2026-10-24 05:06:00 [stay] a@x 90% < trần 95% (ngoài giờ)',
  '2026-10-24 05:07:00 [stay] a@x 12% < trần 95% (ngoài giờ)', // fell 78: a new window, 12 used in it
  '2026-10-24 06:00:00 [rescue] khe cũ của o@x (1 pane hết hạn mức) → c@x 0% · gõ tiếp 1 pane: P',
  '2026-10-24 07:00:00 [switch] khe cũ của o@x: c@x 95% ≥ trần 95% (ngoài giờ) → d@x 0%',
  '2026-10-24 08:00:00 [rescue] khe cũ của o@x (1 pane hết hạn mức) → e@x 0% · gõ tiếp 1 pane: P',
  '2026-10-24 09:00:00 [switch] chọn trên menubar: b@x (Org B) → khe chung',
  '2026-10-24 09:01:00 [stay] b@x (Org B) 30% < trần 95% (ngoài giờ)',
  '2026-10-24 09:02:00 [stay] b@x (Org B) 35% < trần 95% (ngoài giờ)',
  'garbage line',
  '2026-10-24 09:03:00 [stay] b@x (Org B): không đọc được usage tin cậy'
];

test('rebuilds use per account and day from the shared login and the old profile folder', () => {
  const days = summarizeLog(log);
  assert.equal(days['2026-10-23'].accounts['a@x'].used, 10);
  const day = days['2026-10-24'].accounts;
  // a: 50→60 (10) + 60→96 at the switch (36) + new window 12 + 1→90 (89) = 147; noise falls add nothing.
  assert.equal(day['a@x'].used, 10 + 36 + 89 + 12);
  // b: 10→20 (10), then its panes stopped → ran out (80); by hand at 30, then 30→35 (5).
  assert.equal(day['b@x (Org B)'].used, 10 + 80 + 5);
  // old folder: c 0→95, d ran out at the rescue (100), e not finished yet.
  assert.equal(day['c@x'].used, 95);
  assert.equal(day['d@x'].used, 100);
  assert.equal(days['2026-10-24'].switches, 6);
  assert.equal(day['a@x'].switchesTo, 1);
  assert.equal(day['b@x (Org B)'].switchesTo, 2);
});

test('time in use counts gaps between runs, capped at 5 minutes', () => {
  const days = summarizeLog(log);
  assert.equal(days['2026-10-23'].accounts['a@x'].liveMinutes, 1);
  assert.equal(Math.round(days['2026-10-24'].accounts['a@x'].liveMinutes), 5 + 1 + 5 + 1 + 1);
});

test('the summary keeps the last days newest first and keys accounts by Orca id when unambiguous', () => {
  const accounts = [
    { id: 'A', email: 'a@x', organizationName: 'Org A' },
    { id: 'B', email: 'b@x', organizationName: 'Org B' },
    { id: 'B2', email: 'b@x', organizationName: 'Org B2' }
  ];
  const summary = buildSummary(summarizeLog(log), accounts, 3, new Date(2026, 9, 24, 12).getTime());
  assert.deepEqual(summary.days.map((d) => d.date), ['2026-10-24', '2026-10-23', '2026-10-22']);
  assert.equal(summary.days[0].accounts.A.used, 147);
  assert.equal(summary.days[0].accounts.B.used, 95); // "b@x (Org B)" → B
  assert.equal(summary.days[0].accounts['c@x'].used, 95); // unknown to Orca: stays a label
  assert.deepEqual(summary.days[2], { date: '2026-10-22', switches: 0, accounts: {} });
});

test('readings swinging between fresh and stale, and switches onto a stale %, are not counted twice', () => {
  const days = summarizeLog([
    '2026-10-24 16:30:00 [stay] m@x 80% < trần 95% (ngoài giờ)',
    '2026-10-24 16:31:00 [stay] m@x 95% < trần 96% (ngoài giờ)',
    '2026-10-24 16:32:00 [stay] m@x 80% < trần 96% (ngoài giờ)', // stale again
    '2026-10-24 16:33:00 [stay] m@x 96% < trần 97% (ngoài giờ)',
    '2026-10-24 16:34:00 [switch] m@x 98% ≥ trần 95% (ngoài giờ) → n@x 69%',
    '2026-10-24 16:35:00 [switch] n@x 98% ≥ trần 80% (ngoài giờ) → m@x 80%', // m back on a stale 80%
    '2026-10-24 16:36:00 [stay] m@x 99% < trần 100% (ngoài giờ)'
  ]);
  assert.equal(days['2026-10-24'].accounts['m@x'].used, 19); // 80 → 99 once
  assert.equal(days['2026-10-24'].accounts['n@x'].used, 29); // 69 → 98
});

test('the outgoing account\'s % still showing for the incoming one right after a switch is not counted', () => {
  const days = summarizeLog([
    '2026-10-20 00:30:57 [switch] b@x 95% ≥ trần 95% (ngoài giờ) → d@x 1%',
    '2026-10-20 00:32:00 [stay] d@x 94% < trần 95% (ngoài giờ)', // b's 95% lingering
    '2026-10-20 00:33:00 [stay] d@x 5% < trần 95% (ngoài giờ)',
    '2026-10-20 00:43:45 [stay] d@x 32% < trần 95% (ngoài giờ)'
  ]);
  assert.equal(days['2026-10-20'].accounts['d@x'].used, 31); // 1 → 32, not 1 → 94 + a new window of 32
});
