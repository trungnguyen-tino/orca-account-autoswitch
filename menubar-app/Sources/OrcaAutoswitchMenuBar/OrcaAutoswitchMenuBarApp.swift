import SwiftUI

@main
struct OrcaAutoswitchMenuBarApp: App {
    /// What still blocks the install (no Orca…), shown at the top of the popover.
    @State private var setupProblems: [String]
    @State private var store: AutoswitchStore
    /// nil on a Mac without a `linuxtest` SSH host: no "Máy test Linux" section, nothing polled.
    @State private var testMachine = TestMachineMonitor.isSSHHostConfigured() ? TestMachineMonitor() : nil

    init() {
        // Before the store's first read: the first start creates config.json.
        _setupProblems = State(initialValue: AppInstaller().install())
        _store = State(initialValue: AutoswitchStore())
    }

    var body: some Scene {
        MenuBarExtra {
            MenuPanelView(store: store, testMachine: testMachine, setupProblems: setupProblems)
        } label: {
            MenuBarLabel(store: store)
        }
        .menuBarExtraStyle(.window)
    }
}

/// What sits in the macOS menu bar: a state icon plus active Claude and Antigravity (`agy`) used %,
/// and 💳 while an account renews within `AccountRule.renewalNoticeDays` ("Quản lý acc").
struct MenuBarLabel: View {
    let store: AutoswitchStore

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: symbol)
            if let labelText { Text(labelText) }
        }
    }

    private var symbol: String {
        let claudeOff = store.config?.enabled == false
        let agyOff = store.config?.agy?.enabled != true
        if store.errorMessage != nil || store.state?.action == "error" || store.state?.agy?.action == "error" {
            return "exclamationmark.triangle"
        }
        if claudeOff && agyOff { return "pause.circle" }
        return "arrow.triangle.2.circlepath"
    }

    private var labelText: String? {
        var parts: [String] = []
        if store.config?.enabled != false,
           let state = store.state,
           let id = state.activeAccountId,
           let used = state.usage?[id] ?? nil {
            parts.append("\(Int(used.rounded()))%")
        }
        if store.config?.agy?.enabled == true,
           let agy = store.state?.agy,
           let id = agy.activeAccountId,
           let used = agy.usage?[id] ?? nil {
            parts.append("A:\(Int(used.rounded()))%")
        }
        if store.config?.allRules.contains(where: { $0.renewalIsDue() }) == true {
            parts.append("💳")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
