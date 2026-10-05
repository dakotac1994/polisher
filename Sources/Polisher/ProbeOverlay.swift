import AppKit
import PolisherCore

/// Draws a transient red outline where the host app reports the selection
/// bounds, to verify AX -> screen coordinate conversion (incl. flipping).
/// Phase 0 only: this is a geometry test harness, not the real underline UI.
final class ProbeOverlay {
    private var panel: NSPanel?
    private var hideTimer: Timer?

    func show(axRect: ProbeRect, seconds: TimeInterval = 2.5) {
        guard let primary = NSScreen.screens.first else { return }
        let flipped = axRect.flippedForAppKit(primaryDisplayHeight: Double(primary.frame.height))
        let frame = NSRect(x: flipped.x, y: flipped.y, width: max(flipped.width, 2), height: max(flipped.height, 2))

        hide()
        let panel = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.hasShadow = false

        let view = OutlineView(frame: NSRect(origin: .zero, size: frame.size))
        panel.contentView = view
        panel.orderFrontRegardless()
        self.panel = panel

        hideTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            self?.hide()
        }
    }

    func hide() {
        hideTimer?.invalidate()
        hideTimer = nil
        panel?.orderOut(nil)
        panel = nil
    }
}

private final class OutlineView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let inset = bounds.insetBy(dx: 1.5, dy: 1.5)
        NSColor.systemRed.withAlphaComponent(0.9).setStroke()
        let path = NSBezierPath(roundedRect: inset, xRadius: 3, yRadius: 3)
        path.lineWidth = 3
        path.stroke()
        NSColor.systemRed.withAlphaComponent(0.12).setFill()
        path.fill()
    }
}
