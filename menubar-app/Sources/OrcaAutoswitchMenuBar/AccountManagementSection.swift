import SwiftUI

private let planColumnWidth: CGFloat = 160
private let priceColumnWidth: CGFloat = 150
private let cycleColumnWidth: CGFloat = 110
private let renewalColumnWidth: CGFloat = 330

/// "Quản lý acc": plan, price (VND) and renewal day of every Claude and Antigravity account, and what
/// they cost a month. Claude plans come from each login (state.json) unless picked here; Antigravity
/// plans are picked here only (Orca reports no Google AI tier). Written straight to config.json.
struct AccountManagementSection: View {
    let store: AutoswitchStore

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            group(.claude, title: "CLAUDE", rules: store.config?.priority ?? [])
            group(.agy, title: "ANTIGRAVITY (AGY)", rules: store.config?.agy?.priority ?? [])
        }
    }

    /// "1 acc sắp gia hạn · 2.400.000 đ/tháng" for the collapsed section.
    static func summary(_ config: AutoswitchConfig) -> String {
        let due = config.allRules.filter { $0.renewalIsDue() }.count
        let total = config.monthlyTotal(of: config.allRules)
        let parts = [due > 0 ? "\(due) acc sắp gia hạn" : nil, total > 0 ? "\(AccountPlan.vnd(total))/tháng" : nil]
        return parts.compactMap { $0 }.joined(separator: " · ")
    }

    private func group(_ provider: ProviderTab, title: String, rules: [AccountRule]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Text(title).frame(maxWidth: .infinity, alignment: .leading)
                Text("Gói").frame(width: planColumnWidth, alignment: .leading)
                Text("Giá mỗi kỳ").frame(width: priceColumnWidth, alignment: .leading)
                Text("Chu kỳ").frame(width: cycleColumnWidth, alignment: .leading)
                Text("Ngày gia hạn").frame(width: renewalColumnWidth, alignment: .leading)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            ForEach(rules) { rule in
                BillingRow(store: store, provider: provider, rule: rule)
            }
            if let config = store.config, config.monthlyTotal(of: rules) > 0 {
                Text("Tổng: \(AccountPlan.vnd(config.monthlyTotal(of: rules)))/tháng (gói năm chia 12, bỏ gói đã hết hạn)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }
}

/// One account: name, plan picker, price, billing cycle and renewal day with the next renewal.
private struct BillingRow: View {
    let store: AutoswitchStore
    let provider: ProviderTab
    let rule: AccountRule

    var body: some View {
        HStack(spacing: 10) {
            Text(name)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(name)
                .frame(maxWidth: .infinity, alignment: .leading)
            Picker("", selection: binding(\.plan, fallback: nil)) {
                Text(automaticPlanTitle).tag(String?.none)
                ForEach(provider == .claude ? AccountPlan.claudeChoices : AccountPlan.agyChoices, id: \.self) {
                    Text(AccountPlan.label($0)).tag(Optional($0))
                }
            }
            .labelsHidden()
            .frame(width: planColumnWidth)
            .help(provider == .claude
                ? "Tự động = gói của chính login acc này (Keychain); chỉ chọn tay khi muốn ghi đè."
                : "Orca không báo gói Google AI của acc agy: chọn tay Free / Pro / Ultra.")
            HStack(spacing: 4) {
                TextField("", value: binding(\.price, fallback: nil), format: .number.locale(Locale(identifier: "vi_VN")), prompt: Text("—"))
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                Text("đ").foregroundStyle(.secondary)
            }
            .frame(width: priceColumnWidth)
            Picker("", selection: cycleBinding) {
                Text("Tháng").tag("month")
                Text("Năm").tag("year")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: cycleColumnWidth)
            renewal.frame(width: renewalColumnWidth, alignment: .leading)
        }
        .font(.callout)
        .padding(.vertical, 2)
        .opacity(rule.isExpired() ? 0.5 : 1)
    }

    private var name: String {
        switch provider {
        case .claude:
            guard let state = store.state, let account = state.account(for: rule) else { return rule.email }
            return state.displayName(of: account)
        case .agy:
            guard let agy = store.state?.agy, let account = agy.account(for: rule) else { return rule.email }
            return agy.displayName(of: account)
        }
    }

    private var automaticPlanTitle: String {
        guard provider == .claude else { return "Chưa rõ" }
        return store.state?.account(for: rule)?.plan.map { "Tự động (\(AccountPlan.label($0)))" } ?? "Tự động"
    }

    /// The day picked, then when it renews next ("→ 17/01 · còn 3 ngày"), or why it does not.
    @ViewBuilder private var renewal: some View {
        if rule.renewsOn != nil {
            HStack(spacing: 6) {
                DatePicker("", selection: renewsOnBinding, displayedComponents: .date)
                    .labelsHidden()
                    .datePickerStyle(.field)
                nextRenewalText
                Button { binding(\.renewsOn, fallback: nil).wrappedValue = nil } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                }
                .buttonStyle(.borderless)
                .help("Bỏ ngày gia hạn")
            }
        } else {
            Button("Đặt ngày gia hạn") {
                binding(\.renewsOn, fallback: nil).wrappedValue = AccountRule.dayFormatter.string(from: Date())
            }
            .controlSize(.small)
        }
    }

    @ViewBuilder private var nextRenewalText: some View {
        if let until = rule.until {
            Text("không gia hạn · dùng tới \(until)").font(.caption).foregroundStyle(.secondary)
        } else if let next = rule.nextRenewal(), let days = rule.daysUntilRenewal() {
            let text = "→ \(next.formatted(.dateTime.day(.twoDigits).month(.twoDigits)))" + (days == 0 ? " · hôm nay" : " · còn \(days) ngày")
            Text(text)
                .font(.caption.monospacedDigit())
                .foregroundStyle(days == 0 ? Color.red : days <= AccountRule.renewalNoticeDays ? Color.orange : Color.secondary)
        }
    }

    private func binding<T>(_ keyPath: WritableKeyPath<AccountRule, T>, fallback: T) -> Binding<T> {
        provider == .claude
            ? store.ruleBinding(rule.id, keyPath, fallback: fallback)
            : store.agyRuleBinding(rule.id, keyPath, fallback: fallback)
    }

    private var cycleBinding: Binding<String> {
        let cycle = binding(\.cycle, fallback: nil)
        return Binding(get: { cycle.wrappedValue ?? "month" }, set: { cycle.wrappedValue = $0 })
    }

    /// Bridges the "yyyy-MM-dd" string in config.json to the Date a DatePicker edits.
    private var renewsOnBinding: Binding<Date> {
        let text = binding(\.renewsOn, fallback: nil)
        return Binding(
            get: { text.wrappedValue.flatMap { AccountRule.dayFormatter.date(from: $0) } ?? Date() },
            set: { text.wrappedValue = AccountRule.dayFormatter.string(from: $0) }
        )
    }
}
