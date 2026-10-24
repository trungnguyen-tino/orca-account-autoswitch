'use strict';
// Chế độ ngủ (config.nightWatch): every 10 minutes one Opus review reads the screens of the Claude panes
// that went quiet and tells each what to do next, so work keeps going while Sếp sleeps. Safe choices
// only: local, reversible work goes on; anything outward or hard to undo (deploy, push to main, deleting
// data, messages to customers, payments...) waits for Sếp and lands in the morning report
// (night-reports/<date>.md). Turns itself off when business hours start.
// Run by its own launch agent (com.trung.orca-night-watch.plist) with Orca's bundled Node:
// ELECTRON_RUN_AS_NODE=1 /Applications/Orca.app/Contents/MacOS/Orca night-watch.js [--dry-run]
const { execFileSync, spawnSync } = require('node:child_process');
const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { isBusinessHours } = require('./pick-next-account');
const { showsUsageLimit } = require('./resume-stuck-panes');

const dryRun = process.argv.includes('--dry-run');
const CONFIG_PATH = path.join(__dirname, 'config.json');
const STATE_PATH = path.join(__dirname, 'night-watch-state.json');
const REPORTS_DIR = path.join(__dirname, 'night-reports');
const ORCA_CLI = '/Applications/Orca.app/Contents/Resources/bin/orca';
const CLAUDE = path.join(os.homedir(), '.local/bin/claude'); // launchd's PATH has no ~/.local/bin
const IDLE_MS = 5 * 60_000; // a pane quiet this long is waiting for someone
const SCREEN_LINES = 60;
const SUPERVISOR_TIMEOUT_MS = 5 * 60_000;
const DECISION_SCHEMA = {
  type: 'object',
  properties: {
    decisions: {
      type: 'array',
      items: {
        type: 'object',
        properties: {
          pane: { type: 'string' },
          action: { type: 'string', enum: ['send', 'skip'] },
          message: { type: 'string' },
          needsOwner: { type: 'boolean' },
          reason: { type: 'string' }
        },
        required: ['pane', 'action', 'reason']
      }
    }
  },
  required: ['decisions']
};

const POLICY = `Sếp Trung đang ngủ. Bạn thay Sếp trông các phiên Claude Code đang chạy trên máy. Bên dưới là màn hình cuối của các phiên đã im lặng ít nhất 5 phút. Với từng phiên, quyết định gửi MỘT câu lệnh ngắn để nó làm tiếp (action "send"), hay để yên (action "skip").

Luật:
1. Phiên dừng giữa chừng (hết lượt, lỗi tạm, hỏi "có làm tiếp không", xong một bước mà kế hoạch còn bước sau) → send: bảo làm tiếp, nói rõ bước kế nếu màn hình cho thấy.
2. Phiên hỏi chọn phương án hoặc xin duyệt: được chọn phương án khuyến nghị (Recommended) hoặc phương án an toàn nhất NẾU việc chỉ ở local và đảo ngược được — sửa code, chạy test, build, commit trên nhánh riêng/worktree, tạo file nháp.
3. TUYỆT ĐỐI KHÔNG duyệt hay ra lệnh: deploy/release production, push hoặc merge vào main/master hay nhánh dùng chung, xoá dữ liệu/DB/file/nhánh, chạy migration trên server thật, gửi email/tin nhắn/bình luận cho khách hay người khác, thanh toán/mua, đổi DNS/tên miền, xoay hoặc in khoá bí mật, đăng nhập tài khoản mới, cài thêm MySQL hay dịch vụ. Gặp những việc này: send một câu bảo phiên KHÔNG làm việc đó, làm các phần khác không cần duyệt (nếu có) rồi dừng chờ Sếp sáng mai; needsOwner = true.
4. Phiên đã xong hẳn việc, đang báo cáo kết quả cho Sếp, hoặc chỉ chờ việc mới → skip.
5. Phiên đang đợi tiến trình khác (test/CI/hàng đợi lệnh nặng/agent con đang chạy) → skip, nó tự đi tiếp.
6. Không chắc → skip; needsOwner = true nếu phiên đang hỏi Sếp.
7. Câu gửi bằng tiếng Việt, ngắn, mở đầu "Sếp đang ngủ, phiên giám sát đêm nhắn:" để phiên biết đây không phải Sếp trực tiếp. Không bịa việc mới ngoài phạm vi phiên đang làm.

Trả về decisions cho MỌI phiên (pane = mã P1, P2...), reason ngắn gọn bằng tiếng Việt.`;

function log(tag, message) {
  console.log(`${new Date().toLocaleString('sv-SE')} [${tag}] ${message}`);
}

function readJson(file, fallback) {
  try {
    return JSON.parse(fs.readFileSync(file, 'utf8'));
  } catch {
    return fallback;
  }
}

function writeJson(file, data) {
  fs.writeFileSync(`${file}.tmp`, JSON.stringify(data, null, 2));
  fs.renameSync(`${file}.tmp`, file);
}

function orca(args) {
  return JSON.parse(execFileSync(ORCA_CLI, [...args, '--json'], { encoding: 'utf8', timeout: 20_000, stdio: ['ignore', 'pipe', 'ignore'] }));
}

/** Live, writable Claude panes with no output for IDLE_MS: they are waiting for someone. */
function quietClaudePanes(terminals, now) {
  return terminals.filter((t) => t.agentIdentity === 'claude' && t.connected && t.writable && !t.orphaned
    && t.lastOutputAt && now - t.lastOutputAt >= IDLE_MS);
}

/** Last meaningful screen lines (separators and blanks dropped). */
function screenText(lines) {
  return lines.map((l) => l.trimEnd()).filter((l) => l.trim() && !/^[\s─━▔-]+$/.test(l)).slice(-SCREEN_LINES);
}

function buildPrompt(panes) {
  const blocks = panes.map((p) => `### ${p.id} — ${p.title || 'không tên'}\n\`\`\`\n${p.lines.join('\n')}\n\`\`\``);
  return `${POLICY}\n\n${blocks.join('\n\n')}`;
}

/** Decisions from `claude -p --output-format json --json-schema`: structured output, else JSON in the text. */
function parseDecisions(stdout) {
  const out = JSON.parse(stdout);
  if (out.is_error) throw new Error(String(out.result ?? 'lỗi không rõ').slice(0, 200));
  const structured = out.structured_output ?? JSON.parse(String(out.result).match(/\{[\s\S]*\}/)?.[0] ?? '{}');
  return Array.isArray(structured.decisions) ? structured.decisions : [];
}

/** One Opus review on the shared login (~/.claude); no tools, MCP, settings or hooks. */
function runSupervisor(prompt) {
  const args = [
    '-p', '--model', 'opus', '--tools', '', '--strict-mcp-config', '--setting-sources', '',
    '--no-session-persistence', '--disable-slash-commands', '--output-format', 'json',
    '--json-schema', JSON.stringify(DECISION_SCHEMA)
  ];
  const run = spawnSync(CLAUDE, args, { cwd: os.tmpdir(), input: prompt, encoding: 'utf8', timeout: SUPERVISOR_TIMEOUT_MS });
  if (run.error) throw run.error;
  if (!run.stdout?.trim()) throw new Error((run.stderr || `exit ${run.status}`).trim().slice(0, 200));
  return parseDecisions(run.stdout);
}

/** Report of the night that started on the evening before `now` when it is still before noon. */
function reportPath(now) {
  const d = new Date(now);
  if (d.getHours() < 12) d.setDate(d.getDate() - 1);
  return path.join(REPORTS_DIR, `${d.toLocaleDateString('sv-SE')}.md`);
}

function appendReport(now, lines) {
  fs.mkdirSync(REPORTS_DIR, { recursive: true });
  const file = reportPath(now);
  if (!fs.existsSync(file)) fs.writeFileSync(file, `# Báo cáo chế độ ngủ — đêm ${path.basename(file, '.md')}\n\n`);
  fs.appendFileSync(file, `${lines.join('\n')}\n`);
}

const clock = (ms) => new Date(ms).toLocaleTimeString('vi-VN', { hour: '2-digit', minute: '2-digit' });

/** Business hours started: the mode turns off and the morning report gets its summary. */
function turnOff(config, now) {
  writeJson(CONFIG_PATH, { ...config, nightWatch: false });
  const file = reportPath(now);
  const body = fs.existsSync(file) ? fs.readFileSync(file, 'utf8') : '';
  const sent = (body.match(/· gửi:/g) ?? []).length;
  const waiting = (body.match(/CHỜ SẾP/g) ?? []).length;
  appendReport(now, ['', `**${clock(now)} — tự tắt (đầu giờ hành chính):** ${sent} lần nhắc phiên làm tiếp, ${waiting} việc chờ Sếp quyết.`]);
  log('night-off', `đầu giờ hành chính → tắt chế độ ngủ; báo cáo: ${file}`);
}

async function main() {
  const config = readJson(CONFIG_PATH, null);
  if (!config?.nightWatch) return;
  const now = Date.now();
  if (isBusinessHours(now, config.businessHours)) return dryRun ? log('dry-run', 'sẽ tắt chế độ ngủ') : turnOff(config, now);

  const state = readJson(STATE_PATH, { panes: {} });
  const quiet = quietClaudePanes(orca(['terminal', 'list']).result?.terminals ?? [], now);
  const panes = [];
  for (const t of quiet) {
    let lines;
    try {
      lines = screenText(orca(['terminal', 'read', '--terminal', t.handle, '--screen']).result?.terminal?.tail ?? []);
    } catch {
      continue; // pane closed meanwhile
    }
    if (showsUsageLimit(lines)) continue; // the account switcher resumes these
    const screenHash = crypto.createHash('sha1').update(lines.join('\n')).digest('hex');
    if (state.panes[t.handle]?.screenHash === screenHash) continue; // already reviewed this exact screen
    panes.push({ id: `P${panes.length + 1}`, handle: t.handle, title: t.title, lines, screenHash });
  }
  if (panes.length === 0) return log('night', `${quiet.length} pane im lặng, không có màn hình mới cần xem`);

  const decisions = runSupervisor(buildPrompt(panes));
  const report = [];
  for (const pane of panes) {
    const d = decisions.find((x) => x.pane === pane.id) ?? { action: 'skip', reason: 'phiên giám sát không trả lời phiên này' };
    const owner = d.needsOwner ? ' · **CHỜ SẾP**' : '';
    if (d.action === 'send' && d.message?.trim()) {
      if (!dryRun) {
        try {
          orca(['terminal', 'send', '--terminal', pane.handle, '--text', d.message.trim(), '--enter']);
        } catch {
          report.push(`- ${clock(now)} · ${pane.title} · không gửi được (pane đã đóng)`);
          continue;
        }
      }
      report.push(`- ${clock(now)} · ${pane.title} · gửi: "${d.message.trim()}" (${d.reason})${owner}`);
    } else {
      report.push(`- ${clock(now)} · ${pane.title} · để yên: ${d.reason}${owner}`);
    }
    state.panes[pane.handle] = { screenHash: pane.screenHash, reviewedAt: now, action: d.action };
  }
  if (dryRun) return report.forEach((line) => log('dry-run', line));
  writeJson(STATE_PATH, state);
  appendReport(now, report);
  log('night', `xem ${panes.length} pane: ${report.filter((l) => l.includes('· gửi:')).length} được nhắc làm tiếp`);
}

if (require.main === module) {
  main().catch((err) => {
    log('error', `${err.code ?? ''} ${err.message}`.trim());
    process.exitCode = 1;
  });
}

module.exports = { quietClaudePanes, screenText, buildPrompt, parseDecisions, reportPath, IDLE_MS };
