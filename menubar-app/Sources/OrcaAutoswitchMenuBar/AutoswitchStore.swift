import Foundation
import Observation
import ServiceManagement
import SwiftUI

/// Owns the on-disk config/state files and the launchd agent.
/// The files stay the single source of truth: every edit is written immediately,
/// and external edits (text editor, the script's state.json) are picked up by polling.
@MainActor @Observable
final class AutoswitchStore {
    static let projectDirectory = URL(fileURLWithPath: NSHomeDirectory())
        .appending(path: "Sites/orca-account-autoswitch")
    static let agentLabel = "com.trung.orca-account-autoswitch"

    private(set) var config: AutoswitchConfig?
    private(set) var state: AutoswitchState?
    /// "Lịch sử theo ngày" (history-summary.json), rewritten by the script every run.
    private(set) var history: HistorySummary?
    private(set) var errorMessage: String?
    private(set) var opensAtLogin = SMAppService.mainApp.status == .enabled

    /// Account asked for with "Dùng acc này", until a run shows it in use (or drops the request).
    private(set) var pendingSwitchID: String?
    /// Antigravity account asked for with "Dùng acc này", until a run shows it in use.
    private(set) var pendingAgySwitchID: String?
    /// "Làm mới số liệu" asked for, until the script has taken the request.
    private(set) var isRefreshing = false

    private let configURL: URL
    private let stateURL: URL
    private let historyURL: URL
    private let switchRequestURL: URL
    private let agySwitchRequestURL: URL
    private let refreshRequestURL: URL
    /// Bytes last read/written, so polling only re-decodes when someone else changed the file.
    private var lastConfigData: Data?

    init(directory: URL = AutoswitchStore.projectDirectory, pollEvery interval: Duration? = .seconds(5)) {
        configURL = directory.appending(path: "config.json")
        stateURL = directory.appending(path: "state.json")
        historyURL = directory.appending(path: "history-summary.json")
        switchRequestURL = directory.appending(path: "switch-request.json")
        agySwitchRequestURL = directory.appending(path: "agy-switch-request.json")
        refreshRequestURL = directory.appending(path: "refresh-request.json")
        reload()
        guard let interval else { return }
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                self?.reload()
            }
        }
    }

    func reload() {
        do {
            let data = try Data(contentsOf: configURL)
            if data != lastConfigData {
                config = try JSONDecoder().decode(AutoswitchConfig.self, from: data)
                lastConfigData = data
            }
            errorMessage = nil
        } catch {
            errorMessage = "Không đọc được config.json: \(error.localizedDescription)"
        }
        state = (try? Data(contentsOf: stateURL)).flatMap { try? JSONDecoder().decode(AutoswitchState.self, from: $0) }
        history = (try? Data(contentsOf: historyURL)).flatMap { try? JSONDecoder().decode(HistorySummary.self, from: $0) }
        if let pending = pendingSwitchID,
           state?.activeAccountId == pending || !FileManager.default.fileExists(atPath: switchRequestURL.path) {
            pendingSwitchID = nil
        }
        if let pendingAgy = pendingAgySwitchID,
           state?.agy?.activeAccountId == pendingAgy || !FileManager.default.fileExists(atPath: agySwitchRequestURL.path) {
            pendingAgySwitchID = nil
        }
        if isRefreshing, !FileManager.default.fileExists(atPath: refreshRequestURL.path) {
            isRefreshing = false
        }
    }

    /// Applies one edit and writes config.json atomically, so the script never reads a half-written file.
    func update(_ change: (inout AutoswitchConfig) -> Void) {
        guard var next = config else { return }
        change(&next)
        guard next != config else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            let data = try encoder.encode(next)
            try data.write(to: configURL, options: .atomic)
            config = next
            lastConfigData = data
            errorMessage = nil
        } catch {
            errorMessage = "Không ghi được config.json: \(error.localizedDescription)"
        }
    }

    // MARK: - Bindings for SwiftUI controls

    func binding<T>(_ keyPath: WritableKeyPath<AutoswitchConfig, T>, fallback: T) -> Binding<T> {
        Binding(
            get: { self.config?[keyPath: keyPath] ?? fallback },
            set: { value in self.update { $0[keyPath: keyPath] = value } }
        )
    }

    func ruleBinding<T>(_ ruleID: String, _ keyPath: WritableKeyPath<AccountRule, T>, fallback: T) -> Binding<T> {
        Binding(
            get: { self.config?.priority.first { $0.id == ruleID }?[keyPath: keyPath] ?? fallback },
            set: { value in
                self.update { config in
                    guard let index = config.priority.firstIndex(where: { $0.id == ruleID }) else { return }
                    config.priority[index][keyPath: keyPath] = value
                }
            }
        )
    }

    /// Accounts Orca has that no config.priority rule names — the script never touches those.
    var accountsMissingFromPriority: [OrcaAccount] {
        guard let config, let accounts = state?.accounts else { return [] }
        return accounts.filter { account in !config.priority.contains { $0.matches(account) } }
    }

    /// Rules for accounts Orca no longer has (removed or logged out there). Empty when the last run
    /// listed no accounts (error run, Orca closed), so a failed read never looks like "everything removed".
    var rulesMissingFromOrca: [AccountRule] {
        guard let config, let accounts = state?.accounts, !accounts.isEmpty else { return [] }
        return config.priority.filter { rule in !accounts.contains(where: rule.matches) }
    }

    /// Makes the rotation list match Orca: drops rules for accounts Orca no longer has and appends new
    /// accounts at the bottom (used only once every account above is at its cap), switched on, with the
    /// 95% caps most accounts use; adjust in the list afterwards.
    func syncWithOrca() {
        let gone = Set(rulesMissingFromOrca.map(\.id))
        let added = accountsMissingFromPriority.map {
            AccountRule(email: $0.email, organizationUuid: $0.organizationUuid, enabled: true, capBusinessHours: 95, capOffHours: 95)
        }
        update { config in
            config.priority.removeAll { gone.contains($0.id) }
            config.priority += added
        }
    }

    /// Drag and drop in the rotation list: puts `ruleID` where `targetID` is now.
    func move(_ ruleID: String, to targetID: String) {
        update { config in
            guard let from = config.priority.firstIndex(where: { $0.id == ruleID }),
                  let to = config.priority.firstIndex(where: { $0.id == targetID }), from != to else { return }
            config.priority.insert(config.priority.remove(at: from), at: to)
        }
    }

    /// "Dùng acc này": writes a one-shot request the script takes on its next run (takeSwitchRequest in
    /// orca-account-autoswitch.js) and starts that run now.
    func requestSwitch(to accountID: String) {
        if writeRequest(for: accountID, to: switchRequestURL) { pendingSwitchID = accountID }
    }

    // MARK: - Antigravity (agy)

    var agyEnabledBinding: Binding<Bool> {
        Binding(
            get: { self.config?.agy?.enabled == true },
            set: { value in
                self.update { config in
                    var agy = config.agy ?? AgyAutoswitchConfig(enabled: false, priority: [])
                    agy.enabled = value
                    config.agy = agy
                }
            }
        )
    }

    func agyRuleBinding<T>(_ ruleID: String, _ keyPath: WritableKeyPath<AccountRule, T>, fallback: T) -> Binding<T> {
        Binding(
            get: { self.config?.agy?.priority.first { $0.id == ruleID }?[keyPath: keyPath] ?? fallback },
            set: { value in
                self.update { config in
                    guard var agy = config.agy,
                          let index = agy.priority.firstIndex(where: { $0.id == ruleID }) else { return }
                    agy.priority[index][keyPath: keyPath] = value
                    config.agy = agy
                }
            }
        )
    }

    /// Saved Antigravity accounts in Orca missing from `config.agy.priority`.
    var agyAccountsMissingFromPriority: [AgyAccount] {
        guard let accounts = state?.agy?.accounts else { return [] }
        let rules = config?.agy?.priority ?? []
        return accounts.filter { account in !rules.contains { $0.email == account.email } }
    }

    /// Rules in `config.agy.priority` for Antigravity accounts no longer saved in Orca.
    var agyRulesMissingFromOrca: [AccountRule] {
        guard let rules = config?.agy?.priority, let accounts = state?.agy?.accounts, !accounts.isEmpty else { return [] }
        return rules.filter { rule in !accounts.contains { $0.email == rule.email } }
    }

    func syncAgyWithOrca() {
        let gone = Set(agyRulesMissingFromOrca.map(\.id))
        let added = agyAccountsMissingFromPriority.map {
            AccountRule(email: $0.email, enabled: true, capBusinessHours: 95, capOffHours: 95)
        }
        update { config in
            var agy = config.agy ?? AgyAutoswitchConfig(enabled: true, priority: [])
            agy.priority.removeAll { gone.contains($0.id) }
            agy.priority += added
            config.agy = agy
        }
    }

    func moveAgy(_ ruleID: String, to targetID: String) {
        update { config in
            guard var agy = config.agy,
                  let from = agy.priority.firstIndex(where: { $0.id == ruleID }),
                  let to = agy.priority.firstIndex(where: { $0.id == targetID }), from != to else { return }
            agy.priority.insert(agy.priority.remove(at: from), at: to)
            config.agy = agy
        }
    }

    func requestAgySwitch(to accountID: String) {
        if writeRequest(for: accountID, to: agySwitchRequestURL) { pendingAgySwitchID = accountID }
    }

    /// "Làm mới số liệu": the next run (started now) re-reads every account's usage instead of waiting
    /// for its 5-minute refresh.
    func requestRefresh() {
        if writeRequest(for: nil, to: refreshRequestURL) { isRefreshing = true }
    }

    /// One-shot request file ({ accountId?, requestedAt }) the script takes on its next run, started now.
    private func writeRequest(for accountID: String?, to url: URL) -> Bool {
        struct Request: Encodable { let accountId: String?; let requestedAt: Double }
        do {
            let data = try JSONEncoder().encode(Request(accountId: accountID, requestedAt: Date().timeIntervalSince1970 * 1000))
            try data.write(to: url, options: .atomic)
            runNow()
            return true
        } catch {
            errorMessage = "Không ghi được yêu cầu: \(error.localizedDescription)"
            return false
        }
    }

    // MARK: - Actions

    /// Asks launchd to run the script now instead of waiting for the next 5-minute tick.
    func runNow() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = ["kickstart", "gui/\(getuid())/\(Self.agentLabel)"]
        do {
            try process.run()
            process.waitUntilExit()
            if process.terminationStatus != 0 {
                errorMessage = "launchctl kickstart lỗi \(process.terminationStatus) — launch agent chưa được nạp?"
            }
        } catch {
            errorMessage = "Không chạy được launchctl: \(error.localizedDescription)"
        }
    }

    func setOpensAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            errorMessage = "Không đổi được 'Mở cùng máy': \(error.localizedDescription)"
        }
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }
}
