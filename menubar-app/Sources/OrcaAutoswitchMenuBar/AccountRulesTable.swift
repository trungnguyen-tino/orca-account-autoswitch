import SwiftUI
import UniformTypeIdentifiers

/// Column widths shared by the header and every row so the list lines up.
private let capColumnWidth: CGFloat = 70
private let sessionColumnWidth: CGFloat = 210
private let weeklyColumnWidth: CGFloat = 236
private let fableColumnWidth: CGFloat = 100

/// Rotation list in priority order: one line per account with usage, 5h and weekly countdowns and both caps.
/// Rows reorder by drag and drop (handle on the left); the arrow on the right switches to that account.
/// "Làm mới số liệu" re-reads every account's usage now instead of at the next 5-minute refresh.
struct AccountRulesTable: View {
    let store: AutoswitchStore
    @State private var draggingID: String?

    var body: some View {
        let rules = store.config?.priority ?? []
        let inBusinessHours = store.state?.businessHours
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text("THỨ TỰ ƯU TIÊN XOAY")
                Button { store.requestRefresh() } label: {
                    Label(store.isRefreshing ? "Đang làm mới…" : "Làm mới số liệu", systemImage: "arrow.clockwise")
                }
                .controlSize(.small)
                .disabled(store.isRefreshing)
                .help("Đọc lại hạn mức 5h / tuần / Fable của mọi acc ngay. Acc Anthropic đang chặn đọc (rate limited) giữ số cũ (~) tới khi Orca đọc lại được.")
                Spacer()
                Text("Khung 5h · reset").frame(width: sessionColumnWidth, alignment: .leading)
                Text("Tuần · reset").frame(width: weeklyColumnWidth, alignment: .leading)
                Text("Fable").frame(width: fableColumnWidth, alignment: .leading)
                Text("Trần HC")
                    .fontWeight(inBusinessHours == true ? .bold : .regular)
                    .frame(width: capColumnWidth)
                Text("Ngoài giờ")
                    .fontWeight(inBusinessHours == false ? .bold : .regular)
                    .frame(width: capColumnWidth)
                Color.clear.frame(width: 24, height: 1)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)

            ForEach(Array(rules.enumerated()), id: \.element.id) { index, rule in
                AccountRow(store: store, rule: rule, index: index, draggingID: $draggingID)
                    .opacity(draggingID == rule.id ? 0.5 : 1)
                    .onDrop(of: [.text], delegate: RowDropDelegate(targetID: rule.id, draggingID: $draggingID, store: store))
            }

            let added = store.accountsMissingFromPriority
            let gone = store.rulesMissingFromOrca
            if !added.isEmpty || !gone.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.triangle.2.circlepath.circle").foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Danh sách khác với Orca").font(.caption.weight(.semibold))
                        if !added.isEmpty {
                            Text("Mới trong Orca: \(added.map { store.state?.displayName(of: $0) ?? $0.email }.joined(separator: ", "))")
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
                    Button { store.syncWithOrca() } label: { Label("Cập nhật danh sách", systemImage: "arrow.clockwise") }
                        .help("Thêm acc mới xuống cuối (bật xoay, trần 95% / 95%) và bỏ acc Orca không còn")
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.accentColor.opacity(0.08)))
            }
        }
        // onDrag has no "drag ended" callback and performDrop only fires when the drop lands on a row, so a
        // drop in the gap between rows, outside the list, or a cancelled drag left that row stuck at half
        // opacity. While a drag is on, watch the mouse button and end the drag state once it is released.
        .task(id: draggingID) {
            guard draggingID != nil else { return }
            while !Task.isCancelled, NSEvent.pressedMouseButtons & 1 != 0 {
                try? await Task.sleep(for: .milliseconds(200))
            }
            if !Task.isCancelled { draggingID = nil }
        }
    }
}

/// Live reorder while a dragged row passes over another one.
private struct RowDropDelegate: DropDelegate {
    let targetID: String
    @Binding var draggingID: String?
    let store: AutoswitchStore

    func dropEntered(info: DropInfo) {
        guard let draggingID, draggingID != targetID else { return }
        withAnimation(.snappy) { store.move(draggingID, to: targetID) }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        draggingID = nil
        return true
    }
}

/// One rotation entry on a single line: drag handle, priority badge (green = in use), rotation switch,
/// name + tags, 5h and weekly gauges each with reset time and countdown, both caps (the one in force
/// highlighted) and the "use this account now" arrow.
private struct AccountRow: View {
    let store: AutoswitchStore
    let rule: AccountRule
    let index: Int
    @Binding var draggingID: String?

    var body: some View {
        let state = store.state
        let account = state?.account(for: rule)
        let isActive = account != nil && account?.id == state?.activeAccountId
        let inBusinessHours = state?.businessHours
        let cap = Double(inBusinessHours == true ? rule.capBusinessHours : rule.capOffHours)
        let stale = account.map { state?.stale?.contains($0.id) == true } ?? false
        let entry = account.flatMap { state?.windows?[$0.id] }
        let windows = entry ?? nil
        let goneFromOrca = account == nil && state?.accounts?.isEmpty == false
        // Primed for the window still running: the hello started it.
        let prime = account.flatMap { state?.primes?[$0.id] }
        let primedAt = prime.flatMap { ($0.resetsAt ?? 0) > Date().timeIntervalSince1970 * 1000 ? $0.primedAt : nil }
        // Old profile folders (sessions opened before the shared login): who runs for whom.
        let hostedFor = account.flatMap { a in state?.hosted?.first { $0.value.liveAccountId == a.id }?.key }
        let lentTo = account.flatMap { state?.hosted?[$0.id]?.liveAccountId }
        let nameOf = { (id: String) in state?.accounts?.first { $0.id == id }.map { state?.displayName(of: $0) ?? $0.email } ?? id }
        let isPending = account != nil && store.pendingSwitchID == account?.id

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
                .help(isActive ? "Acc đang dùng" : "")
            Toggle("", isOn: store.ruleBinding(rule.id, \.enabled, fallback: false))
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
                .help("Tắt = acc này không tham gia xoay: không bao giờ bị đổi sang, cũng không bị đổi đi")
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    let name = account.flatMap { state?.displayName(of: $0) } ?? rule.email
                    Text(name)
                        .font(.system(size: 14, weight: isActive ? .semibold : .regular))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(name)
                    if let plan = rule.plan ?? account?.plan { PlanTag(plan: plan) }
                    RenewalTag(rule: rule)
                    if let primedAt, let resetsAt = prime?.resetsAt {
                        TagLabel(text: "MỒI", color: .blue)
                            .help("Đã gửi hello lúc \(ResetFormat.label(primedAt)) để bắt đầu khung 5h — khung này reset lúc \(ResetFormat.label(resetsAt)).")
                    }
                    if isPending { TagLabel(text: "ĐANG CHUYỂN", color: .blue).help("Đã yêu cầu dùng acc này; script chuyển trong lượt chạy kế tiếp (≤ 60 giây).") }
                    if let hostedFor { TagLabel(text: "KHE CŨ", color: .purple).help("Đang chạy cho các phiên mở trước khi có khe chung (khe riêng của \(nameOf(hostedFor))).") }
                    if let lentTo { TagLabel(text: "NHƯỜNG", color: .gray).help("Khe riêng của acc này đang cho \(nameOf(lentTo)) chạy các phiên cũ; trả lại khi các phiên đó thoát.") }
                    if let until = rule.until, let day = AccountRule.dayFormatter.date(from: until) {
                        let shown = day.formatted(.dateTime.day(.twoDigits).month(.twoDigits))
                        if rule.isExpired() {
                            TagLabel(text: "HẾT HẠN", color: .red).help("Gói hết hạn sau ngày \(shown): script không chọn, không mồi, không giữ đăng nhập acc này nữa.")
                        } else {
                            TagLabel(text: "TỚI \(shown)", color: .orange).help("Gói không gia hạn: dùng tới hết ngày \(shown), sau đó script tự thôi dùng acc này.")
                        }
                    }
                    if goneFromOrca { TagLabel(text: "MẤT", color: .gray).help("Orca không còn acc này — bấm “Cập nhật danh sách” để bỏ.") }
                    if entry == .some(nil) && lentTo == nil { TagLabel(text: "LỖI", color: .red).help("Orca báo lỗi khi đọc usage, script không chọn acc này.") }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(stale ? "Số có dấu ~ là số cũ: Orca chưa đọc lại acc này, khung đã reset tính 0%." : "")
                WindowCell(window: windows?.session, cap: cap, stale: stale)
                    .frame(width: sessionColumnWidth, alignment: .leading)
                WindowCell(window: windows?.weekly, cap: cap, stale: stale, weekly: true)
                    .frame(width: weeklyColumnWidth, alignment: .leading)
                FableCell(window: windows?.fableWeekly, stale: stale)
                    .frame(width: fableColumnWidth, alignment: .leading)
            }
            .opacity(rule.enabled && !rule.isExpired() ? 1 : 0.4)
            .layoutPriority(1)
            CapField(value: store.ruleBinding(rule.id, \.capBusinessHours, fallback: 0), highlighted: inBusinessHours == true)
            CapField(value: store.ruleBinding(rule.id, \.capOffHours, fallback: 0), highlighted: inBusinessHours == false)
            Group {
                if let account, !isActive {
                    Button { store.requestSwitch(to: account.id) } label: {
                        Image(systemName: isPending ? "hourglass" : "arrow.right.circle")
                    }
                    .buttonStyle(.borderless)
                    .font(.system(size: 17))
                    .disabled(store.pendingSwitchID != nil)
                    .help("Dùng acc này ngay: chép vào khe chung, mọi phiên Claude trong Orca chạy tiếp bằng acc này")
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

/// Percentage editor: type an exact number (Enter to apply) or nudge by 5; clamped to 1…100.
/// `highlighted` marks the cap that applies right now.
struct CapField: View {
    let value: Binding<Int>
    var highlighted = false

    var body: some View {
        HStack(spacing: 1) {
            TextField("", value: clamped, format: .number)
                .textFieldStyle(.plain)
                .frame(width: 30)
                .multilineTextAlignment(.trailing)
                .font(.system(size: 14).monospacedDigit().weight(highlighted ? .semibold : .regular))
            Text("%").foregroundStyle(.secondary)
            Stepper("", value: clamped, in: 1...100, step: 5).labelsHidden()
        }
        .padding(.leading, 6)
        .padding(.vertical, 4)
        .frame(width: capColumnWidth)
        .background(RoundedRectangle(cornerRadius: 7).fill(highlighted ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(highlighted ? Color.accentColor.opacity(0.55) : Color.clear))
    }

    private var clamped: Binding<Int> {
        Binding(get: { value.wrappedValue }, set: { value.wrappedValue = min(100, max(1, $0)) })
    }
}
