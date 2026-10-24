import SwiftUI

/// Capsule bar: fill = used %, tick = the cap in force. Green well under the cap, orange within
/// 15 points of it, red at or over it; blue for windows that don't count toward the cap.
/// Old readings ("~") are drawn faded.
struct UsageBar: View {
    let used: Double
    var cap: Double?
    var stale = false
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.1))
                Capsule()
                    .fill(Self.tint(used: used, cap: cap).gradient)
                    .frame(width: used > 0 ? max(height, geo.size.width * min(used, 100) / 100) : 0)
                if let cap {
                    Capsule()
                        .fill(Color.primary.opacity(0.6))
                        .frame(width: 2, height: height + 4)
                        .offset(x: geo.size.width * min(cap, 100) / 100 - 1)
                }
            }
        }
        .frame(height: height)
        .opacity(stale ? 0.45 : 1)
    }

    static func tint(used: Double, cap: Double?) -> Color {
        guard let cap else { return .blue }
        if used >= cap { return .red }
        if used >= cap - 15 { return .orange }
        return .green
    }
}

/// "11%", "~11%" for an old reading, red at or over the cap; "–" when the plan has no such limit
/// (e.g. Tino accounts have no weekly cap).
private func percentText(_ window: UsageWindow?, cap: Double?, stale: Bool) -> some View {
    Group {
        if let window {
            Text("\(stale ? "~" : "")\(Int(window.used.rounded()))%")
                .fontWeight(.medium)
                .foregroundStyle(cap.map { window.used >= $0 } == true ? Color.red : stale ? Color.secondary : Color.primary)
        } else {
            Text("–").foregroundStyle(.tertiary)
        }
    }
}

/// 5h window on one line of a row: bar, used %, reset time and a live countdown ("↻ 06:40 · 4g40p").
struct SessionCell: View {
    let window: UsageWindow?
    let cap: Double?
    let stale: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            HStack(spacing: 6) {
                UsageBar(used: window?.used ?? 0, cap: cap, stale: stale, height: 6)
                    .frame(width: 52)
                    .opacity(window == nil ? 0 : 1)
                percentText(window, cap: cap, stale: stale)
                    .frame(width: 52, alignment: .trailing)
                if let resetsAt = window?.resetsAt {
                    Text("↻ \(ResetFormat.label(resetsAt)) · \(ResetFormat.short(resetsAt, now: context.date))")
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .font(.system(size: 13).monospacedDigit())
        }
    }
}

/// Weekly window in a row: bar and used %, the reset time in the tooltip; "–" for plans without one.
struct WeeklyCell: View {
    let window: UsageWindow?
    let cap: Double?
    let stale: Bool

    var body: some View {
        HStack(spacing: 6) {
            UsageBar(used: window?.used ?? 0, cap: cap, stale: stale, height: 6)
                .frame(width: 44)
                .opacity(window == nil ? 0 : 1)
            percentText(window, cap: cap, stale: stale)
                .frame(width: 52, alignment: .trailing)
        }
        .font(.system(size: 13).monospacedDigit())
        .help(window.map { w in w.resetsAt.map { "Hạn mức tuần · reset \(ResetFormat.label($0))" } ?? "Hạn mức tuần" } ?? "Gói này không có hạn mức tuần chung")
    }
}

/// Fable weekly % in a row (shown only, never counted toward the cap); the reset time is in the tooltip.
struct PercentCell: View {
    let window: UsageWindow?
    let cap: Double?
    let stale: Bool

    var body: some View {
        percentText(window, cap: cap, stale: stale)
            .font(.system(size: 13).monospacedDigit())
            .help(window?.resetsAt.map { "Reset \(ResetFormat.label($0))" } ?? "")
    }
}

/// Reset-time labels shared by the active-account card and the rows.
enum ResetFormat {
    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    /// "20:50" when the reset is within 24 h, otherwise "T5 20:00" (CN = Sunday).
    static func label(_ epochMs: Double) -> String {
        let date = Date(timeIntervalSince1970: epochMs / 1000)
        let time = clock.string(from: date)
        guard date.timeIntervalSinceNow > 86_400 else { return time }
        let weekday = Calendar.current.component(.weekday, from: date) // 1 = Sunday
        return (weekday == 1 ? "CN" : "T\(weekday)") + " " + time
    }

    /// "còn 4g 52p", "còn 12p", "còn 2 ngày 3g".
    static func remaining(_ epochMs: Double, now: Date) -> String {
        let minutes = max(0, Int((epochMs / 1000 - now.timeIntervalSince1970) / 60))
        let days = minutes / 1440, hours = minutes % 1440 / 60, mins = minutes % 60
        if days > 0 { return "còn \(days) ngày \(hours)g" }
        if hours > 0 { return "còn \(hours)g \(mins)p" }
        return "còn \(mins)p"
    }

    /// Countdown for a row, without the "còn": "4g40p", "12p", "2n3g".
    static func short(_ epochMs: Double, now: Date) -> String {
        let minutes = max(0, Int((epochMs / 1000 - now.timeIntervalSince1970) / 60))
        let days = minutes / 1440, hours = minutes % 1440 / 60, mins = minutes % 60
        if days > 0 { return "\(days)n\(hours)g" }
        if hours > 0 { return "\(hours)g\(String(format: "%02d", mins))p" }
        return "\(mins)p"
    }
}

/// Small uppercase capsule label ("ĐANG DÙNG", "SỐ CŨ", "LỖI").
struct TagLabel: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(color)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(color.opacity(0.15)))
    }
}
