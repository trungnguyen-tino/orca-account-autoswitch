import SwiftUI

/// Compact card for the account Orca is using now: 5h gauge with the cap marker and a reset
/// countdown, the weekly gauge with its reset, and what the last script run decided — two lines.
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
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.08)))
    }

    private func content(_ state: AutoswitchState) -> some View {
        let active = state.activeAccount
        let rule = active.flatMap { account in store.config?.priority.first { $0.matches(account) } }
        let cap = rule.map { Double(state.businessHours == true ? $0.capBusinessHours : $0.capOffHours) }
        let windows = active.flatMap { state.windows?[$0.id] ?? nil }

        // Two lines: account, 5h gauge and the cap in force; then the weekly gauge and the last run.
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("ĐANG DÙNG").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    HStack(spacing: 5) {
                        Text(active.map(state.displayName) ?? "—").font(.headline).lineLimit(1)
                        if let plan = rule?.plan ?? active?.plan { PlanTag(plan: plan) }
                    }
                }
                .frame(width: 230, alignment: .leading)
                if let session = windows?.session {
                    sessionGauge(session, cap: cap)
                } else {
                    Spacer()
                }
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
            HStack(spacing: 18) {
                weeklyGauge(windows?.weekly, cap: cap)
                Spacer(minLength: 12)
                lastRun(state)
            }
        }
    }

    /// "21%  ▬▬▬▬▬▬|  ↻ 00:00 · còn 42p" on one line; the cap tick sits on the bar.
    private func sessionGauge(_ session: UsageWindow, cap: Double?) -> some View {
        HStack(spacing: 10) {
            Text("\(Int(session.used.rounded()))%")
                .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(UsageBar.tint(used: session.used, cap: cap))
                .frame(width: 64, alignment: .trailing)
            UsageBar(used: session.used, cap: cap, height: 8)
            if let resetsAt = session.resetsAt {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Text("↻ \(ResetFormat.label(resetsAt)) · \(ResetFormat.remaining(resetsAt, now: context.date))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
            }
        }
        .help("Khung 5 giờ\(cap.map { " · trần \(Int($0))%" } ?? "")")
    }

    /// "Tuần  56%  ▬▬▬|  ↻ T4 20:00 · còn 3 ngày 22g": the weekly window counts toward the same cap,
    /// and once it is used up the account is out until that reset.
    private func weeklyGauge(_ window: UsageWindow?, cap: Double?) -> some View {
        HStack(spacing: 8) {
            Text("Tuần").foregroundStyle(.secondary)
            if let window {
                Text("\(Int(window.used.rounded()))%")
                    .font(.system(size: 14, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(UsageBar.tint(used: window.used, cap: cap))
                UsageBar(used: window.used, cap: cap, height: 6)
                    .frame(width: 120)
                if let resetsAt = window.resetsAt {
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        Text("↻ \(ResetFormat.dayLabel(resetsAt)) · \(ResetFormat.remaining(resetsAt, now: context.date))")
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    }
                }
            } else {
                Text("không có hạn mức tuần").foregroundStyle(.tertiary)
            }
        }
        .font(.caption.monospacedDigit())
        .help(window?.resetsAt.map { "Hạn mức tuần · reset \(ResetFormat.fullLabel($0))" } ?? "")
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
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .font(.caption)
        .help(state.reason)
    }
}
