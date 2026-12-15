import SwiftUI

/// Plan names as Orca / Claude Code give them for a login (pro, max_5x, max_20x, team, enterprise),
/// plus the Google AI tiers picked by hand for Antigravity accounts (free, pro, ultra).
enum AccountPlan {
    /// Choices in "Quản lý acc"; besides them, `nil` = read from the login (Claude) / not known (agy).
    static let claudeChoices = ["pro", "max_5x", "max_20x", "team", "enterprise"]
    static let agyChoices = ["free", "pro", "ultra"]

    /// "TEAM", "MAX 20x", "ULTRA"…: the plan in capitals, its multiplier as written.
    static func label(_ plan: String) -> String {
        let parts = plan.lowercased().split(separator: "_").map(String.init)
        guard let head = parts.first else { return plan.uppercased() }
        return ([head.uppercased()] + parts.dropFirst()).joined(separator: " ")
    }

    static func color(_ plan: String) -> Color {
        switch plan.lowercased().split(separator: "_").first.map(String.init) {
        case "pro": .blue
        case "max", "ultra": .purple
        case "team": .teal
        case "enterprise": .indigo
        default: .gray
        }
    }

    /// "1.200.000 đ".
    static func vnd(_ amount: Int) -> String {
        "\(amount.formatted(.number.locale(Locale(identifier: "vi_VN")))) đ"
    }
}

extension AccountRule {
    /// Days ahead from which a renewal is flagged (row tag, menu bar mark).
    static let renewalNoticeDays = 3

    /// The next renewal on or after today: `renewsOn` moved forward by whole cycles. `nil` when no day is
    /// set, or when the plan ends (`until`): it is not renewed.
    func nextRenewal(now: Date = Date(), calendar: Calendar = .current) -> Date? {
        guard until == nil, let renewsOn, let anchor = Self.dayFormatter.date(from: renewsOn) else { return nil }
        let today = calendar.startOfDay(for: now)
        let unit: Calendar.Component = cycle == "year" ? .year : .month
        var next = anchor
        var periods = 0
        // Counted from the anchor every time, so a 31st stays the 31st (or the month's last day).
        while next < today {
            periods += 1
            guard let date = calendar.date(byAdding: unit, value: periods, to: anchor) else { return nil }
            next = date
        }
        return next
    }

    /// Whole days from today to the next renewal; 0 = today.
    func daysUntilRenewal(now: Date = Date(), calendar: Calendar = .current) -> Int? {
        guard let next = nextRenewal(now: now, calendar: calendar) else { return nil }
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: next).day
    }

    func renewalIsDue(now: Date = Date()) -> Bool {
        daysUntilRenewal(now: now).map { $0 <= Self.renewalNoticeDays } ?? false
    }

    /// What the plan costs a month in VND: a yearly price spread over 12 months.
    var monthlyPrice: Int? {
        guard let price else { return nil }
        return cycle == "year" ? price / 12 : price
    }
}

extension AutoswitchConfig {
    /// Every Claude and Antigravity rule: billing covers both.
    var allRules: [AccountRule] { priority + (agy?.priority ?? []) }

    /// Monthly cost in VND of the plans still running (`until` not passed).
    func monthlyTotal(of rules: [AccountRule], now: Date = Date()) -> Int {
        rules.filter { !$0.isExpired(now: now) }.compactMap(\.monthlyPrice).reduce(0, +)
    }
}

/// Plan badge after an account's name.
struct PlanTag: View {
    let plan: String

    var body: some View {
        TagLabel(text: AccountPlan.label(plan), color: AccountPlan.color(plan))
    }
}

/// "GIA HẠN 17/12" from `renewalNoticeDays` before a renewal (orange), "GIA HẠN HÔM NAY" on the day (red).
struct RenewalTag: View {
    let rule: AccountRule

    var body: some View {
        if let days = rule.daysUntilRenewal(), days <= AccountRule.renewalNoticeDays, let next = rule.nextRenewal() {
            let day = next.formatted(.dateTime.day(.twoDigits).month(.twoDigits).year())
            let price = rule.price.map { " · \(AccountPlan.vnd($0))" } ?? ""
            TagLabel(text: days == 0 ? "GIA HẠN HÔM NAY" : "GIA HẠN \(next.formatted(.dateTime.day(.twoDigits).month(.twoDigits)))",
                     color: days == 0 ? .red : .orange)
                .help("Gia hạn ngày \(day)\(days == 0 ? " (hôm nay)" : " (còn \(days) ngày)")\(price). Sửa trong “Quản lý acc”.")
        }
    }
}
