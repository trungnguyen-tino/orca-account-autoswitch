import Foundation

/// Mirror of ../config.json. The Node script re-reads this file on every run,
/// so the app only has to write it — there is no other channel to the script.
struct AutoswitchConfig: Codable, Equatable {
    /// Master switch; `false` makes the script log `[off]` and never switch.
    var enabled: Bool
    var businessHours: BusinessHours
    /// Readings older than this are shown as estimates ("~"); they still count as a lower bound.
    var maxStaleMinutes: Int
    /// Rotation order: when the active account hits its cap, the first eligible entry wins.
    var priority: [AccountRule]
    /// "Mồi reset 5h": right after an account's 5h window ends, send it one "hello" so the next window
    /// starts at once (see prime-reset-windows.js). Missing = off.
    var primeResets: Bool?
    /// "Chế độ ngủ": every 10 minutes an Opus review tells quiet Claude panes how to go on (night-watch.js);
    /// turns itself off when business hours start. Missing = off.
    var nightWatch: Bool?
}

struct BusinessHours: Codable, Equatable {
    /// JavaScript `Date.getDay()` numbering: 0 = Sunday … 6 = Saturday.
    var days: [Int]
    /// "HH:mm" local time; `start` inclusive, `end` exclusive.
    var start: String
    var end: String
}

struct AccountRule: Codable, Equatable, Identifiable {
    var email: String
    /// One email can belong to several organizations, each a separate Orca account; this names which.
    /// `nil` (older configs) matches every account with this email.
    var organizationUuid: String?
    /// `false` = left out of rotation: never switched to, never switched away from.
    var enabled: Bool
    /// Max used % (5h or weekly window) before switching away, during business hours.
    var capBusinessHours: Int
    /// Same cap outside business hours and on days not listed in `businessHours.days`.
    var capOffHours: Int
    /// Last day ("yyyy-MM-dd", local) the account may be used: its subscription ends and is not renewed.
    /// From the next day the script treats it like rotation off and moves off it. `nil` = no end.
    var until: String?

    /// `until` has passed (the day after it has started).
    func isExpired(now: Date = Date()) -> Bool {
        guard let until, let day = Self.dayFormatter.date(from: until),
              let next = Calendar.current.date(byAdding: .day, value: 1, to: day) else { return false }
        return now >= next
    }

    static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    var id: String { organizationUuid.map { "\(email)|\($0)" } ?? email }

    func matches(_ account: OrcaAccount) -> Bool {
        email == account.email && (organizationUuid == nil || organizationUuid == account.organizationUuid)
    }
}

/// One managed Claude account as Orca lists it (state.json `accounts`).
struct OrcaAccount: Codable, Equatable, Identifiable {
    /// Orca's account id: the key of `usage`, `stale` and `windows`.
    var id: String
    var email: String
    var organizationUuid: String?
    var organizationName: String?
}

/// Mirror of ../state.json, written by the script after every run (including errors).
struct AutoswitchState: Codable, Equatable {
    /// Epoch milliseconds.
    var updatedAt: Double
    /// off | stay | switch | dry-run | error
    var action: String
    var reason: String
    var activeAccountId: String?
    /// Every account Orca has, in Orca's order. Missing on error runs.
    var accounts: [OrcaAccount]?
    /// Whether the run fell inside business hours (decides which cap applied).
    var businessHours: Bool?
    /// account id → used % (old readings: lower bound, reset windows as 0); `null` = Orca reported an error.
    /// Missing on error runs.
    var usage: [String: Double?]?
    /// Account ids whose reading is older than `maxStaleMinutes`.
    var stale: [String]?
    /// account id → 5h / weekly / Fable-weekly windows; `null` = Orca reported an error.
    var windows: [String: AccountWindows?]?
    /// account id → last "hello" sent to start its 5h window (primes.json).
    var primes: [String: PrimeRecord]?
    /// owner account id → the account its old profile folder hosts for sessions opened before the
    /// shared login (shared-slot.json `hosted`).
    var hosted: [String: HostedLogin]?

    var updatedDate: Date { Date(timeIntervalSince1970: updatedAt / 1000) }

    var activeAccount: OrcaAccount? { accounts?.first { $0.id == activeAccountId } }

    func account(for rule: AccountRule) -> OrcaAccount? { accounts?.first(where: rule.matches) }

    /// Email, plus the organization when another Orca account shares that email.
    func displayName(of account: OrcaAccount) -> String {
        let shared = (accounts ?? []).filter { $0.email == account.email }.count > 1
        return shared ? "\(account.email) · \(account.organizationName ?? "?")" : account.email
    }
}

/// One usage window: used % (0 once its reset has passed) and the next reset, if still ahead.
struct UsageWindow: Codable, Equatable {
    var used: Double
    /// Epoch milliseconds.
    var resetsAt: Double?
}

/// `nil` window = the plan has no such limit (Tino accounts have no overall weekly cap).
struct AccountWindows: Codable, Equatable {
    var session: UsageWindow?
    var weekly: UsageWindow?
    var fableWeekly: UsageWindow?
}

/// One "Mồi reset 5h" attempt; epoch milliseconds.
struct PrimeRecord: Codable, Equatable {
    /// Set when the hello went through.
    var primedAt: Double?
    /// When the 5h window it started ends.
    var resetsAt: Double?
    var error: String?
}

/// An old profile folder lending its login slot: which account runs there now (epoch ms).
struct HostedLogin: Codable, Equatable {
    var liveAccountId: String
    var movedAt: Double?
}
