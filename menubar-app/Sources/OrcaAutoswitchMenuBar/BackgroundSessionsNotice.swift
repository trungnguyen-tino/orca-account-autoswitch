import AppKit
import SwiftUI

/// Orange box listing background sessions stopped at a usage limit. Switching accounts cannot reach them
/// (the Claude Code daemon keeps its own copy of the login), so each row says which account it is stuck
/// on and how to bring it back to a normal pane. Shows nothing when there are none.
struct BackgroundSessionsNotice: View {
    let state: AutoswitchState

    var body: some View {
        if let sessions = state.backgroundStuck, !sessions.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Label("Phiên nền kẹt hạn mức — đổi acc không tới được phiên nền; dừng nó trong `claude agents` rồi mở lại trong pane thường",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                ForEach(sessions) { session in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("“\(session.name)” · \(URL(fileURLWithPath: session.cwd).lastPathComponent) · kẹt acc \(accountNames(session))")
                            .fontWeight(.medium)
                        Text(session.notice).foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            Text(session.resumeCommand)
                                .font(.system(.caption, design: .monospaced))
                                .textSelection(.enabled)
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(session.resumeCommand, forType: .string)
                            } label: {
                                Image(systemName: "doc.on.doc")
                            }
                            .buttonStyle(.borderless)
                            .help("Chép lệnh mở lại phiên trong pane thường")
                        }
                    }
                }
            }
            .font(.caption)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
        }
    }

    private func accountNames(_ session: StuckBackgroundSession) -> String {
        let names = session.accountIds
            .compactMap { id in state.accounts?.first { $0.id == id } }
            .map(state.displayName)
        return names.isEmpty ? "không rõ" : names.joined(separator: " / ")
    }
}
