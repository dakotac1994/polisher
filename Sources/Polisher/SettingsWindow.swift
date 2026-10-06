import AppKit
import PolisherCore

/// Minimal settings window: engine choice, local-server URL/model,
/// custom instruction. Saved to UserDefaults via PolisherSettings.
final class SettingsController: NSObject, NSTextFieldDelegate {
    private var window: NSWindow?
    private var enginePopup: NSPopUpButton!
    private var baseField: NSTextField!
    private var modelField: NSTextField!
    private var instructionField: NSTextField!
    private var dictionaryField: NSTextField!
    private var perAppBundleField: NSTextField!
    private var perAppInstructionField: NSTextField!
    private var perAppList: NSStackView!
    private var statsLabel: NSTextField!
    private var autocompleteCheck: NSButton!
    private var autocompleteDisabledField: NSTextField!
    var onSaved: (() -> Void)?

    func show() {
        if window == nil { build() }
        loadValues()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func build() {
        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 560),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false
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

        func sectionTitle(_ text: String) -> NSTextField {
            let label = NSTextField(labelWithString: text)
            label.font = NSFont.boldSystemFont(ofSize: 13)
            return label
        }

        enginePopup = NSPopUpButton()
        enginePopup.addItems(withTitles: PolisherSettings.EngineKind.allCases.map(\.rawValue))
        baseField = NSTextField()
        modelField = NSTextField()
        instructionField = NSTextField()
        instructionField.placeholderString = "e.g. Prefer American spelling; keep it terse"

        dictionaryField = NSTextField()
        dictionaryField.placeholderString = "e.g. Polisher, Gemma, llama.cpp (comma-separated, never edited)"

        perAppBundleField = NSTextField()
        perAppBundleField.placeholderString = "bundle ID, e.g. com.apple.TextEdit"
        perAppInstructionField = NSTextField()
        perAppInstructionField.placeholderString = "instruction for this app"
        let perAppAdd = NSButton(title: "Add / Update", target: self, action: #selector(perAppAddTapped))
        perAppAdd.bezelStyle = .rounded
        perAppList = NSStackView()
        perAppList.orientation = .vertical
        perAppList.spacing = 4
        perAppList.alignment = .leading

        statsLabel = NSTextField(labelWithString: "")
        statsLabel.font = NSFont.systemFont(ofSize: 12)
        let statsReset = NSButton(title: "Reset stats", target: self, action: #selector(statsResetTapped))
        statsReset.bezelStyle = .rounded

        let engineSection = NSStackView(views: [
            sectionTitle("Engine"),
            formRow("Engine:", enginePopup),
            formRow("Server URL:", baseField),
            formRow("Model:", modelField),
            formRow("Custom instruction:", instructionField),
        ])
        engineSection.orientation = .vertical
        engineSection.alignment = .leading
        engineSection.spacing = 8

        let dictionarySection = NSStackView(views: [
            sectionTitle("Dictionary — never edit these"),
            formRow("Words:", dictionaryField),
        ])
        dictionarySection.orientation = .vertical
        dictionarySection.alignment = .leading
        dictionarySection.spacing = 8

        let perAppSection = NSStackView(views: [
            sectionTitle("Per-app instructions"),
            formRow("App bundle ID:", perAppBundleField),
            formRow("Instruction:", perAppInstructionField),
            perAppAdd,
            perAppList,
        ])
        perAppSection.orientation = .vertical
        perAppSection.alignment = .leading
        perAppSection.spacing = 8

        let statsSection = NSStackView(views: [
            sectionTitle("Local stats (counts only, never your text)"),
            statsLabel,
            statsReset,
        ])
        statsSection.orientation = .vertical
        statsSection.alignment = .leading
        statsSection.spacing = 8

        autocompleteCheck = NSButton()
        autocompleteCheck.title = "Enable autocomplete (ghost text, Tab to accept)"
        autocompleteCheck.setButtonType(.switch)
        autocompleteDisabledField = NSTextField()
        autocompleteDisabledField.placeholderString = "Never in these apps (bundle IDs, comma-separated): com.apple.Terminal, …"
        let autocompleteNote = NSTextField(labelWithString: "Experimental. Shows a gray continuation as you type in apps with text bounds; Tab accepts, Esc dismisses.")
        autocompleteNote.font = NSFont.systemFont(ofSize: 10)
        autocompleteNote.textColor = .secondaryLabelColor
        let autocompleteSection = NSStackView(views: [
            sectionTitle("Autocomplete (experimental)"),
            autocompleteCheck,
            formRow("Skip apps:", autocompleteDisabledField),
            autocompleteNote,
        ])
        autocompleteSection.orientation = .vertical
        autocompleteSection.alignment = .leading
        autocompleteSection.spacing = 8

        let save = NSButton(title: "Save", target: self, action: #selector(saveTapped))
        save.bezelStyle = .rounded
        let note = NSTextField(labelWithString: "Embedded (default): Gemma 4 GGUF runs in-process, no server. Server engines: llama-server (8080/v1), Ollama (localhost:11434/v1), LM Studio (1234/v1). Apple FM needs macOS 26. \(LlamaEngine.discoveredDescription).")
        note.font = NSFont.systemFont(ofSize: 10)
        note.textColor = .secondaryLabelColor
        note.lineBreakMode = .byWordWrapping
        note.maximumNumberOfLines = 4

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        let stack = NSStackView(views: [engineSection, dictionarySection, perAppSection, autocompleteSection, statsSection, note, save])
        stack.orientation = .vertical
        stack.spacing = 16
        stack.alignment = .leading
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = stack
        scroll.translatesAutoresizingMaskIntoConstraints = false

        if let content = w.contentView {
            content.addSubview(scroll)
            NSLayoutConstraint.activate([
                scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
                scroll.topAnchor.constraint(equalTo: content.topAnchor),
                scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor),
                stack.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
                stack.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
                stack.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor, constant: -28),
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
        dictionaryField.stringValue = s.dictionaryWords.joined(separator: ", ")
        autocompleteCheck.state = s.autocompleteEnabled ? .on : .off
        autocompleteDisabledField.stringValue = s.autocompleteDisabledApps.joined(separator: ", ")
        refreshPerAppList()
        refreshStats()
    }

    private func refreshPerAppList() {
        perAppList.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let entries = PolisherSettings.shared.perAppInstructions.sorted(by: { $0.key < $1.key })
        if entries.isEmpty {
            perAppList.addArrangedSubview(NSTextField(labelWithString: "None yet."))
        }
        for (bundleID, instruction) in entries {
            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = 8
            let label = NSTextField(labelWithString: "\(bundleID): \(instruction)")
            label.lineBreakMode = .byTruncatingTail
            let remove = NSButton(title: "Remove", target: self, action: #selector(perAppRemoveTapped(_:)))
            remove.bezelStyle = .rounded
            remove.identifier = NSUserInterfaceItemIdentifier(bundleID)
            row.addArrangedSubview(label)
            row.addArrangedSubview(remove)
            perAppList.addArrangedSubview(row)
        }
    }

    private func refreshStats() {
        let s = PolisherSettings.shared
        statsLabel.stringValue = "Checks run: \(s.statChecks) · Fixes applied: \(s.statApplies) · Suggestions dismissed: \(s.statDismisses)"
    }

    @objc private func perAppAddTapped() {
        let bundleID = perAppBundleField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let instruction = perAppInstructionField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bundleID.isEmpty, !instruction.isEmpty else { return }
        var entries = PolisherSettings.shared.perAppInstructions
        entries[bundleID] = instruction
        PolisherSettings.shared.perAppInstructions = entries
        perAppBundleField.stringValue = ""
        perAppInstructionField.stringValue = ""
        refreshPerAppList()
    }

    @objc private func perAppRemoveTapped(_ sender: NSButton) {
        guard let bundleID = sender.identifier?.rawValue else { return }
        var entries = PolisherSettings.shared.perAppInstructions
        entries.removeValue(forKey: bundleID)
        PolisherSettings.shared.perAppInstructions = entries
        refreshPerAppList()
    }

    @objc private func statsResetTapped() {
        PolisherSettings.shared.resetStats()
        refreshStats()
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
        s.dictionaryWords = dictionaryField.stringValue
            .components(separatedBy: CharacterSet(charactersIn: ",;"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        s.autocompleteEnabled = autocompleteCheck.state == .on
        s.autocompleteDisabledApps = autocompleteDisabledField.stringValue
            .components(separatedBy: CharacterSet(charactersIn: ",;"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        onSaved?()
        window?.close()
    }
}
