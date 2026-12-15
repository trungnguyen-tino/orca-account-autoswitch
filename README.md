# orca-account-autoswitch

Tự đổi tài khoản Claude đang active trong Orca theo % usage, giờ hành chính và thứ tự ưu tiên. Launchd chạy mỗi 60 giây (5 phút là quá thưa: có lúc acc tăng 15–17% mỗi 5 phút, vượt trần rồi chạm 100% giữa hai lượt).

## Cài đặt
Cần: macOS 14+, Orca ≥ 1.4.237 ở `/Applications/Orca.app` (đã thêm các acc Claude), Claude Code ở `~/.local/bin/claude` (cho mồi reset và giữ đăng nhập). Không cần Node hay Xcode: script chạy bằng Node có sẵn trong Orca.

1. Tải `Orca-Autoswitch-<phiên bản>.dmg` ở [Releases](https://github.com/trungnguyen-tino/orca-account-autoswitch/releases), kéo **Orca Autoswitch** vào Applications rồi mở (app đã ký Developer ID + notarize).
2. Lần mở đầu app tự cài (`AppInstaller.swift`, chạy lại mỗi lần mở, chỉ đụng phần đã đổi): chép script vào `~/Library/Application Support/Orca Autoswitch/`, tạo `config.json` với tự đổi acc **TẮT** và danh sách trống, ghi + nạp 2 launch agent (`com.trung.orca-account-autoswitch` mỗi 60 giây, `com.trung.orca-night-watch` mỗi 10 phút). Thiếu Orca/Claude Code thì app báo dòng cam ở đầu popover.
3. Đợi ~1 phút cho lượt chạy đầu, bấm "Cập nhật danh sách" (Claude và tab Antigravity) để lấy acc từ Orca, chỉnh trần/thứ tự, rồi bật công tắc tổng. Lượt chạy đầu chuyển acc đang chọn trong Orca vào khe chung `~/.claude` (Orca về System default), login cũ của `~/.claude` được cất vào Keychain.
4. Gỡ: nút "Gỡ cài đặt…" trong app (cần Orca đang mở) — dừng agent, trả login gốc cho System default, xoá agent + thư mục dữ liệu; rồi kéo app vào Thùng rác.

Mọi file cấu hình/trạng thái nhắc tới bên dưới (`config.json`, `state.json`, `shared-slot.json`…) nằm trong `~/Library/Application Support/Orca Autoswitch/`. Mục "Máy test Linux" chỉ hiện khi `~/.ssh/config` có `Host linuxtest`.

## Khe đăng nhập chung (Orca ≥ 1.4.237, sửa 24/10/2026)
Từ Orca 1.4.237 mỗi acc có thư mục riêng `claude-profiles/<id>/home` và phiên Claude bị gắn cố định vào thư mục lúc mở, nên chọn acc khác trong Orca chỉ áp dụng cho phiên mở sau. Để đổi acc mà phiên đang chạy (kể cả teammate) chạy tiếp, không cần thoát:
- Orca luôn để ở **System default**: mọi pane mở `claude` dùng `~/.claude` và mục Keychain chung `Claude Code-credentials` (khe chung).
- Đổi acc = chép `claudeAiOauth` của acc đích (lấy từ mục Keychain của thư mục profile riêng) vào khe chung, rồi **chạm `~/.claude/.credentials.json`**: Claude Code chỉ đọc lại Keychain khi mtime của file này đổi; không chạm thì phiên giữ token cũ trong bộ nhớ.
- Mỗi lượt: token khe chung ↔ khe riêng của acc đang dùng đồng bộ hai chiều (bản hết hạn muộn hơn thắng), nên token phiên làm mới không bao giờ mất. Token lạ trong khe chung (ai đó `/login` acc khác) chỉ chép về khe riêng khi Anthropic xác nhận đúng chủ.
- Lần chuyển đầu tiên cất login gốc của System default vào mục Keychain `orca-account-autoswitch saved System default login`; `--restore-system-default` trả lại.
- Chọn acc trong Orca vẫn dùng được: lượt sau script đưa acc đó vào khe chung rồi đưa Orca về System default.
- Acc còn phiên chạy trên thư mục profile riêng (mở trước khi có khe chung) không được chọn tới khi phiên đó thoát: cùng một token dùng 2 chỗ thì cả hai cùng làm mới lúc gần hết hạn và một bản chết. Muốn đưa phiên cũ sang khe chung: `/exit` rồi `claude -c` một lần.
- Sau khi đổi, chờ 35 giây rồi gõ một câu "làm tiếp, nhắn lại teammate/sub-agent đã dừng" vào mọi pane Claude **trên khe chung** đang báo hết hạn mức (dòng chân "⚠ Usage limit reached / Continuing automatically at" ở bất kỳ đâu trên màn hình — khung agent của lead đẩy nó xa đáy; hoặc dòng lỗi hạn mức sau câu lệnh gần nhất, ngay trên ô nhập) (`resume-stuck-panes.js`, đọc màn hình qua `orca terminal read --screen`; pane được nối với tiến trình qua `~/.claude/sessions/<pid>.json` + biến `ORCA_TERMINAL_HANDLE`). Phiên còn ở khe riêng không bị gõ để giữ chế độ tự chạy lại lúc reset của nó.
- Trạng thái: `shared-slot.json` (acc đang ở khe chung, lúc chuyển, dấu vân tay token, `hosted` — không chứa token).
- Khe chung có pane báo hết hạn mức mà số usage chưa kịp lên trần → vẫn đổi (sau 10 phút kể từ lần chuyển trước, tránh đổi dồn).

### Khe cũ (phiên mở trước khi có khe chung)
Phiên mở trước 24/10 02:04, hoặc mở lúc đang chọn một acc trong Orca, gắn vào thư mục profile riêng của acc đó. Thư mục profile không có `.credentials.json`, nên phiên đọc lại mục Keychain của thư mục đó mỗi request (cache 30 giây). Tool dùng điều này như một khe thứ hai:
- Acc trong khe cũ chạm trần, hoặc pane trên khe cũ báo hết hạn mức → cất token gốc của chủ khe vào mục Keychain `orca-account-autoswitch parked login <id>`, chép acc kế tiếp (theo `priority`) vào khe, gõ tiếp vào các pane kẹt. Menubar: acc đang chạy cho khe cũ có nhãn **KHE CŨ**, chủ khe có nhãn **NHƯỜNG**.
- Phiên cuối của khe cũ thoát → trả token gốc về cho chủ khe, bỏ nhãn.
- Acc đang ở bất kỳ khe nào (chung hay cũ) không được chọn cho khe khác và không được mồi.

### Phiên nền (`/bg`, ← trong agent view) — đổi acc không tới được
Phiên nền do daemon của Claude Code chạy (`claude daemon run`), không đọc khe chung. Daemon giữ một bản token trong bộ nhớ và chỉ đọc lại Keychain khi bản đó tới hạn làm mới (~8 giờ, xem `~/.claude/daemon.log` "auth: proactive refresh"). 22/11: một phiên nền dính hạn mức của acc A qua 6 lần đổi acc; script đổi qua lại acc B ↔ acc C mỗi ~11 phút mà không có tác dụng.
- Bước dò pane kẹt bỏ qua tiến trình có `CLAUDE_CODE_SESSION_KIND=bg`. Phiên nền mang `ORCA_TERMINAL_HANDLE` của pane đã khởi động daemon, không phải pane của chính nó.
- `stuck-background-sessions.js` tìm phiên nền còn chạy mà transcript kết thúc bằng lỗi hạn mức → ghi vào `state.json` `backgroundStuck` và log `[bg-stuck]` một lần (kèm acc bị dính, suy từ giờ reset trong thông báo). Menubar hiện khung cam kèm lệnh mở lại.
- Cách gỡ: dừng phiên đó trong `claude agents` (hoặc `claude daemon stop --any`, lệnh này dừng MỌI phiên nền), rồi chạy `cd '<thư mục>' && claude -r <session-id>` trong pane thường.

### "This session belongs to another account" — Claude Code chặn phiên sau khi đổi acc (tắt 05/12/2026)
Claude Code ghi acc mở phiên vào transcript (dòng `session-owner`). Khi token trong khe chung là acc khác (token mang `accountUuid`), phiên không gửi gì và báo "This session belongs to another account, so nothing was sent. Send a message to choose which account to use." Tính năng do Anthropic bật dần bằng cờ `tengu_serene_hammock`. 05/12: một phiên mở 09:25 bị chặn ở cả 4 lần đổi acc trong ngày; lần nào cũng chọn "Copy to … and continue", mà bản sao lại thuộc acc đang dùng nên lần đổi sau bị chặn tiếp (để lại 4 transcript trùng).
- Đã tắt: `"CLAUDE_CODE_DISABLE_ACCOUNT_DIALOG": "1"` trong khối `env` của `~/.claude/settings.json`. Biến này có từ Claude Code 2.1.337; settings của project không đặt được. Chỉ phiên mở sau mới nhận; phiên đang chạy mà đã bị chặn thì `/exit` rồi `claude -c`.
- Đánh đổi: hội thoại đi theo acc trong khe chung sang tổ chức khác mà không hỏi (đúng như cách tool chạy trước khi có cờ này).
- Nếu bỏ biến này: trong hộp thoại chọn "Continue, and don't ask again for …" (nhớ theo từng cặp acc), không chọn Copy.

## Đổi acc bằng tay, xếp thứ tự
- Menubar: nút ➜ cuối mỗi dòng = "dùng acc này ngay" (ghi `switch-request.json` rồi chạy script ngay; script coi như chọn tay, kể cả acc tắt xoay). Nhãn ĐANG CHUYỂN tới khi xong.
- Kéo tay nắm ≡ đầu dòng để đổi thứ tự ưu tiên.
- "Làm mới số liệu" (cạnh tiêu đề danh sách): ghi `refresh-request.json`, lượt chạy ngay sau đó đọc lại usage mọi acc.

## Đọc usage
- Script chỉ bắt Orca đọc lại usage mọi acc **5 phút một lần** (phút chia hết cho 5) hoặc khi bấm "Làm mới số liệu". Ngày 24/10 đọc mỗi phút cho 13 acc làm endpoint usage của Anthropic trả "rate limited" và cả loạt acc hiện LỖI. Acc đang dùng thì Orca tự đọc.
- Orca giữ số cũ khi bị chặn (`usageMetadata.failureKind: "rate-limited"`): script dùng số đó như số cũ (dấu ~, mức tối thiểu), không coi là LỖI. LỖI chỉ còn cho lỗi thật (cần đăng nhập lại…). Orca vừa khởi động lại thì không còn số cũ nào: acc bị chặn đọc khi đó là LỖI (không bao giờ được chọn), không phải 0% (15/11 11:27).
- **Mức sàn:** trong một khung 5h usage chỉ tăng, nên mức cao nhất từng thấy của mỗi acc (kèm giờ reset khung, lưu ở `shared-slot.json` `floors`) là mức tối thiểu tới khi khung đó reset. Chặn cảnh acc vừa rời khe ở 98% bị chọn lại theo số cũ 69% (24/10 16:35–16:44 đổi qua lại admin ↔ marketing tới khi cạn).
- **Gói không có khung 5h (Claude Ultra):** Orca trả `session: null`. Menubar hiện "–" ở cột 5h, acc chỉ tính theo tuần. Số đọc trên khe chung có khung 5h đang chạy mà acc Ultra (đọc trong lúc khung đó chạy) không có thì là của acc trước, bỏ qua; mức sàn 5h không bao giờ gắn vào acc Ultra (14/11 00:23: 100% của billing bị gán cho Phanthai ngay sau khi đổi, acc Ultra bị coi là cạn tới 05:00).
- **Số của khe chung:** chỉ nhận khi giờ reset khung 5h khớp số đọc từ khe riêng của chính acc đó (session còn chạy token cũ từng làm 18% thành 95%).
- **Giữ đăng nhập sống:** access token của acc rảnh hết hạn sau ~8 giờ và Orca không tự làm mới ("Claude usage has expired. Start Claude in this account"; từ Orca 1.4.279 là "Claude usage updates the next time Claude runs", `failureKind: "stale-token"` = endpoint usage trả 401 → LỖI). Lượt nào không mồi thì script chọn 1 acc rảnh có token hết/sắp hết hạn trong 45 phút, chạy `claude -p hello` (Haiku) bằng chính thư mục profile của acc để Claude Code làm mới token trong Keychain của acc đó. Bỏ qua acc đang ở khe chung / khe cũ / chủ khe cũ / cần đăng nhập lại. Lỗi → thử lại sau 30 phút (`login-refresh.json`); `claude auth status` không làm mới token nên không dùng được.
- Chọn acc trong danh sách của Orca cũng được: lượt sau script đưa acc đó vào khe chung và trả Orca về System default. Orca luôn ghi "System default" cho khe chung; số usage Orca hiện ở đó là của acc đang nằm trong khe.

## Lịch sử 7 ngày (`usage-history.js` → `history-summary.json`)
Mỗi lượt chạy dựng lại từ chính log này (có từ 11/10): theo ngày và theo acc — % khung 5h đã dùng (100% = 1 khung), thời gian là acc đang dùng ở khe chung, số lần được chuyển sang; theo ngày — số lần đổi acc. Menubar: mục "Lịch sử 7 ngày" (cột tổng: số khung và %/giờ khi đang dùng).
- Cách tính: cộng phần % tăng của acc đang dùng mỗi phút; khe cũ tính tại các lần đổi; acc bị cứu vì pane kẹt tính là đã cạn (100%). Tụt > 30 điểm = khung mới. Số cũ dao động (tụt nhẹ trong 5 giờ) và số của acc vừa rời đi còn vương 20 phút sau khi đổi không tính, nếu không sẽ cộng trùng (từng ra 650%/ngày).
- Là ước lượng từ log, không phải số Anthropic: đủ để so acc nào cạn nhanh, ngày nào đổi nhiều.

## Chế độ ngủ (`night-watch.js`, launch agent `com.trung.orca-night-watch`, 10 phút/lần)
Bật/tắt bằng ô "Chế độ ngủ" trên menubar (`config.nightWatch`). Mỗi lượt: lấy các pane Claude im lặng ≥ 5 phút (bỏ pane đang kẹt hạn mức — phần đổi acc lo), đọc màn hình (`orca terminal read --screen`), một phiên `claude -p --model opus` (không tool/MCP/settings, chạy trên khe chung) quyết định cho từng pane: gửi một câu làm tiếp, hoặc để yên.
- Luật (Sếp chốt 24/10): được chọn phương án khuyến nghị cho việc local, đảo ngược được (code, test, build, commit nhánh riêng). KHÔNG duyệt: deploy production, push/merge main hay nhánh chung, xoá dữ liệu, migration server thật, gửi tin cho khách, thanh toán, DNS, khoá bí mật, cài thêm dịch vụ → bảo phiên làm phần khác rồi chờ Sếp, đánh dấu CHỜ SẾP.
- Mỗi màn hình chỉ được xét một lần (băm nội dung, `night-watch-state.json`): phiên không phản ứng thì không bị nhắc lặp.
- Báo cáo từng quyết định: `night-reports/<ngày bắt đầu đêm>.md`. Tự tắt khi vào giờ hành chính, ghi dòng tổng kết (số lần nhắc, số việc chờ Sếp).
- Log: `~/Library/Logs/orca-night-watch.log`.

## Luật (sticky)
- Giữ acc đang dùng cho tới khi chạm trần của khung giờ hiện tại (`capBusinessHours` / `capOffHours`).
- Chạm trần → đổi sang acc **đầu tiên** trong `priority` còn dưới trần của chính nó.
- Usage = max(khung 5h, khung tuần). Khung đã qua giờ reset tính 0%.
- Acc không active thì Orca ngừng đọc lại usage sau một thời gian, nên số của nó có thể cũ hàng giờ. Số cũ vẫn được dùng: trong một khung usage chỉ tăng nên số cũ là mức tối thiểu, khung đã qua giờ reset tính 0%. Đoán sai thì lượt sau (acc đã active, số thật) tự đổi tiếp.
- Acc Orca báo lỗi usage → không chọn.
- Acc không có trong `priority` → không bao giờ bị đụng tới (kể cả khi đang active).
- Không có acc nào khả dụng → đứng yên, ghi log.
- Không tự quay lại acc ưu tiên cao hơn khi acc đang dùng còn dưới trần, nên đổi tay trong Orca vẫn được tôn trọng.

## Mồi reset 5h (`primeResets`)
Khung 5h chỉ bắt đầu từ request đầu tiên sau khi khung trước hết. Acc reset lúc 3h mà 9h mới có người dùng thì mọi lượt reset trong ngày lùi 6 tiếng. Bật `primeResets` thì ngay khi khung hết, script gửi 1 câu `hello` để khung mới bắt đầu luôn — các khung nối liền (24h / 5h ≈ 4,8 lượt/ngày), acc cạn giữa chừng có lại sớm hơn.
- Chỉ chạy ở lượt không đổi acc và khi `enabled` bật; mỗi phút tối đa 1 acc, theo thứ tự `priority`.
- Bỏ qua: acc tắt xoay, acc Orca báo lỗi, acc có khung tuần đã chạm trần lớn nhất của nó (khung 5h mới cũng không dùng được), acc vừa mồi lỗi chưa quá 15 phút.
- Lệnh: `claude -p hello --model haiku` không tool/MCP/settings/hook, không lưu phiên (~3k token, ~4 giây). Giờ reset mới lấy từ `rate_limit_event` của chính lệnh đó, ghi vào `primes.json`.
- Câu hello chạy với `CLAUDE_CONFIG_DIR` = thư mục profile riêng của acc đó, tức dùng đúng bản token duy nhất của acc, không đổi lựa chọn Orca, không đụng phiên đang chạy. Acc đang ở khe chung không bao giờ được mồi.
- App: ô "Mồi reset 5h" ở chân popover; acc đã mồi trong khung hiện tại có nhãn MỒI HH:MM. Log: `[prime]` / `[prime-error]`.

## Cấu hình
`config.json`: `enabled` (công tắc tổng); `businessHours.days` (0=CN … 6=T7), `start`/`end` giờ máy; `priority` theo thứ tự ưu tiên, mỗi acc có `email`, `organizationUuid` (một email có thể thuộc nhiều tổ chức, mỗi tổ chức là một acc riêng trong Orca; thiếu trường này thì khớp theo email), `enabled` (tham gia xoay hay không) và 2 trần. Sửa xong không cần nạp lại, lần chạy kế tiếp tự đọc.

Acc `enabled: false` = không tham gia xoay: không bao giờ bị đổi sang, cũng không bị đổi đi khi đang active.

`until: "YYYY-MM-DD"` (tuỳ chọn) = ngày cuối được dùng acc, cho gói cá nhân đã hết hạn và không gia hạn: dùng hết ngày đó, từ 0:00 hôm sau script coi như tắt xoay (không chọn, không mồi, không giữ đăng nhập) và nếu acc đang ở khe chung / khe cũ thì đổi sang acc khác ngay. Menubar hiện nhãn TỚI dd/MM → HẾT HẠN. Giữ đăng nhập sống chỉ áp dụng cho acc đang trong vòng xoay.

**Quản lý acc (gói, giá, gia hạn — 14/12/2026):** mỗi acc (Claude `priority` lẫn `agy.priority`) có thể thêm `plan` (gói chọn tay), `price` (giá mỗi kỳ, VND), `renewsOn` (một ngày gia hạn `YYYY-MM-DD`) và `cycle` (`month` mặc định / `year`). Ngày gia hạn kế tiếp = `renewsOn` cộng dần từng kỳ tới khi ≥ hôm nay (ngày 31 giữ ngày cuối tháng), nên không phải sửa lại mỗi tháng. Acc có `until` coi như không gia hạn. Script không đọc các trường này, chỉ app dùng.
- **Gói Claude tự đọc:** mỗi lượt script đọc `subscriptionType` + `rateLimitTier` trong Keychain khe riêng của từng acc (chủ khe cũ đang nhường thì đọc bản đã cất) và ghi `accounts[].plan` vào `state.json`, đặt tên như Orca: `team`, `pro`, `max_5x`, `max_20x`, `enterprise`. `plan` trong config ghi đè khi cần.
- **Gói Antigravity chọn tay** (Free / Pro / Ultra): Orca không trả gói Google AI (`accounts.antigravityList`, `rateLimits.antigravityAccounts` đều không có), `agy usage` cũng không, API `loadCodeAssist` của Google trả `UNSUPPORTED_CLIENT` cho client ngoài agy (kiểm 14/12).

Mỗi lần chạy, script ghi `state.json` (danh sách acc Orca `accounts`, acc đang dùng `activeAccountId`, % từng acc theo id acc của Orca — `null` = Orca báo lỗi, `stale` = acc có số cũ hơn `maxStaleMinutes`, quyết định lần cuối) cho app menu bar đọc.

## Antigravity (`agy`) — tự đổi acc và xem quota (`agy-autoswitch.js`)
Chạy chung trong mỗi lượt 60 giây của `orca-account-autoswitch.js` (bọc lỗi riêng `[agy-error]`, không bao giờ làm dừng vòng xoay Claude).
- **Cấu hình (`config.json` → `agy`):** `enabled` (bật/tắt tự xoay riêng cho `agy`), `priority` (thứ tự ưu tiên các acc đã lưu trong Orca Settings > AI Provider Accounts, mỗi acc có `email`, `enabled`, `capBusinessHours`, `capOffHours`, tuỳ chọn `until`). Dùng chung `businessHours` và `maxStaleMinutes`.
- **Quota 4 bucket:** đọc từ `rateLimits.antigravityAccounts` + `rateLimits.antigravity` của Orca (bấm "Làm mới số liệu" sẽ gọi thêm `refreshProvider: "antigravity"`):
  - **Nhóm Gemini** (`gemini-5h`, `gemini-weekly`): dùng để **tính chạm trần** (`max(Gemini 5h, Gemini Tuần)`) và giữ mức sàn 5h (`agy-slot.json`).
  - **Nhóm Claude & GPT** (`3p-5h`, `3p-weekly`): hiện thanh xanh dương trên menubar để xem quota, không tính vào trần xoay.
- **Cơ chế đổi acc:** `agy` không có `System default`; đổi acc gọi RPC `accounts.antigravitySelect` kèm `movesRunningSessions: true` để cập nhật cả lựa chọn trong Orca lẫn `~/.gemini/antigravity-cli/antigravity-oauth-token` mà không bật hộp thoại hỏi trong Orca. Chat native trong Orca tự sang acc mới ở tin nhắn kế tiếp; các pane TUI `agy` đang mở giữ nguyên phiên đang chạy, không bị ngắt ngang. Đổi tay bằng nút ➜ ghi `agy-switch-request.json` rồi kickstart ngay.
- **Menubar:** thanh chuyển tab `Claude` / `Antigravity (agy)` kèm % đang dùng trên đầu popover; thanh menu macOS hiện thêm `A:<%>` khi bật tự xoay `agy`.

## App trên thanh menu (`menubar-app/`)
SwiftUI, đọc/ghi trực tiếp `config.json`, đọc `state.json` mỗi 5 giây. Popover rộng 1100pt, cửa sổ luôn cao đúng bằng nội dung (`MenuBarWindowHeightPin.swift`: MenuBarExtra tự nới khi mở mục nhưng không thu lại khi gập, để lại khoảng trong suốt trên/dưới), không quá đáy màn hình. Icon: ⟳ + % acc đang dùng; ⏸ khi tắt; ⚠ khi lần chạy cuối lỗi. Mỗi acc một dòng: khung 5h (thanh, %, giờ reset + đếm ngược `↻ 04:09 · 1g53p`), Tuần (acc gói tổ chức không có; thanh, %, giờ reset luôn kèm thứ + đếm ngược `↻ T4 20:00 · 3n22g`, tô cam khi tuần đã chạm trần — acc nghỉ tới lúc đó; ngày đầy đủ trong tooltip). Giờ reset làm tròn tới phút (19:59:59 → 20:00). Cột Fable (hạn mức tuần Fable): thanh xanh dương + %, không có vạch trần vì Fable không tính vào trần; giờ reset trong tooltip (trùng giờ reset tuần).
Trong popover: công tắc tổng; thẻ "Đang dùng" gọn 2 dòng (acc, % khung 5h, thanh có vạch trần, giờ reset + đếm ngược, nhãn giờ HC/ngoài giờ; dòng dưới: Tuần (%, thanh có vạch trần, `↻ T4 20:00 · còn 3 ngày 22g`) và kết quả lần chạy cuối, lý do đầy đủ trong tooltip); danh sách acc theo thứ tự ưu tiên, mỗi acc một dòng (số thứ tự tô xanh = đang dùng, bật/tắt xoay, thanh 5h xanh→cam→đỏ theo khoảng cách tới trần, số cũ có dấu ~, nhãn MỒI / LỖI / MẤT, trần giờ HC / ngoài giờ — gõ số rồi Enter hoặc bấm ±5, trần đang áp dụng được tô viền, ↑↓ đổi thứ tự); danh sách lệch với Orca (acc mới đăng nhập, hoặc acc đã xoá — nhãn MẤT) hiện khung "Cập nhật danh sách" ngay dưới (lấy từ `state.json`, tức sau ≤ 60 giây hoặc bấm "Chạy ngay") — bấm là bỏ acc đã xoá, thêm acc mới xuống cuối, bật xoay, trần 95/95; lần chạy lỗi (Orca tắt) không bao giờ bị coi là "mọi acc đã xoá"; acc trùng email hiện kèm tên tổ chức; mục "Giờ hành chính" thu gọn (ngày, giờ, ngưỡng SỐ CŨ); "Chạy ngay" (launchctl kickstart), "Mở cùng máy".

### Gói và gia hạn
- Nhãn gói sau tên acc ở danh sách và thẻ "Đang dùng": TEAM (xanh ngọc), PRO (xanh dương), MAX 5x / MAX 20x / ULTRA (tím), ENTERPRISE, FREE (xám).
- Nhãn GIA HẠN dd/MM (cam) khi còn ≤ 3 ngày tới kỳ gia hạn, GIA HẠN HÔM NAY (đỏ) đúng ngày; cùng lúc đó icon thanh menu thêm 💳.
- Mục "Quản lý acc (gói, giá, gia hạn)" (thu gọn, cạnh "Giờ hành chính"): hai nhóm Claude / Antigravity, mỗi acc một dòng — chọn gói (Claude: "Tự động (TEAM)" = đọc từ login), giá mỗi kỳ (VND), chu kỳ Tháng/Năm, ngày gia hạn (→ ngày kế tiếp · còn N ngày); tổng chi mỗi nhóm theo tháng (gói năm chia 12, bỏ gói đã hết hạn). Dòng tiêu đề khi thu gọn: số acc sắp gia hạn + tổng đ/tháng.

### Máy test Linux (`linuxtest`, chạy test qua `~/bin/rtest`)
Mục "Máy test Linux" cuối popover: dòng thu gọn = slot đang chạy / tổng slot, số job đang chờ, CPU, RAM; mở ra = thanh CPU (kèm tải 1/5/15 phút) và RAM (kèm swap), giờ máy đã bật, từng slot đang chạy (dự án · worktree, lệnh, đã chạy bao lâu; tooltip = thư mục + lệnh đầy đủ), slot trống, "Kiểm lại".
- Chỉ hiện khi `linuxtest` là Host trong cấu hình SSH (`ssh -G linuxtest` ra HostName riêng, kiểm một lần lúc mở app, không kết nối); máy không có thì ẩn hẳn, không chạy ssh.
- App tự chạy `ssh linuxtest ~/bin/rtest-machine-status` mỗi 15 giây (`TestMachineMonitor`, tách khỏi phần đổi acc để không bao giờ phải chờ máy khác). Máy tắt/mất mạng → dòng đỏ "Không kết nối được linuxtest" sau ≤ 3 giây.
- `~/bin/rtest-machine-status` (python3, bản gốc trên Mac cạnh `~/bin/rtest-run`, chép sang Linux bằng scp rồi `mv`): CPU đo 1 giây từ `/proc/stat`, RAM từ `/proc/meminfo`, slot từ `rtest-run --status`, job đang chờ = tiến trình `rtest-run` gốc trừ số slot bận.
- Màu tiêu đề theo `TestMachineAlert.level(for:)` trong `TestMachineModels.swift`.

```bash
cd menubar-app
swift test                  # gồm test: app ghi config → pick-next-account.js đọc đúng (chưa có config.json thì dùng config.example.json)
./build-menubar-app.sh      # build release → ~/Applications/Orca Autoswitch.app (kèm script + icon) và mở lên: app tự chép script đã sửa sang thư mục dữ liệu
swift make-app-icon.swift   # vẽ lại AppIcon.icns (⟳ trắng trên nền xanh), chỉ cần khi đổi icon
# phát hành: commit + push trước; build universal, ký Developer ID, notarize, staple, đăng GitHub release v<phiên bản>
NOTARY_PROFILE=<profile notarytool trong keychain> ./make-release.sh 1.0.0
```
`assemble-app.sh` (dùng chung cho 2 lệnh trên) dựng bundle: binary, `Info.plist`, icon và mọi `*.js` (trừ test) + `config.example.json` vào `Contents/Resources/scripts`.

## Lệnh
```bash
cd ~/Library/Application\ Support/Orca\ Autoswitch   # script + config + trạng thái của bản cài
# chạy tay, không đổi gì
ELECTRON_RUN_AS_NODE=1 /Applications/Orca.app/Contents/MacOS/Orca orca-account-autoswitch.js --dry-run
# trả login gốc cho System default (~/.claude), thôi giữ acc nào trong khe chung
ELECTRON_RUN_AS_NODE=1 /Applications/Orca.app/Contents/MacOS/Orca orca-account-autoswitch.js --restore-system-default
# log
tail -f ~/Library/Logs/orca-account-autoswitch.log
# thử chế độ ngủ (xem quyết định, không gửi)
ELECTRON_RUN_AS_NODE=1 /Applications/Orca.app/Contents/MacOS/Orca night-watch.js --dry-run
# test luật chọn acc (trong repo)
node --test
# launch agent do app ghi và nạp (AppInstaller.swift); xem trạng thái
launchctl print gui/$(id -u)/com.trung.orca-account-autoswitch | grep -E 'state|last exit'
```

## Lưu ý
- Dùng RPC nội bộ của Orca (`accounts.list`, `accounts.selectClaude`) và `orca terminal list/read/send`, không phải API công khai — kiểm lại sau mỗi lần cập nhật Orca (đã kiểm trên 1.4.279). Lỗi/phản hồi lạ → không đổi acc, ghi `[error]`.
- Script `require` thẳng `RuntimeClient` trong `Orca.app`. Orca 1.4.279 dời file này từ `out/cli/runtime-client.js` sang `out/cli/runtime/client.js` (27/11): script chết ngay khi nạp, mỗi lượt thoát mã 1, lỗi chỉ ghi ở `~/Library/Logs/orca-account-autoswitch.err`, còn `.log` và menubar đứng ở lượt cuối. Sau mỗi lần cập nhật Orca, chạy `--dry-run` (mục Lệnh) để kiểm.
- Orca tắt → lần chạy đó ghi `[error]`, không tự bật Orca.
- `orca` CLI không trả lời kịp (Orca bận/vừa khởi động lại) khi dò pane kẹt → ghi `[pane-error]`, lượt đó bỏ qua bước dò pane nhưng vẫn đọc usage, quyết định và cập nhật menubar (21/11: Orca treo 10:3x–11:52, một lần `terminal list` quá 20 giây làm cả lượt lỗi, menubar mất hết số).
- Hạn đăng nhập: mỗi acc có `refreshTokenExpiresAt` cố định (~30 ngày từ lúc đăng nhập); `claude -p hello` chỉ làm mới access token, không gia hạn mốc này. Claude Code báo "Your login expires in N days" → đăng nhập lại đúng acc đó trong Orca.
- Đổi acc = đổi token trong khe chung `~/.claude`, áp dụng cho mọi phiên Claude mở trên System default (kể cả `claude` ngoài Orca).
- Bản code trước khi đổi sang khe chung: `backup-20261024-before-shared-slot/`.
