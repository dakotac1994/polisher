import AppKit
import ApplicationServices
import PolisherCore

/// First-run onboarding: Accessibility → local model → try it.
/// Shown once (until "Get started" is pressed); re-openable from the
/// Polisher menu.
final class OnboardingController: NSObject {
    private var window: NSWindow?
    private var axStatus: NSTextField!
    private var modelStatus: NSTextField!
    var onRequestAccessibility: (() -> Void)?

    func show() {
        if window == nil { build() }
        refresh()
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func sectionTitle(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = NSFont.boldSystemFont(ofSize: 14)
        return label
    }

    private func build() {
        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 400),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        w.title = "Welcome to Polisher"
        w.isReleasedWhenClosed = false

        let intro = NSTextField(wrappingLabelWithString:
            "Polisher is your personal, local-first writing assistant. Three steps and you're polishing:")
        intro.font = NSFont.systemFont(ofSize: 12)

        axStatus = NSTextField(labelWithString: "")
        axStatus.font = NSFont.systemFont(ofSize: 12)
        let axButton = NSButton(title: "Request Accessibility Permission…",
                                target: self, action: #selector(axButtonTapped))
        axButton.bezelStyle = .rounded

        modelStatus = NSTextField(labelWithString: "")
        modelStatus.font = NSFont.systemFont(ofSize: 12)
        let modelButton = NSButton(title: "Start local model",
                                   target: self, action: #selector(modelButtonTapped))
        modelButton.bezelStyle = .rounded

        let tryLabel = NSTextField(wrappingLabelWithString:
            "3. Try it — in TextEdit, type \"Helo wodlr\", select it, and press ⌘⇧F. " +
            "Or enable Inline Suggestions (⌘⇧I) and just keep typing.")
        tryLabel.font = NSFont.systemFont(ofSize: 12)

        let done = NSButton(title: "Get started", target: self, action: #selector(doneTapped))
        done.bezelStyle = .rounded
        done.keyEquivalent = "\r"

        let stack = NSStackView(views: [
            intro,
            sectionTitle("1. Accessibility"),
            axStatus, axButton,
            sectionTitle("2. Local model"),
            modelStatus, modelButton,
            sectionTitle("3. Try it"),
            tryLabel,
            done,
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false

        if let content = w.contentView {
            content.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
                stack.topAnchor.constraint(equalTo: content.topAnchor),
            ])
        }
        window = w
    }

    private func refresh() {
        let trusted = AXIsProcessTrusted()
        axStatus.stringValue = trusted
            ? "✓ Accessibility granted."
            : "✗ Not granted yet — Polisher can't read or fix text without it."
        modelStatus.stringValue = LlamaEngine.discoveredDescription
    }

    @objc private func axButtonTapped() {
        onRequestAccessibility?()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in self?.refresh() }
    }

    @objc private func modelButtonTapped() {
        modelStatus.stringValue = "Loading embedded model…"
        let controller = self
        Task {
            do {
                let path = try await LlamaEngine.shared.ensureLoaded()
                await MainActor.run {
                    controller.modelStatus.stringValue = "Embedded model ready: \((path as NSString).lastPathComponent)"
                }
            } catch {
                await MainActor.run {
                    controller.modelStatus.stringValue = "Embedded model: \(error.localizedDescription)"
                }
            }
        }
    }

    @objc private func doneTapped() {
        PolisherSettings.shared.didOnboard = true
        window?.close()
    }
}
