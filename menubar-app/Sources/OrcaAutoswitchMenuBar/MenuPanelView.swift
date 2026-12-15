import SwiftUI

enum ProviderTab: String, CaseIterable {
    case claude
    case agy
}

/// Popover opened from the menu bar icon: provider switcher (Claude / Antigravity agy),
/// master switch, active account card, rotation list, and collapsible business-hours settings.
struct MenuPanelView: View {
    let store: AutoswitchStore
    let testMachine: TestMachineMonitor?
    let setupProblems: [String]
    @State private var selectedTab: ProviderTab = .claude
    @State private var showsSettings = false
    @State private var showsHistory = false
    @State private var showsAccounts = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            ForEach(setupProblems, id: \.self) { problem in
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.1)))
            }
            if let message = store.errorMessage {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.red.opacity(0.1)))
            }
            if selectedTab == .claude {
                if let state = store.state {
                    BackgroundSessionsNotice(state: state)
                }
                if store.config != nil {
                    ActiveAccountCard(store: store)
                    AccountRulesTable(store: store)
                    DisclosureGroup(isExpanded: $showsHistory) {
                        // Scrolls inside the popover: thirteen accounts would push it past the screen.
                        ScrollView(.vertical) {
                            UsageHistoryView(store: store).padding(.top, 8).padding(.trailing, 12)
                        }
                        .frame(maxHeight: 340)
                    } label: {
                        Label("Lịch sử 7 ngày", systemImage: "chart.bar.xaxis")
                            .font(.callout)
                    }
                }
            } else if store.config != nil {
                AgyActiveAccountCard(store: store)
                AgyAccountRulesTable(store: store)
            }
            if let config = store.config {
                DisclosureGroup(isExpanded: $showsAccounts) {
                    // Scrolls inside the popover, like the history: many accounts would push it past the screen.
                    ScrollView(.vertical) {
                        AccountManagementSection(store: store).padding(.top, 8).padding(.trailing, 12)
                    }
                    .frame(maxHeight: 420)
                } label: {
                    let summary = AccountManagementSection.summary(config)
                    Label("Quản lý acc (gói, giá, gia hạn)\(summary.isEmpty ? "" : ": \(summary)")", systemImage: "creditcard")
                        .font(.callout)
                }
                DisclosureGroup(isExpanded: $showsSettings) {
                    BusinessHoursEditor(store: store).padding(.top, 8)
                } label: {
                    Label("Giờ hành chính: \(BusinessHoursEditor.summary(config.businessHours))", systemImage: "clock")
                        .font(.callout)
                }
            }
            if let testMachine {
                TestMachineSection(monitor: testMachine)
            }
            Divider()
            footer
        }
        .padding(16)
        .frame(width: 1100)
        // The content's own height, not the window's: that is what the window gets pinned to, so it
        // shrinks again when a section collapses or tabs change.
        .fixedSize(horizontal: false, vertical: true)
        .pinsMenuBarWindowHeight()
        // AppKit focuses the first cap field whenever the popover opens; clear it so a stray
        // keystroke can't silently edit a cap.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            guard let window = note.object as? NSWindow else { return }
            Task { @MainActor in window.makeFirstResponder(nil) }
        }
    }

    private var header: some View {
        let isClaude = selectedTab == .claude
        let enabled = isClaude ? (store.config?.enabled == true) : (store.config?.agy?.enabled == true)
        return HStack(spacing: 10) {
            Image(systemName: enabled ? "arrow.triangle.2.circlepath" : "pause.fill")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(RoundedRectangle(cornerRadius: 8).fill(enabled ? Color.accentColor.gradient : Color.gray.gradient))
            VStack(alignment: .leading, spacing: 1) {
                Text(isClaude ? "Tự đổi tài khoản Claude" : "Tự đổi tài khoản Antigravity (agy)")
                    .font(.headline)
                Text(subtitle(isClaude: isClaude, enabled: enabled))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Picker("", selection: $selectedTab) {
                Text(claudeTabTitle).tag(ProviderTab.claude)
                Text(agyTabTitle).tag(ProviderTab.agy)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 320)
            Spacer().frame(width: 6)
            Toggle("Tự đổi acc", isOn: isClaude ? store.binding(\.enabled, fallback: false) : store.agyEnabledBinding)
                .toggleStyle(.switch)
                .labelsHidden()
                .disabled(store.config == nil)
                .help(isClaude ? "Bật/tắt tự động đổi tài khoản Claude" : "Bật/tắt tự động đổi tài khoản Antigravity (agy) theo trần nhóm Gemini")
        }
    }

    private func subtitle(isClaude: Bool, enabled: Bool) -> String {
        if !enabled { return "Đang tắt · không tự đổi acc nào (vẫn xem quota và đổi tay được)" }
        return isClaude ? "Đang bật · kiểm tra mỗi 60 giây" : "Đang bật · kiểm tra mỗi 60 giây · tính trần theo nhóm Gemini"
    }

    private var claudeTabTitle: String {
        if let id = store.state?.activeAccountId, let used = store.state?.usage?[id] ?? nil {
            return "Claude · \(Int(used.rounded()))%"
        }
        return "Claude"
    }

    private var agyTabTitle: String {
        if let agy = store.state?.agy, let id = agy.activeAccountId, let used = agy.usage?[id] ?? nil {
            return "Antigravity (agy) · \(Int(used.rounded()))%"
        }
        return "Antigravity (agy)"
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Button { store.runNow() } label: { Label("Chạy ngay", systemImage: "play.fill") }
                .help("Chạy script ngay thay vì đợi lượt kế tiếp (mỗi 60 giây)")
            Toggle("Mở cùng máy", isOn: Binding(get: { store.opensAtLogin }, set: { store.setOpensAtLogin($0) }))
                .toggleStyle(.checkbox)
            Toggle("Mồi reset 5h (Claude)", isOn: Binding(get: { store.config?.primeResets == true }, set: { on in store.update { $0.primeResets = on } }))
                .toggleStyle(.checkbox)
                .disabled(store.config == nil)
                .help("Khung 5h Claude ngay khi reset sẽ được gửi 1 câu “hello” (Haiku, vài giây) để khung mới bắt đầu luôn — các khung nối liền nhau, nhiều lượt reset nhất mỗi ngày.")
            Toggle(isOn: Binding(get: { store.config?.nightWatch == true }, set: { on in store.update { $0.nightWatch = on } })) {
                Label("Chế độ ngủ", systemImage: "moon.zzz.fill")
            }
            .toggleStyle(.checkbox)
            .disabled(store.config == nil)
            .help("Mỗi 10 phút, một phiên Opus đọc màn hình các phiên Claude im lặng ≥ 5 phút và nhắn chúng làm tiếp. Chỉ chọn phương án an toàn; tự tắt đầu giờ hành chính.")
            Spacer()
            Button { uninstall() } label: { Label("Gỡ cài đặt…", systemImage: "trash") }
                .help("Dừng tự đổi acc, trả login gốc cho System default, xoá launch agent và cấu hình")
            Button { NSApplication.shared.terminate(nil) } label: { Label("Thoát", systemImage: "power") }
        }
    }

    /// Asks first, then AppInstaller.uninstall(); on success the app leaves the login items and quits.
    private func uninstall() {
        NSApp.activate(ignoringOtherApps: true)
        let confirm = NSAlert()
        confirm.alertStyle = .warning
        confirm.messageText = "Gỡ Orca Autoswitch?"
        confirm.informativeText = "Dừng tự đổi acc, trả login gốc cho System default (~/.claude), xoá launch agent và cấu hình (danh sách acc, trần, giờ hành chính). Orca cần đang mở. Xong thì kéo app vào Thùng rác."
        confirm.addButton(withTitle: "Gỡ cài đặt")
        confirm.addButton(withTitle: "Huỷ")
        guard confirm.runModal() == .alertFirstButtonReturn else { return }
        if let problem = AppInstaller().uninstall() {
            let failed = NSAlert()
            failed.messageText = "Chưa gỡ được"
            failed.informativeText = problem
            failed.runModal()
            return
        }
        if store.opensAtLogin { store.setOpensAtLogin(false) }
        NSApplication.shared.terminate(nil)
    }
}
