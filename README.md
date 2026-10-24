# orca-account-autoswitch

Tự đổi tài khoản Claude đang active trong Orca theo % usage, giờ hành chính và thứ tự ưu tiên. Launchd chạy mỗi 60 giây (5 phút là quá thưa: có lúc acc tăng 15–17% mỗi 5 phút, vượt trần rồi chạm 100% giữa hai lượt).

## Khe đăng nhập chung (Orca ≥ 1.4.237, sửa 24/10/2026)
Từ Orca 1.4.237 mỗi acc có thư mục riêng `claude-profiles/<id>/home` và phiên Claude bị gắn cố định vào thư mục lúc mở, nên chọn acc khác trong Orca chỉ áp dụng cho phiên mở sau. Để đổi acc mà phiên đang chạy (kể cả teammate) chạy tiếp, không cần thoát:
- Orca luôn để ở **System default**: mọi pane mở `claude` dùng `~/.claude` và mục Keychain chung `Claude Code-credentials` (khe chung).
- Đổi acc = chép `claudeAiOauth` của acc đích (lấy từ mục Keychain của thư mục profile riêng) vào khe chung, rồi **chạm `~/.claude/.credentials.json`**: Claude Code chỉ đọc lại Keychain khi mtime của file này đổi; không chạm thì phiên giữ token cũ trong bộ nhớ.
- Mỗi lượt: token khe chung ↔ khe riêng của acc đang dùng đồng bộ hai chiều (bản hết hạn muộn hơn thắng), nên token phiên làm mới không bao giờ mất. Token lạ trong khe chung (ai đó `/login` acc khác) chỉ chép về khe riêng khi Anthropic xác nhận đúng chủ.
- Lần chuyển đầu tiên cất login gốc của System default vào mục Keychain `orca-account-autoswitch saved System default login`; `--restore-system-default` trả lại.
- Chọn acc trong Orca vẫn dùng được: lượt sau script đưa acc đó vào khe chung rồi đưa Orca về System default.
- Acc còn phiên chạy trên thư mục profile riêng (mở trước khi có khe chung) không được chọn tới khi phiên đó thoát: cùng một token dùng 2 chỗ thì cả hai cùng làm mới lúc gần hết hạn và một bản chết. Muốn đưa phiên cũ sang khe chung: `/exit` rồi `claude -c` một lần.
- Sau khi đổi, chờ 35 giây rồi gõ một câu "làm tiếp, nhắn lại teammate/sub-agent đã dừng" vào mọi pane Claude **trên khe chung** đang báo hết hạn mức (`resume-stuck-panes.js`, đọc màn hình qua `orca terminal read --screen`; pane được nối với tiến trình qua `~/.claude/sessions/<pid>.json` + biến `ORCA_TERMINAL_HANDLE`). Phiên còn ở khe riêng không bị gõ để giữ chế độ tự chạy lại lúc reset của nó.
- Trạng thái: `shared-slot.json` (acc đang ở khe chung, lúc chuyển, dấu vân tay token, `hosted` — không chứa token).
- Khe chung có pane báo hết hạn mức mà số usage chưa kịp lên trần → vẫn đổi (sau 10 phút kể từ lần chuyển trước, tránh đổi dồn).

### Khe cũ (phiên mở trước khi có khe chung)
Phiên mở trước 24/10 02:04, hoặc mở lúc đang chọn một acc trong Orca, gắn vào thư mục profile riêng của acc đó. Thư mục profile không có `.credentials.json`, nên phiên đọc lại mục Keychain của thư mục đó mỗi request (cache 30 giây). Tool dùng điều này như một khe thứ hai:
- Acc trong khe cũ chạm trần, hoặc pane trên khe cũ báo hết hạn mức → cất token gốc của chủ khe vào mục Keychain `orca-account-autoswitch parked login <id>`, chép acc kế tiếp (theo `priority`) vào khe, gõ tiếp vào các pane kẹt. Menubar: acc đang chạy cho khe cũ có nhãn **KHE CŨ**, chủ khe có nhãn **NHƯỜNG**.
- Phiên cuối của khe cũ thoát → trả token gốc về cho chủ khe, bỏ nhãn.
- Acc đang ở bất kỳ khe nào (chung hay cũ) không được chọn cho khe khác và không được mồi.

## Đổi acc bằng tay, xếp thứ tự
- Menubar: nút ➜ cuối mỗi dòng = "dùng acc này ngay" (ghi `switch-request.json` rồi chạy script ngay; script coi như chọn tay, kể cả acc tắt xoay). Nhãn ĐANG CHUYỂN tới khi xong.
- Kéo tay nắm ≡ đầu dòng để đổi thứ tự ưu tiên.
- "Làm mới số liệu" (cạnh tiêu đề danh sách): ghi `refresh-request.json`, lượt chạy ngay sau đó đọc lại usage mọi acc.

## Đọc usage
- Script chỉ bắt Orca đọc lại usage mọi acc **5 phút một lần** (phút chia hết cho 5) hoặc khi bấm "Làm mới số liệu". Ngày 24/10 đọc mỗi phút cho 13 acc làm endpoint usage của Anthropic trả "rate limited" và cả loạt acc hiện LỖI. Acc đang dùng thì Orca tự đọc.
- Orca giữ số cũ khi bị chặn (`usageMetadata.failureKind: "rate-limited"`): script dùng số đó như số cũ (dấu ~, mức tối thiểu), không coi là LỖI. LỖI chỉ còn cho lỗi thật (cần đăng nhập lại…).
- **Giữ đăng nhập sống:** access token của acc rảnh hết hạn sau ~8 giờ và Orca không tự làm mới ("Claude usage has expired. Start Claude in this account" → LỖI). Lượt nào không mồi thì script chọn 1 acc rảnh có token hết/sắp hết hạn trong 45 phút, chạy `claude -p hello` (Haiku) bằng chính thư mục profile của acc để Claude Code làm mới token trong Keychain của acc đó. Bỏ qua acc đang ở khe chung / khe cũ / chủ khe cũ / cần đăng nhập lại. Lỗi → thử lại sau 30 phút (`login-refresh.json`); `claude auth status` không làm mới token nên không dùng được.
- Chọn acc trong danh sách của Orca cũng được: lượt sau script đưa acc đó vào khe chung và trả Orca về System default. Orca luôn ghi "System default" cho khe chung; số usage Orca hiện ở đó là của acc đang nằm trong khe.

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

Mỗi lần chạy, script ghi `state.json` (danh sách acc Orca `accounts`, acc đang dùng `activeAccountId`, % từng acc theo id acc của Orca — `null` = Orca báo lỗi, `stale` = acc có số cũ hơn `maxStaleMinutes`, quyết định lần cuối) cho app menu bar đọc.

## App trên thanh menu (`menubar-app/`)
SwiftUI, đọc/ghi trực tiếp `config.json`, đọc `state.json` mỗi 5 giây. Icon: ⟳ + % acc đang dùng; ⏸ khi tắt; ⚠ khi lần chạy cuối lỗi. Mỗi acc một dòng: khung 5h (thanh, %, giờ reset + đếm ngược `↻ 04:09 · 1g53p`), Tuần (acc Tino không có), Fable tuần (chỉ hiển thị, không tính vào trần); giờ reset Tuần/Fable nằm trong tooltip.
Trong popover: công tắc tổng; thẻ "Đang dùng" (% khung 5h cỡ lớn, thanh có vạch trần, giờ reset + đếm ngược, tuần/Fable, kết quả lần chạy cuối); danh sách acc theo thứ tự ưu tiên, mỗi acc một dòng (số thứ tự tô xanh = đang dùng, bật/tắt xoay, thanh 5h xanh→cam→đỏ theo khoảng cách tới trần, số cũ có dấu ~, nhãn MỒI / LỖI / MẤT, trần giờ HC / ngoài giờ — gõ số rồi Enter hoặc bấm ±5, trần đang áp dụng được tô viền, ↑↓ đổi thứ tự); danh sách lệch với Orca (acc mới đăng nhập, hoặc acc đã xoá — nhãn MẤT) hiện khung "Cập nhật danh sách" ngay dưới (lấy từ `state.json`, tức sau ≤ 60 giây hoặc bấm "Chạy ngay") — bấm là bỏ acc đã xoá, thêm acc mới xuống cuối, bật xoay, trần 95/95; lần chạy lỗi (Orca tắt) không bao giờ bị coi là "mọi acc đã xoá"; acc trùng email hiện kèm tên tổ chức; mục "Giờ hành chính" thu gọn (ngày, giờ, ngưỡng SỐ CŨ); "Chạy ngay" (launchctl kickstart), "Mở cùng máy".

```bash
cd menubar-app
swift test                  # gồm test: app ghi config → pick-next-account.js đọc đúng
./build-menubar-app.sh      # build release → ~/Applications/Orca Autoswitch.app và mở lên
```

## Lệnh
```bash
# chạy tay, không đổi gì
ELECTRON_RUN_AS_NODE=1 /Applications/Orca.app/Contents/MacOS/Orca orca-account-autoswitch.js --dry-run
# trả login gốc cho System default (~/.claude), thôi giữ acc nào trong khe chung
ELECTRON_RUN_AS_NODE=1 /Applications/Orca.app/Contents/MacOS/Orca orca-account-autoswitch.js --restore-system-default
# test luật chọn acc
node --test
# log
tail -f ~/Library/Logs/orca-account-autoswitch.log
# thử chế độ ngủ (xem quyết định, không gửi)
ELECTRON_RUN_AS_NODE=1 /Applications/Orca.app/Contents/MacOS/Orca night-watch.js --dry-run
# cài / gỡ launch agent (chế độ ngủ: com.trung.orca-night-watch.plist, cùng cách)
cp com.trung.orca-account-autoswitch.plist ~/Library/LaunchAgents/ && launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.trung.orca-account-autoswitch.plist
launchctl bootout gui/$(id -u)/com.trung.orca-account-autoswitch && rm ~/Library/LaunchAgents/com.trung.orca-account-autoswitch.plist
```

## Lưu ý
- Dùng RPC nội bộ của Orca (`accounts.list`, `accounts.selectClaude`) và `orca terminal list/read/send`, không phải API công khai — kiểm lại sau mỗi lần cập nhật Orca (đã kiểm trên 1.4.237). Lỗi/phản hồi lạ → không đổi acc, ghi `[error]`.
- Orca tắt → lần chạy đó ghi `[error]`, không tự bật Orca.
- Đổi acc = đổi token trong khe chung `~/.claude`, áp dụng cho mọi phiên Claude mở trên System default (kể cả `claude` ngoài Orca).
- Bản code trước khi đổi sang khe chung: `backup-20261024-before-shared-slot/`.
