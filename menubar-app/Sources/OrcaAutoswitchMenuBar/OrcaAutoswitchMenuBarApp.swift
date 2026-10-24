import SwiftUI

@main
struct OrcaAutoswitchMenuBarApp: App {
    @State private var store = AutoswitchStore()

    var body: some Scene {
        MenuBarExtra {
            MenuPanelView(store: store)
        } label: {
            MenuBarLabel(store: store)
        }
        .menuBarExtraStyle(.window)
    }
}

/// What sits in the macOS menu bar: a state icon plus the active account's used %.
struct MenuBarLabel: View {
    let store: AutoswitchStore

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: symbol)
            if let usageText { Text(usageText) }
        }
    }

    private var symbol: String {
        if store.config?.enabled == false { return "pause.circle" }
        if store.state?.action == "error" || store.errorMessage != nil { return "exclamationmark.triangle" }
        return "arrow.triangle.2.circlepath"
    }

    private var usageText: String? {
        guard store.config?.enabled != false,
              let state = store.state,
              let id = state.activeAccountId,
              let used = state.usage?[id] ?? nil else { return nil }
        return "\(Int(used.rounded()))%"
    }
}
