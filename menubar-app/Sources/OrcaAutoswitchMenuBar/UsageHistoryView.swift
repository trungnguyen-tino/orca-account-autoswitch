import SwiftUI

/// Mirror of ../history-summary.json (usage-history.js): per day and account, % of 5h windows used,
/// minutes as the account in use, and switches to it — rebuilt from the autoswitch log every run.
struct HistorySummary: Codable, Equatable {
    var generatedAt: Double
    /// Newest first.
    var days: [HistoryDay]
}

struct HistoryDay: Codable, Equatable {
    /// "yyyy-MM-dd", local.
    var date: String
    var switches: Int
    /// Orca account id (or the log label for accounts Orca no longer has) → that day's figures.
    var accounts: [String: HistoryEntry]
}

struct HistoryEntry: Codable, Equatable {
    /// % of 5h windows used that day; 100 = one full window.
    var used: Double
    var liveMinutes: Double
    var switchesTo: Int
}

/// "Lịch sử 7 ngày": one row per account that was used, one column per day (oldest left, today right),
/// the day's switches on top and a 7-day total (in 5h windows) with the average burn rate.
struct UsageHistoryView: View {
    let store: AutoswitchStore

    private static let dayColumn: CGFloat = 62
    private static let totalColumn: CGFloat = 160
    /// A day can hold about five 5h windows; bars are drawn against that.
    private static let fullDay = 500.0

    var body: some View {
        if let history = store.history, !history.days.isEmpty {
            let days = Array(history.days.reversed())
            let rows = rows(days)
            Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 6) {
                GridRow {
                    Text("Acc").gridColumnAlignment(.leading)
                    ForEach(days, id: \.date) { day in
                        Text(label(day.date)).frame(width: Self.dayColumn, alignment: .trailing)
                    }
                    Text("7 ngày").frame(width: Self.totalColumn, alignment: .trailing)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                GridRow {
                    Text("Số lần đổi acc").foregroundStyle(.secondary)
                    ForEach(days, id: \.date) { day in
                        Text("\(day.switches)").frame(width: Self.dayColumn, alignment: .trailing)
                    }
                    Text("\(days.reduce(0) { $0 + $1.switches })").frame(width: Self.totalColumn, alignment: .trailing)
                }
                .font(.system(size: 13).monospacedDigit())
                Divider().gridCellUnsizedAxes(.horizontal)
                ForEach(rows, id: \.key) { row in
                    GridRow {
                        Text(name(row.key)).lineLimit(1).truncationMode(.middle).help(name(row.key))
                        ForEach(days, id: \.date) { day in
                            cell(day.accounts[row.key]).frame(width: Self.dayColumn, alignment: .trailing)
                        }
                        total(row).frame(width: Self.totalColumn, alignment: .trailing)
                    }
                    .font(.system(size: 13).monospacedDigit())
                }
            }
        } else {
            Text("Chưa có lịch sử (history-summary.json) — script ghi sau lượt chạy kế tiếp.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private struct Row {
        let key: String
        let used: Double
        let liveMinutes: Double
    }

    /// Accounts with any use in these days, most used first.
    private func rows(_ days: [HistoryDay]) -> [Row] {
        var used: [String: Double] = [:]
        var minutes: [String: Double] = [:]
        for day in days {
            for (key, entry) in day.accounts {
                used[key, default: 0] += entry.used
                minutes[key, default: 0] += entry.liveMinutes
            }
        }
        return used.filter { $0.value >= 1 }
            .map { Row(key: $0.key, used: $0.value, liveMinutes: minutes[$0.key] ?? 0) }
            .sorted { $0.used > $1.used }
    }

    private func cell(_ entry: HistoryEntry?) -> some View {
        let used = entry?.used ?? 0
        return VStack(alignment: .trailing, spacing: 2) {
            Text(used >= 1 ? "\(Int(used.rounded()))%" : "–")
                .foregroundStyle(used >= 1 ? Color.primary : Color.secondary.opacity(0.5))
            UsageBar(used: min(used / Self.fullDay * 100, 100), cap: nil, height: 4)
                .frame(width: 44)
                .opacity(used >= 1 ? 1 : 0)
        }
        .help(entry.map { e in
            "\(Int(e.used.rounded()))% khung 5h · \(hours(e.liveMinutes)) đang dùng ở khe chung · được chuyển sang \(e.switchesTo) lần"
        } ?? "")
    }

    private func total(_ row: Row) -> some View {
        let windows = row.used / 100
        let rate = row.liveMinutes >= 30 ? " · \(Int((row.used / (row.liveMinutes / 60)).rounded()))%/g" : ""
        return Text("\(String(format: "%.1f", windows)) khung\(rate)")
            .fontWeight(.medium)
            .lineLimit(1)
            .help("Tổng 7 ngày: \(Int(row.used.rounded()))% (≈ \(String(format: "%.1f", windows)) khung 5h), \(hours(row.liveMinutes)) đang dùng ở khe chung" + (rate.isEmpty ? "" : "; tốc độ trung bình khi đang dùng"))
    }

    private func hours(_ minutes: Double) -> String {
        minutes >= 60 ? String(format: "%.1f giờ", minutes / 60) : "\(Int(minutes.rounded())) phút"
    }

    private static let shortDay: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "dd/MM"
        return formatter
    }()

    /// "Hôm nay", else "dd/MM".
    private func label(_ date: String) -> String {
        guard let day = AccountRule.dayFormatter.date(from: date) else { return date }
        if Calendar.current.isDateInToday(day) { return "Hôm nay" }
        return Self.shortDay.string(from: day)
    }

    /// Display name of an Orca account id; a log label (account gone from Orca) as written.
    private func name(_ key: String) -> String {
        guard let state = store.state, let account = state.accounts?.first(where: { $0.id == key }) else { return key }
        return state.displayName(of: account)
    }
}
