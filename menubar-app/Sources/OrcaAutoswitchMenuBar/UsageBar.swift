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
/// (e.g. organization-plan accounts have no weekly cap).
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

/// One usage window on one line of a row: bar, used %, reset time and a live countdown.
/// 5h: "↻ 06:40 · 4g40p". Weekly: always with the weekday ("↻ T4 20:00 · 3n22g"), drawn in orange once
/// the week is used up — the account is out of rotation until that reset. "–" for plans without one.
struct WindowCell: View {
    let window: UsageWindow?
    let cap: Double?
    let stale: Bool
    var weekly = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            HStack(spacing: 6) {
                UsageBar(used: window?.used ?? 0, cap: cap, stale: stale, height: 6)
                    .frame(width: 48)
                    .opacity(window == nil ? 0 : 1)
                percentText(window, cap: cap, stale: stale)
                    .frame(width: 46, alignment: .trailing)
                if let window, let resetsAt = window.resetsAt {
                    let usedUp = weekly && cap.map { window.used >= $0 } == true
                    Text("↻ \(weekly ? ResetFormat.dayLabel(resetsAt) : ResetFormat.label(resetsAt)) · \(ResetFormat.short(resetsAt, now: context.date))")
                        .font(.system(size: 12, weight: usedUp ? .semibold : .regular).monospacedDigit())
                        .foregroundStyle(usedUp ? Color.orange : Color.secondary)
                        .lineLimit(1)
                }
            }
            .font(.system(size: 13).monospacedDigit())
        }
        .help(weekly ? weeklyHelp : "")
    }

    private var weeklyHelp: String {
        guard let window else { return "Gói này không có hạn mức tuần chung" }
        return window.resetsAt.map { "Hạn mức tuần · reset \(ResetFormat.fullLabel($0))" } ?? "Hạn mức tuần"
    }
}

/// Secondary usage window of a row: blue bar (no cap — does not count toward it) and used %,
/// with reset details in the tooltip. Used for Claude's Fable weekly and agy's Claude/GPT buckets.
struct InfoWindowCell: View {
    let window: UsageWindow?
    let stale: Bool
    let title: String
    var emptyHelp = "Gói này không có hạn mức riêng"

    var body: some View {
        HStack(spacing: 6) {
            UsageBar(used: window?.used ?? 0, cap: nil, stale: stale, height: 6)
                .frame(width: 44)
                .opacity(window == nil ? 0 : 1)
            percentText(window, cap: nil, stale: stale)
                .frame(width: 44, alignment: .trailing)
        }
        .font(.system(size: 13).monospacedDigit())
        .help(help)
    }

    private var help: String {
        guard let window else { return emptyHelp }
        let reset = window.resetsAt.map { " · reset \(ResetFormat.fullLabel($0))" } ?? ""
        return "\(title) (không tính vào trần)\(reset)"
    }
}

/// Fable weekly window of a row: blue bar (no cap — Fable doesn't count toward it) and used %.
/// Its reset matches the weekly one shown beside it, so the reset sits in the tooltip only.
struct FableCell: View {
    let window: UsageWindow?
    let stale: Bool

    var body: some View {
        InfoWindowCell(
            window: window,
            stale: stale,
            title: "Hạn mức tuần Fable",
            emptyHelp: "Gói này không có hạn mức Fable riêng"
        )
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

    private static let dayMonth: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "dd/MM"
        return formatter
    }()

    /// Nearest minute: Anthropic reports some resets as 19:59:59, which should read 20:00.
    private static func minuteDate(_ epochMs: Double) -> Date {
        Date(timeIntervalSince1970: (epochMs / 60_000).rounded() * 60)
    }

    /// "T5" … "CN" (Sunday).
    private static func weekday(_ date: Date) -> String {
        let weekday = Calendar.current.component(.weekday, from: date) // 1 = Sunday
        return weekday == 1 ? "CN" : "T\(weekday)"
    }

    /// "20:50" when the reset is within 24 h, otherwise "T5 20:00".
    static func label(_ epochMs: Double) -> String {
        let date = minuteDate(epochMs)
        let time = clock.string(from: date)
        guard date.timeIntervalSinceNow > 86_400 else { return time }
        return weekday(date) + " " + time
    }

    /// Weekly resets: always with the weekday ("T4 20:00", "CN 03:00") so a glance tells which day.
    static func dayLabel(_ epochMs: Double) -> String {
        let date = minuteDate(epochMs)
        return weekday(date) + " " + clock.string(from: date)
    }

    /// Tooltips: "T4 11/11 20:00".
    static func fullLabel(_ epochMs: Double) -> String {
        let date = minuteDate(epochMs)
        return "\(weekday(date)) \(dayMonth.string(from: date)) \(clock.string(from: date))"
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
