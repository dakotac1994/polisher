import AppKit

/// Minimal settings window: engine choice, local-server URL/model,
/// custom instruction. Saved to UserDefaults via PolisherSettings.
final class SettingsController: NSObject, NSTextFieldDelegate {
    private var window: NSWindow?
    private var enginePopup: NSPopUpButton!
    private var baseField: NSTextField!
    private var modelField: NSTextField!
    private var instructionField: NSTextField!
    var onSaved: (() -> Void)?

    func show() {
        if window == nil { build() }
        loadValues()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func build() {
        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 230),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        w.title = "Polisher Settings"
        w.isReleasedWhenClosed = false

        func formRow(_ label: String, _ field: NSView) -> NSStackView {
            let name = NSTextField(labelWithString: label)
            name.alignment = .right
            name.widthAnchor.constraint(equalToConstant: 135).isActive = true
            field.widthAnchor.constraint(greaterThanOrEqualToConstant: 270).isActive = true
            let row = NSStackView(views: [name, field])
            row.orientation = .horizontal
            row.spacing = 8
            return row
        }

        enginePopup = NSPopUpButton()
        enginePopup.addItems(withTitles: PolisherSettings.EngineKind.allCases.map(\.rawValue))
        baseField = NSTextField()
        modelField = NSTextField()
        instructionField = NSTextField()
        instructionField.placeholderString = "e.g. Prefer American spelling; keep it terse"

        let grid = NSStackView(views: [
            formRow("Engine:", enginePopup),
            formRow("Server URL:", baseField),
            formRow("Model:", modelField),
            formRow("Custom instruction:", instructionField),
        ])
        grid.orientation = .vertical
        grid.alignment = .leading
        grid.spacing = 8

        let save = NSButton(title: "Save", target: self, action: #selector(saveTapped))
        save.bezelStyle = .rounded
        let note = NSTextField(labelWithString: "Server engines: llama-server (8080/v1), Ollama (localhost:11434/v1), LM Studio (1234/v1). Apple FM needs macOS 26. \(LocalGemmaServer.discoveredDescription) — if a Gemma 4 GGUF is cached, ⌘⇧F starts llama-server automatically.")
        note.font = NSFont.systemFont(ofSize: 10)
        note.textColor = .secondaryLabelColor
        note.lineBreakMode = .byWordWrapping
        note.maximumNumberOfLines = 4

        let stack = NSStackView(views: [grid, note, save])
        stack.orientation = .vertical
        stack.spacing = 12
        stack.alignment = .leading
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        stack.translatesAutoresizingMaskIntoConstraints = false

        if let content = w.contentView {
            content.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
                stack.topAnchor.constraint(equalTo: content.topAnchor),
            ])
        }
        w.center()
        window = w
    }

    private func loadValues() {
        let s = PolisherSettings.shared
        enginePopup.selectItem(withTitle: s.engineKind.rawValue)
        baseField.stringValue = s.httpBaseURL
        modelField.stringValue = s.httpModel
        instructionField.stringValue = s.customInstruction
    }

    @objc private func saveTapped() {
        let s = PolisherSettings.shared
        if let title = enginePopup.selectedItem?.title,
           let kind = PolisherSettings.EngineKind(rawValue: title) {
            s.engineKind = kind
        }
        s.httpBaseURL = baseField.stringValue
        s.httpModel = modelField.stringValue
        s.customInstruction = instructionField.stringValue
        onSaved?()
        window?.close()
    }
}
