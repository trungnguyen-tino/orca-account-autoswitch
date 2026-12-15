import SwiftUI

/// Compact card for the currently active Antigravity (`agy`) account: Gemini 5h gauge with cap marker
/// and reset countdown, Gemini weekly gauge, Claude/GPT summary, and last decision.
struct AgyActiveAccountCard: View {
    let store: AutoswitchStore

    var body: some View {
        Group {
            if let state = store.state, let agy = state.agy {
                content(state: state, agy: agy)
            } else {
                Label("Chưa có dữ liệu Antigravity (state.json) — bấm “Chạy ngay”.", systemImage: "hourglass")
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

    private func content(state: AutoswitchState, agy: AgyAutoswitchState) -> some View {
        let active = agy.activeAccount
        let rule = active.flatMap { account in store.config?.agy?.priority.first { $0.email == account.email } }
        let cap = rule.map { Double(state.businessHours == true ? $0.capBusinessHours : $0.capOffHours) }
        let windows = active.flatMap { agy.windows?[$0.id] ?? nil }

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("ĐANG DÙNG · AGY").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    HStack(spacing: 5) {
                        Text(active.map(agy.displayName) ?? "—").font(.headline).lineLimit(1)
                        if let plan = rule?.plan { PlanTag(plan: plan) }
                    }
                }
                .frame(width: 230, alignment: .leading)
                if let session = windows?.geminiSession {
                    geminiSessionGauge(session, cap: cap)
                } else {
                    Text("Gemini 5h: –")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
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
                geminiWeeklyGauge(windows?.geminiWeekly, cap: cap)
                otherSummary(windows)
                Spacer(minLength: 12)
                lastRun(updatedDate: state.updatedDate, agy: agy)
            }
        }
    }

    private func geminiSessionGauge(_ session: UsageWindow, cap: Double?) -> some View {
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
        .help("Gemini Models · Khung 5 giờ\(cap.map { " · trần \(Int($0))%" } ?? "")")
    }

    private func geminiWeeklyGauge(_ window: UsageWindow?, cap: Double?) -> some View {
        HStack(spacing: 8) {
            Text("Gemini Tuần").foregroundStyle(.secondary)
            if let window {
                Text("\(Int(window.used.rounded()))%")
                    .font(.system(size: 14, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(UsageBar.tint(used: window.used, cap: cap))
                UsageBar(used: window.used, cap: cap, height: 6)
                    .frame(width: 110)
                if let resetsAt = window.resetsAt {
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        Text("↻ \(ResetFormat.dayLabel(resetsAt)) · \(ResetFormat.remaining(resetsAt, now: context.date))")
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    }
                }
            } else {
                Text("–").foregroundStyle(.tertiary)
            }
        }
        .font(.caption.monospacedDigit())
        .help(window?.resetsAt.map { "Gemini Models · Tuần · reset \(ResetFormat.fullLabel($0))" } ?? "")
    }

    private func otherSummary(_ windows: AgyAccountWindows?) -> some View {
        let s5h = windows?.otherSession.map { "\(Int($0.used.rounded()))%" } ?? "–"
        let sWeek = windows?.otherWeekly.map { "\(Int($0.used.rounded()))%" } ?? "–"
        return HStack(spacing: 5) {
            Text("Claude/GPT:").foregroundStyle(.secondary)
            Text("5h \(s5h) · Tuần \(sWeek)").foregroundStyle(.blue)
        }
        .font(.caption.monospacedDigit())
        .help("Nhóm Claude & GPT trong agy (không tính vào trần xoay)")
    }

    private func lastRun(updatedDate: Date, agy: AgyAutoswitchState) -> some View {
        let (symbol, color): (String, Color) = switch agy.action {
        case "switch": ("arrow.left.arrow.right.circle.fill", .blue)
        case "off": ("pause.circle.fill", .gray)
        case "error": ("exclamationmark.triangle.fill", .red)
        case "dry-run": ("eye.circle.fill", .purple)
        default: ("checkmark.circle.fill", .green)
        }
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).foregroundStyle(color)
            Text("\(updatedDate.formatted(date: .omitted, time: .standard)) · \(agy.reason)")
                .foregroundStyle(agy.action == "error" ? Color.red : Color.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .font(.caption)
        .help(agy.reason)
    }
}
