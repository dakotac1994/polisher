import AppKit
import PolisherCore

/// M1 Floating Editor: a pinned, always-on-top panel where selected text
/// from any app can be checked, corrected edit-by-edit, rewritten, and
/// pasted back. Works even where inline AX suggestions cannot.
final class FloatingEditorController: NSObject {
    private var panel: NSPanel!
    private var textView: NSTextView!
    private var statusLabel: NSTextField!
    private var suggestionsStack: NSStackView!
    private var suggestionsScroll: NSScrollView!
    private var rewritePopup: NSPopUpButton!
    private var checkTask: Task<Void, Never>?

    /// PID of the app that was frontmost when the editor was summoned, for paste-back.
    private var targetPID: pid_t = 0
    private var currentEdits: [AnchoredEdit] = []

    static let rewritePresets: [(name: String, instruction: String)] = [
        ("Professional", "Rewrite in a professional, polished tone."),
        ("Friendly", "Rewrite in a friendly, warm tone."),
        ("Concise", "Rewrite to be as concise as possible without losing meaning."),
        ("Clear", "Rewrite for maximum clarity and simple sentence structure."),
        ("Confident", "Rewrite in a confident, direct tone."),
        ("Simpler", "Rewrite in simpler words for a general audience."),
        ("Expand", "Expand slightly with more detail and smoother transitions."),
    ]

    override init() {
        super.init()
        buildPanel()
    }

    // MARK: Panel construction

    private func buildPanel() {
        let initial = NSRect(x: 0, y: 0, width: 560, height: 430)
        let panel = NSPanel(
            contentRect: initial,
            styleMask: [.titled, .closable, .resizable, .nonactivatingPanel, .utilityWindow],
            backing: .buffered, defer: false
        )
        panel.title = "Polisher — Floating Editor"
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.setFrameAutosaveName("PolisherFloatingEditor")

        let root = NSStackView()
        root.orientation = .vertical
        root.spacing = 8
        root.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        root.translatesAutoresizingMaskIntoConstraints = false

        // Toolbar row
        let toolbar = NSStackView()
        toolbar.orientation = .horizontal
        toolbar.spacing = 6
        let checkBtn = makeButton("Check", #selector(checkTapped))
        let applyAllBtn = makeButton("Apply All", #selector(applyAllTapped))
        rewritePopup = NSPopUpButton()
        rewritePopup.addItems(withTitles: Self.rewritePresets.map(\.name))
        let rewriteBtn = makeButton("Rewrite", #selector(rewriteTapped))
        let copyBtn = makeButton("Copy", #selector(copyTapped))
        let pasteBtn = makeButton("Paste Back", #selector(pasteBackTapped))
        toolbar.addArrangedSubview(checkBtn)
        toolbar.addArrangedSubview(applyAllBtn)
        toolbar.addArrangedSubview(rewritePopup)
        toolbar.addArrangedSubview(rewriteBtn)
        toolbar.addArrangedSubview(copyBtn)
        toolbar.addArrangedSubview(pasteBtn)
        root.addArrangedSubview(toolbar)

        // Editor
        let textScroll = NSScrollView()
        textScroll.hasVerticalScroller = true
        textScroll.borderType = .bezelBorder
        let tv = NSTextView()
        tv.font = NSFont.systemFont(ofSize: 14)
        tv.isRichText = false
        tv.string = "Select text in another app, then press ⌘⇧E — or type here and hit Check."
        textScroll.documentView = tv
        textScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 150).isActive = true
        textView = tv
        root.addArrangedSubview(textScroll)

        // Suggestions list
        let suggScroll = NSScrollView()
        suggScroll.hasVerticalScroller = true
        suggScroll.borderType = .bezelBorder
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        suggScroll.documentView = stack
        stack.widthAnchor.constraint(equalTo: suggScroll.widthAnchor, constant: -4).isActive = true
        suggScroll.heightAnchor.constraint(equalToConstant: 110).isActive = true
        suggestionsStack = stack
        suggestionsScroll = suggScroll
        root.addArrangedSubview(suggScroll)

        // Status
        let label = NSTextField(labelWithString: "Engine: …")
        label.font = NSFont.systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        statusLabel = label
        root.addArrangedSubview(label)

        if let content = panel.contentView {
            content.addSubview(root)
            NSLayoutConstraint.activate([
                root.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                root.trailingAnchor.constraint(equalTo: content.trailingAnchor),
                root.topAnchor.constraint(equalTo: content.topAnchor),
                root.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            ])
        }
        if !panel.setFrameUsingName("PolisherFloatingEditor") { panel.center() }
        self.panel = panel
    }

    private func makeButton(_ title: String, _ action: Selector) -> NSButton {
        let b = NSButton(title: title, target: self, action: action)
        b.bezelStyle = .rounded
        return b
    }

    // MARK: Show / capture

    /// Open the editor. `text` becomes its content (captured selection);
    /// `fromPID` is where Paste Back will return the result.
    func show(text: String?, fromPID: pid_t) {
        targetPID = fromPID
        if let text, !text.isEmpty {
            textView.string = text
            clearSuggestions()
        }
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        refreshStatus()
    }

    func refreshStatus() {
        Task { [weak self] in
            guard let self else { return }
            let engine = makeWritingEngine()
            let status = await engine.status()
            await MainActor.run { [self] in
                self.statusLabel.stringValue = "Engine: \(engine.displayName) — \(status)"
            }
        }
    }

    // MARK: Check

    @objc private func checkTapped() {
        let text = textView.string
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        checkTask?.cancel()
        setStatus("Checking…")
        PolisherSettings.shared.incrementStat("statChecks")
        checkTask = Task { [weak self] in
            guard let self else { return }
            do {
                let engine = makeWritingEngine()
                // Check paragraph-by-paragraph so long drafts stay inside
                // small-model context windows; anchored edits make merging trivial.
                var all: [AnchoredEdit] = []
                for paragraph in text.components(separatedBy: "\n\n") where !paragraph.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let bundleID = NSRunningApplication(processIdentifier: self.targetPID)?.bundleIdentifier
                    let instruction = PolisherSettings.shared.effectiveInstruction(forBundleID: bundleID)
                    let edits = try await engine.check(
                        text: paragraph,
                        customInstruction: instruction
                    )
                    all.append(contentsOf: edits)
                }
                let edits = all
                await MainActor.run { [self] in
                    self.currentEdits = edits
                    self.renderSuggestions()
                    self.setStatus(edits.isEmpty ? "No issues found." : "\(edits.count) suggestion(s). Click Apply on the ones you want.")
                }
            } catch {
                await MainActor.run { [self] in self.setStatus("Check failed: \(error.localizedDescription)") }
            }
        }
    }

    private func renderSuggestions() {
        suggestionsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (index, edit) in currentEdits.enumerated() {
            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = 6
            let label = NSTextField(labelWithString: "\(edit.original)  →  \(edit.replacement)")
            label.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
            label.lineBreakMode = .byTruncatingMiddle
            let apply = NSButton(title: "Apply", target: self, action: #selector(applyOne(_:)))
            apply.tag = index
            apply.bezelStyle = .rounded
            apply.controlSize = .small
            row.addArrangedSubview(label)
            row.addArrangedSubview(apply)
            suggestionsStack.addArrangedSubview(row)
        }
    }

    private func clearSuggestions() {
        currentEdits = []
        suggestionsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
    }

    @objc private func applyOne(_ sender: NSButton) {
        let index = sender.tag
        guard currentEdits.indices.contains(index) else { return }
        applyEdit(currentEdits[index])
        currentEdits.remove(at: index)
        renderSuggestions()
    }

    @objc private func applyAllTapped() {
        let edits = currentEdits
        for edit in edits { applyEdit(edit) }
        clearSuggestions()
        setStatus("Applied \(edits.count) edit(s).")
    }

    /// Apply one anchored edit to the editor text, re-validating that the
    /// anchor is still present (the user may have typed since the check).
    private func applyEdit(_ edit: AnchoredEdit) {
        let text = textView.string
        let (spans, _) = anchorEdits([edit], in: text)
        guard let span = spans.first, let applied = applyEdits([span], to: text) else {
            setStatus("Couldn't apply \"\(edit.original)\" — text changed since check.")
            return
        }
        // Preserve undo: NSTextView setString via insertText path.
        textView.selectAll(nil)
        textView.insertText(applied, replacementRange: NSRange(location: 0, length: (text as NSString).length))
        PolisherSettings.shared.incrementStat("statApplies")
    }

    // MARK: Rewrite

    @objc private func rewriteTapped() {
        let text = textView.string
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let idx = rewritePopup.indexOfSelectedItem
        guard Self.rewritePresets.indices.contains(idx) else { return }
        setStatus("Rewriting (\(Self.rewritePresets[idx].name))…")
        checkTask = Task { [weak self] in
            guard let self else { return }
            do {
                let engine = makeWritingEngine()
                let result = try await engine.rewrite(text: text, instruction: Self.rewritePresets[idx].instruction)
                let resultText = result
                await MainActor.run { [self] in
                    self.textView.selectAll(nil)
                    self.textView.insertText(resultText, replacementRange: NSRange(location: 0, length: (text as NSString).length))
                    self.clearSuggestions()
                    self.setStatus("Rewritten. Undo with ⌘Z if you don't like it.")
                }
            } catch {
                await MainActor.run { [self] in self.setStatus("Rewrite failed: \(error.localizedDescription)") }
            }
        }
    }

    // MARK: Copy / paste back

    @objc private func copyTapped() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(textView.string, forType: .string)
        setStatus("Copied to clipboard.")
    }

    @objc private func pasteBackTapped() {
        let text = textView.string
        guard targetPID != 0, let app = NSRunningApplication(processIdentifier: targetPID) else {
            copyTapped()
            setStatus("No target app remembered — copied instead.")
            return
        }
        let pasteboard = NSPasteboard.general
        let saved = pasteboard.string(forType: .string)
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        app.activate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            let source = CGEventSource(stateID: .hidSystemState)
            let down = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: true) // 'v'
            let up = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: false)
            down?.flags = .maskCommand
            up?.flags = .maskCommand
            down?.post(tap: .cghidEventTap)
            up?.post(tap: .cghidEventTap)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                pasteboard.clearContents()
                if let saved { pasteboard.setString(saved, forType: .string) }
            }
        }
        setStatus("Pasted back to \(app.localizedName ?? "previous app").")
    }

    private func setStatus(_ text: String) {
        statusLabel.stringValue = text
    }
}
