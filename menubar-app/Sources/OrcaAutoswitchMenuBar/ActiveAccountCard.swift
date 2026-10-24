import SwiftUI

/// Hero card for the account Orca is using now: big 5h gauge with the cap marker and a reset
/// countdown, weekly / Fable lines, and what the last script run decided.
struct ActiveAccountCard: View {
    let store: AutoswitchStore

    var body: some View {
        Group {
            if let state = store.state {
                content(state)
            } else {
                Label("Chưa có kết quả chạy nào (state.json) — bấm “Chạy ngay”.", systemImage: "hourglass")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.08)))
    }

    private func content(_ state: AutoswitchState) -> some View {
        let active = state.activeAccount
        let rule = active.flatMap { account in store.config?.priority.first { $0.matches(account) } }
        let cap = rule.map { Double(state.businessHours == true ? $0.capBusinessHours : $0.capOffHours) }
        let windows = active.flatMap { state.windows?[$0.id] ?? nil }

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("ĐANG DÙNG").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    Text(active.map(state.displayName) ?? "—").font(.title3.weight(.semibold))
                }
                Spacer()
                if let inHours = state.businessHours {
                    Label(
                        "\(inHours ? "Giờ hành chính" : "Ngoài giờ")\(cap.map { " · trần \(Int($0))%" } ?? "")",
                        systemImage: inHours ? "briefcase.fill" : "moon.fill"
                    )
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill((inHours ? Color.blue : Color.indigo).opacity(0.15)))
                }
            }
            if let session = windows?.session {
                sessionGauge(session, cap: cap)
            }
            HStack(spacing: 18) {
                secondaryLine("Tuần", windows?.weekly, missing: "không có hạn mức tuần")
                secondaryLine("Fable tuần", windows?.fableWeekly, missing: "không có")
            }
            Divider()
            lastRun(state)
        }
    }

    private func sessionGauge(_ session: UsageWindow, cap: Double?) -> some View {
        HStack(alignment: .center, spacing: 14) {
            Text("\(Int(session.used.rounded()))%")
                .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(UsageBar.tint(used: session.used, cap: cap))
                .frame(minWidth: 70, alignment: .leading)
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("Khung 5 giờ")
                    Spacer()
                    if let cap { Text("trần \(Int(cap))%").foregroundStyle(.secondary) }
                }
                .font(.caption)
                UsageBar(used: session.used, cap: cap, height: 10)
                if let resetsAt = session.resetsAt {
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        HStack {
                            Text("↻ Reset \(ResetFormat.label(resetsAt))")
                            Spacer()
                            Text(ResetFormat.remaining(resetsAt, now: context.date))
                        }
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func secondaryLine(_ title: String, _ window: UsageWindow?, missing: String) -> some View {
        HStack(spacing: 6) {
            Text(title).foregroundStyle(.secondary)
            if let window {
                Text("\(Int(window.used.rounded()))%").fontWeight(.medium)
                if let resetsAt = window.resetsAt {
                    Text("↻ \(ResetFormat.label(resetsAt))").foregroundStyle(.secondary)
                }
            } else {
                Text(missing).foregroundStyle(.tertiary)
            }
        }
        .font(.caption.monospacedDigit())
    }

    private func lastRun(_ state: AutoswitchState) -> some View {
        let (symbol, color): (String, Color) = switch state.action {
        case "switch": ("arrow.left.arrow.right.circle.fill", .blue)
        case "off": ("pause.circle.fill", .gray)
        case "error": ("exclamationmark.triangle.fill", .red)
        case "dry-run": ("eye.circle.fill", .purple)
        default: ("checkmark.circle.fill", .green)
        }
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).foregroundStyle(color)
            Text("\(state.updatedDate.formatted(date: .omitted, time: .standard)) · \(state.reason)")
                .foregroundStyle(state.action == "error" ? Color.red : Color.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.caption)
    }
}
