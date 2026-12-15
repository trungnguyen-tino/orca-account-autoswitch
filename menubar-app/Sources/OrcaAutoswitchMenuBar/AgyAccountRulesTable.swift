import SwiftUI
import UniformTypeIdentifiers

private let agySessionColumnWidth: CGFloat = 200
private let agyWeeklyColumnWidth: CGFloat = 226
private let agyOtherColumnWidth: CGFloat = 96
private let agyCapColumnWidth: CGFloat = 70

/// Rotation list for Antigravity (`agy`) accounts: Gemini 5h/weekly gauges with reset countdowns
/// (caps apply to Gemini), Claude/GPT 5h/weekly secondary gauges, drag-and-drop priority, and quick switch.
struct AgyAccountRulesTable: View {
    let store: AutoswitchStore
    @State private var draggingID: String?

    var body: some View {
        let rules = store.config?.agy?.priority ?? []
        let inBusinessHours = store.state?.businessHours
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text("THỨ TỰ ƯU TIÊN XOAY · AGY")
                Button { store.requestRefresh() } label: {
                    Label(store.isRefreshing ? "Đang làm mới…" : "Làm mới số liệu", systemImage: "arrow.clockwise")
                }
                .controlSize(.small)
                .disabled(store.isRefreshing)
                .help("Đọc lại quota Gemini và Claude/GPT của mọi acc Antigravity ngay.")
                Spacer()
                Text("Gemini 5h · reset").frame(width: agySessionColumnWidth, alignment: .leading)
                Text("Gemini Tuần · reset").frame(width: agyWeeklyColumnWidth, alignment: .leading)
                Text("C/GPT 5h").frame(width: agyOtherColumnWidth, alignment: .leading)
                Text("C/GPT Tuần").frame(width: agyOtherColumnWidth, alignment: .leading)
                Text("Trần HC")
                    .fontWeight(inBusinessHours == true ? .bold : .regular)
                    .frame(width: agyCapColumnWidth)
                Text("Ngoài giờ")
                    .fontWeight(inBusinessHours == false ? .bold : .regular)
                    .frame(width: agyCapColumnWidth)
                Color.clear.frame(width: 24, height: 1)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)

            if rules.isEmpty, store.agyAccountsMissingFromPriority.isEmpty {
                Text("Chưa có tài khoản Antigravity nào được lưu trong Orca (Settings > AI Provider Accounts).")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
            }

            ForEach(Array(rules.enumerated()), id: \.element.id) { index, rule in
                AgyAccountRow(store: store, rule: rule, index: index, draggingID: $draggingID)
                    .opacity(draggingID == rule.id ? 0.5 : 1)
                    .onDrop(of: [.text], delegate: AgyRowDropDelegate(targetID: rule.id, draggingID: $draggingID, store: store))
            }

            let added = store.agyAccountsMissingFromPriority
            let gone = store.agyRulesMissingFromOrca
            if !added.isEmpty || !gone.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.triangle.2.circlepath.circle").foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Danh sách agy khác với Orca").font(.caption.weight(.semibold))
                        if !added.isEmpty {
                            Text("Mới trong Orca: \(added.map { store.state?.agy?.displayName(of: $0) ?? $0.email }.joined(separator: ", "))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        if !gone.isEmpty {
                            Text("Đã xoá khỏi Orca: \(gone.map(\.email).joined(separator: ", "))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                    Spacer(minLength: 4)
                    Button { store.syncAgyWithOrca() } label: { Label("Cập nhật danh sách", systemImage: "arrow.clockwise") }
                        .help("Thêm acc agy mới xuống cuối (bật xoay, trần 95% / 95%) và bỏ acc Orca không còn")
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.accentColor.opacity(0.08)))
            }
        }
        .task(id: draggingID) {
            guard draggingID != nil else { return }
            while !Task.isCancelled, NSEvent.pressedMouseButtons & 1 != 0 {
                try? await Task.sleep(for: .milliseconds(200))
            }
            if !Task.isCancelled { draggingID = nil }
        }
    }
}

private struct AgyRowDropDelegate: DropDelegate {
    let targetID: String
    @Binding var draggingID: String?
    let store: AutoswitchStore

    func dropEntered(info: DropInfo) {
        guard let draggingID, draggingID != targetID else { return }
        withAnimation(.snappy) { store.moveAgy(draggingID, to: targetID) }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        draggingID = nil
        return true
    }
}

private struct AgyAccountRow: View {
    let store: AutoswitchStore
    let rule: AccountRule
    let index: Int
    @Binding var draggingID: String?

    var body: some View {
        let agy = store.state?.agy
        let account = agy?.account(for: rule)
        let isActive = account != nil && account?.id == agy?.activeAccountId
        let inBusinessHours = store.state?.businessHours
        let cap = Double(inBusinessHours == true ? rule.capBusinessHours : rule.capOffHours)
        let stale = account.map { agy?.stale?.contains($0.id) == true } ?? false
        let entry = account.flatMap { agy?.windows?[$0.id] }
        let windows = entry ?? nil
        let goneFromOrca = account == nil && agy?.accounts?.isEmpty == false
        let isPending = account != nil && store.pendingAgySwitchID == account?.id

        HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.tertiary)
                .frame(width: 14, height: 26)
                .contentShape(Rectangle())
                .onDrag {
                    draggingID = rule.id
                    return NSItemProvider(object: rule.id as NSString)
                }
                .help("Kéo để đổi thứ tự ưu tiên")
            Text("\(index + 1)")
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(isActive ? Color.white : Color.secondary)
                .frame(width: 22, height: 22)
                .background(Circle().fill(isActive ? Color.green : Color.primary.opacity(0.08)))
                .help(isActive ? "Acc agy đang dùng" : "")
            Toggle("", isOn: store.agyRuleBinding(rule.id, \.enabled, fallback: false))
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
                .help("Tắt = acc này không tham gia xoay tự động")
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    let name = account.flatMap { agy?.displayName(of: $0) } ?? rule.email
                    Text(name)
                        .font(.system(size: 14, weight: isActive ? .semibold : .regular))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(name)
                    if let plan = rule.plan { PlanTag(plan: plan) }
                    RenewalTag(rule: rule)
                    if isPending { TagLabel(text: "ĐANG CHUYỂN", color: .blue).help("Đã yêu cầu dùng acc agy này; script chuyển ngay.") }
                    if let until = rule.until, let day = AccountRule.dayFormatter.date(from: until) {
                        let shown = day.formatted(.dateTime.day(.twoDigits).month(.twoDigits))
                        if rule.isExpired() {
                            TagLabel(text: "HẾT HẠN", color: .red).help("Gói hết hạn sau ngày \(shown): script không tự chọn acc này nữa.")
                        } else {
                            TagLabel(text: "TỚI \(shown)", color: .orange).help("Gói không gia hạn: dùng tới hết ngày \(shown).")
                        }
                    }
                    if goneFromOrca { TagLabel(text: "MẤT", color: .gray).help("Orca không còn acc agy này — bấm “Cập nhật danh sách” để bỏ.") }
                    if entry == .some(nil) { TagLabel(text: "LỖI", color: .red).help("Orca chưa đọc được quota của acc này, script không tự chọn.") }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(stale ? "Số có dấu ~ là số cũ: Orca chưa quét lại acc này, khung đã qua giờ reset tính 0%." : "")

                WindowCell(window: windows?.geminiSession, cap: cap, stale: stale)
                    .frame(width: agySessionColumnWidth, alignment: .leading)
                WindowCell(window: windows?.geminiWeekly, cap: cap, stale: stale, weekly: true)
                    .frame(width: agyWeeklyColumnWidth, alignment: .leading)
                InfoWindowCell(window: windows?.otherSession, stale: stale, title: "Claude & GPT · Khung 5h")
                    .frame(width: agyOtherColumnWidth, alignment: .leading)
                InfoWindowCell(window: windows?.otherWeekly, stale: stale, title: "Claude & GPT · Tuần")
                    .frame(width: agyOtherColumnWidth, alignment: .leading)
            }
            .opacity(rule.enabled && !rule.isExpired() ? 1 : 0.4)
            .layoutPriority(1)
            CapField(value: store.agyRuleBinding(rule.id, \.capBusinessHours, fallback: 95), highlighted: inBusinessHours == true)
            CapField(value: store.agyRuleBinding(rule.id, \.capOffHours, fallback: 95), highlighted: inBusinessHours == false)
            Group {
                if let account, !isActive {
                    Button { store.requestAgySwitch(to: account.id) } label: {
                        Image(systemName: isPending ? "hourglass" : "arrow.right.circle")
                    }
                    .buttonStyle(.borderless)
                    .font(.system(size: 17))
                    .disabled(store.pendingAgySwitchID != nil)
                    .help("Dùng acc agy này ngay: đổi trong Orca và cập nhật token agy trên máy; chat Orca chuyển ở tin nhắn kế, terminal agy đang mở giữ nguyên không bị ngắt.")
                } else {
                    Color.clear
                }
            }
            .frame(width: 24, height: 24)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 10)
        .background(RoundedRectangle(cornerRadius: 9).fill(isActive ? Color.green.opacity(0.08) : Color.primary.opacity(0.03)))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(isActive ? Color.green.opacity(0.4) : Color.clear))
    }
}
