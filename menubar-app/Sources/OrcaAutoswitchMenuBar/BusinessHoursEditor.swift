import SwiftUI

/// Business-hours days and clock range, plus the age at which a reading is marked "~".
struct BusinessHoursEditor: View {
    let store: AutoswitchStore

    /// Display order Mon→Sun, mapped to JavaScript `Date.getDay()` numbers used in config.json.
    private static let days: [(label: String, day: Int)] = [
        ("T2", 1), ("T3", 2), ("T4", 3), ("T5", 4), ("T6", 5), ("T7", 6), ("CN", 0)
    ]

    private static let clockFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Ngày").frame(width: 34, alignment: .leading)
                ForEach(Self.days, id: \.day) { item in
                    Toggle(item.label, isOn: dayBinding(item.day)).toggleStyle(.button)
                }
            }
            HStack {
                Text("Từ").frame(width: 34, alignment: .leading)
                DatePicker("", selection: clockBinding(\.businessHours.start), displayedComponents: .hourAndMinute)
                    .labelsHidden()
                Text("đến")
                DatePicker("", selection: clockBinding(\.businessHours.end), displayedComponents: .hourAndMinute)
                    .labelsHidden()
            }
            HStack {
                Text("Gắn nhãn “SỐ CŨ” khi Orca chưa đọc lại acc quá")
                Stepper(value: store.binding(\.maxStaleMinutes, fallback: 30), in: 5...240, step: 5) {
                    Text("\(store.config?.maxStaleMinutes ?? 30) phút").monospacedDigit()
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            if let hours = store.config?.businessHours, hours.start >= hours.end {
                Text("Giờ bắt đầu phải trước giờ kết thúc — hiện không có khung giờ hành chính nào.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }

    /// "T2–T6 · 08:00–16:30"; non-contiguous days are listed ("T2, T4 · …").
    static func summary(_ hours: BusinessHours) -> String {
        let picked = days.filter { hours.days.contains($0.day) }
        let positions = days.indices.filter { hours.days.contains(days[$0].day) }
        let contiguous = positions.count >= 3 && positions.last! - positions.first! == positions.count - 1
        let dayText = picked.isEmpty ? "không ngày nào"
            : contiguous ? "\(picked.first!.label)–\(picked.last!.label)"
            : picked.map(\.label).joined(separator: ", ")
        return "\(dayText) · \(hours.start)–\(hours.end)"
    }

    private func dayBinding(_ day: Int) -> Binding<Bool> {
        Binding(
            get: { store.config?.businessHours.days.contains(day) ?? false },
            set: { isOn in
                store.update { config in
                    var days = Set(config.businessHours.days)
                    if isOn { days.insert(day) } else { days.remove(day) }
                    config.businessHours.days = days.sorted()
                }
            }
        )
    }

    /// Bridges the "HH:mm" string in config.json to the Date a DatePicker edits (date part ignored).
    private func clockBinding(_ keyPath: WritableKeyPath<AutoswitchConfig, String>) -> Binding<Date> {
        let text = store.binding(keyPath, fallback: "00:00")
        return Binding(
            get: { Self.clockFormatter.date(from: text.wrappedValue) ?? .now },
            set: { text.wrappedValue = Self.clockFormatter.string(from: $0) }
        )
    }
}
