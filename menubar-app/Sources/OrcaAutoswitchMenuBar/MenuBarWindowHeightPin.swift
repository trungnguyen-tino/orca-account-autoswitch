import AppKit
import SwiftUI

/// MenuBarExtra's window grows with its content but never shrinks back: after "Lịch sử 7 ngày" or
/// "Máy test Linux" was opened once, the window stayed ~1100 pt tall with the panel floating in the
/// middle, transparent above and below. This keeps the window exactly as tall as the panel, its top
/// edge pinned under the menu bar, and never taller than the screen.
extension View {
    func pinsMenuBarWindowHeight() -> some View { modifier(PinsMenuBarWindowHeight()) }
}

private struct PinsMenuBarWindowHeight: ViewModifier {
    @State private var height: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .background(WindowHeightPin(contentHeight: height))
            // While the window is momentarily taller (or clamped by the screen), keep the header in view.
            .frame(maxHeight: .infinity, alignment: .top)
    }
}

private struct WindowHeightPin: NSViewRepresentable {
    let contentHeight: CGFloat

    func makeNSView(context: Context) -> WindowHeightPinView { WindowHeightPinView() }

    func updateNSView(_ view: WindowHeightPinView, context: Context) { view.contentHeight = contentHeight }
}

/// Resizes its window to `contentHeight` whenever that changes, the view lands in a window, or anyone
/// else (SwiftUI re-showing the panel with its stale size) resizes the window.
private final class WindowHeightPinView: NSView {
    var contentHeight: CGFloat = 0 {
        didSet { if contentHeight != oldValue { scheduleFit() } }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResizeNotification, object: nil)
        guard let window else { return }
        NotificationCenter.default.addObserver(self, selector: #selector(windowDidResize), name: NSWindow.didResizeNotification, object: window)
        scheduleFit()
    }

    @objc private func windowDidResize(_ note: Notification) { scheduleFit() }

    /// Next run-loop turn: never resize the window from inside SwiftUI's own layout or resize pass.
    private func scheduleFit() {
        Task { @MainActor [weak self] in self?.fit() }
    }

    private func fit() {
        guard let window, contentHeight > 0 else { return }
        var frame = window.frame
        let wanted = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: frame.width, height: contentHeight)).height
        let screenBottom = (window.screen ?? NSScreen.main)?.visibleFrame.minY ?? frame.minY
        let height = min(wanted, frame.maxY - screenBottom)
        guard abs(frame.height - height) >= 1 else { return }
        frame.origin.y = frame.maxY - height // AppKit's y grows upward: keep the top edge where it is.
        frame.size.height = height
        window.setFrame(frame, display: true)
    }
}
