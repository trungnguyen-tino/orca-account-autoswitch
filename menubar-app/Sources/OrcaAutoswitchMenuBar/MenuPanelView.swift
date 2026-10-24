import SwiftUI

/// Popover opened from the menu bar icon: master switch, active account card, rotation list,
/// collapsible business-hours settings.
struct MenuPanelView: View {
    let store: AutoswitchStore
    @State private var showsSettings = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if let message = store.errorMessage {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.red.opacity(0.1)))
            }
            if let config = store.config {
                ActiveAccountCard(store: store)
                AccountRulesTable(store: store)
                DisclosureGroup(isExpanded: $showsSettings) {
                    BusinessHoursEditor(store: store).padding(.top, 8)
                } label: {
                    Label("Giờ hành chính: \(BusinessHoursEditor.summary(config.businessHours))", systemImage: "clock")
                        .font(.callout)
                }
            }
            Divider()
            footer
        }
        .padding(16)
        .frame(width: 900)
        // AppKit focuses the first cap field whenever the popover opens; clear it so a stray
        // keystroke can't silently edit a cap.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            guard let window = note.object as? NSWindow else { return }
            Task { @MainActor in window.makeFirstResponder(nil) }
        }
    }

    private var header: some View {
        let enabled = store.config?.enabled == true
        return HStack(spacing: 10) {
            Image(systemName: enabled ? "arrow.triangle.2.circlepath" : "pause.fill")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(RoundedRectangle(cornerRadius: 8).fill(enabled ? Color.accentColor.gradient : Color.gray.gradient))
            VStack(alignment: .leading, spacing: 1) {
                Text("Tự đổi tài khoản Claude").font(.headline)
                Text(enabled ? "Đang bật · kiểm tra mỗi 60 giây" : "Đang tắt · không đổi acc nào")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("Tự đổi acc", isOn: store.binding(\.enabled, fallback: false))
                .toggleStyle(.switch)
                .labelsHidden()
                .disabled(store.config == nil)
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Button { store.runNow() } label: { Label("Chạy ngay", systemImage: "play.fill") }
                .help("Chạy script ngay thay vì đợi lượt kế tiếp (mỗi 60 giây)")
            Toggle("Mở cùng máy", isOn: Binding(get: { store.opensAtLogin }, set: { store.setOpensAtLogin($0) }))
                .toggleStyle(.checkbox)
            Toggle("Mồi reset 5h", isOn: Binding(get: { store.config?.primeResets == true }, set: { on in store.update { $0.primeResets = on } }))
                .toggleStyle(.checkbox)
                .disabled(store.config == nil)
                .help("Khung 5h ngay khi reset sẽ được gửi 1 câu “hello” (Haiku, vài giây) để khung mới bắt đầu luôn — các khung nối liền nhau, nhiều lượt reset nhất mỗi ngày. Câu hello chạy bằng chính acc đó qua thư mục profile riêng của nó, không đụng tới các phiên đang chạy.")
            Toggle(isOn: Binding(get: { store.config?.nightWatch == true }, set: { on in store.update { $0.nightWatch = on } })) {
                Label("Chế độ ngủ", systemImage: "moon.zzz.fill")
            }
            .toggleStyle(.checkbox)
            .disabled(store.config == nil)
            .help("Mỗi 10 phút, một phiên Opus đọc màn hình các phiên Claude im lặng ≥ 5 phút và nhắn chúng làm tiếp. Chỉ chọn phương án an toàn: không bao giờ duyệt deploy, push main, xoá dữ liệu, gửi tin cho khách, thanh toán — những việc đó chờ Sếp. Tự tắt đầu giờ hành chính; báo cáo ở night-reports/.")
            Spacer()
            Button { NSApplication.shared.terminate(nil) } label: { Label("Thoát", systemImage: "power") }
        }
    }
}
