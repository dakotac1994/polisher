import AppKit
import ApplicationServices
import PolisherCore

/// Milestone 3 — Inline suggestions (v0.4).
///
/// When enabled, typing pauses are followed by a debounced check of the
/// paragraph around the caret: the engine's anchored edits become wavy
/// underlines drawn at the AX bounds for each range, and ⌘⇧J (or the menu)
/// opens a suggestion card with per-edit Apply. Applying reuses the M2
/// write path (live re-validation, read-back verify). Underlines are
/// cosmetic and click-through; the card is the interactive surface.
final class InlineSuggestionController: NSObject {
    private let probe: AXProbeEngine
    private let logger: ProbeLogger
    private let hud = HUDPanel()

    private var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: "inlineEnabled") }
        set { UserDefaults.standard.set(newValue, forKey: "inlineEnabled") }
    }

    private var debounceWork: DispatchWorkItem?
    private var checkGeneration = 0
    private var lastCheckedParagraph: String?

    private struct InlineSuggestion {
        let range: ProbeRange          // full-text range
        let original: String
        let replacement: String
        let cocoaRect: NSRect?         // underline frame, Cocoa coords
    }
    private var suggestions: [InlineSuggestion] = []
    private var underlineWindows: [NSWindow] = []
    private var checkedValue: String = ""
    private var checkedParagraph: String = ""
    /// The paragraph text the currently-drawn underlines belong to.
    /// Underlines are only cleared when the paragraph actually changes —
    /// a re-check that finds nothing in a *different* paragraph must not
    /// wipe the markers for the paragraph they came from.
    private var underlinesParagraph: String?

    private var cardPanel: NSPanel?

    init(probe: AXProbeEngine, logger: ProbeLogger) {
        self.probe = probe
        self.logger = logger
        super.init()
        logger.log("Inline controller ready (enabled=\(enabled))")
        probe.addTextDidChangeHandler { [weak self] in self?.textDidChange() }
        probe.addFocusDidChangeHandler { [weak self] in self?.clearOverlays(reason: "focus changed") }
        probe.addGeometryDidChangeHandler { [weak self] in self?.clearOverlays(reason: "window geometry changed") }
    }

    var isEnabled: Bool { enabled }

    func toggle() {
        setEnabled(!enabled)
    }

    func setEnabled(_ on: Bool) {
        enabled = on
        if !on { clearAll() }
        logger.log("Inline suggestions \(on ? "ENABLED" : "disabled")")

        if on {
            // Warm up the embedded model (M6: in-process, no server).
            if PolisherSettings.shared.engineKind == .local {
                Task {
                    do {
                        let path = try await LlamaEngine.shared.ensureLoaded()
                        DispatchQueue.main.async { [weak self] in
                            self?.logger.log("Inline: pre-warmed embedded model (\(path))")
                        }
                    } catch {
                        DispatchQueue.main.async { [weak self] in
                            self?.logger.log("Inline: embedded model not loaded: \(error.localizedDescription)")
                        }
                    }
                }
            }
        }
    }

    // MARK: - Trigger

    private func textDidChange() {
        guard enabled, AXIsProcessTrusted() else { return }
        debounceWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.runCheck() }
        debounceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    // MARK: - Check

    private func runCheck() {
        guard enabled else { return }
        checkGeneration += 1
        let generation = checkGeneration

        Task { [weak self] in
            guard let self else { return }
            let context = await MainActor.run { self.probe.captureTextContext() }
            guard let context else { return }

            let caret = context.range.location
            let paraRange = paragraphRange(in: context.value, caretLocation: caret)
            let paraChars = Array(context.value)
            let paragraph = String(paraChars[paraRange.location..<(paraRange.location + paraRange.length)])
            guard !paragraph.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            if paragraph == self.lastCheckedParagraph {
                self.logger.log("Inline: paragraph unchanged since last check, skipping")
                return
            }

            let settings = PolisherSettings.shared
            let engine = makeWritingEngine()
            let instruction = await MainActor.run {
                settings.effectiveInstruction(forBundleID: self.probe.watchedBundleID)
            }
            let anchored: [AnchoredEdit]
            do {
                settings.incrementStat("statChecks")
                anchored = try await engine.check(text: paragraph, customInstruction: instruction)
            } catch {
                await MainActor.run { self.logger.log("Inline check failed: \(error.localizedDescription)") }
                return
            }

            let (candidates, dropped) = anchorCandidateEdits(anchored, in: paragraph)
            let safe = safeEditSubset(candidates, in: paragraph)
            if !dropped.isEmpty {
                await MainActor.run { self.logger.log("Inline: dropped anchors: \(dropped)") }
            }
            guard !safe.isEmpty else {
                await MainActor.run {
                    self.lastCheckedParagraph = paragraph
                    if self.underlinesParagraph != paragraph {
                        self.clearOverlays(reason: "re-check found no suggestions")
                        self.suggestions = []
                    } else {
                        self.logger.log("Inline: re-check clean, keeping existing underlines")
                    }
                }
                return
            }

            // Map paragraph-relative spans to full-text ranges and resolve
            // screen rects, all on the main thread (AppKit/AX).
            await MainActor.run { [weak self] in
                guard let self else { return }
                guard generation == self.checkGeneration else { return }
                var items: [InlineSuggestion] = []
                for span in safe {
                    let fullLocation = paraRange.location + span.range.location
                    let fullRange = ProbeRange(location: fullLocation, length: span.range.length)
                    let original = String(paraChars[fullLocation..<(fullLocation + span.range.length)])
                    var cocoa: NSRect? = nil
                    if let axRect = self.probe.boundsForRange(fullRange, in: context.element),
                       let screenHeight = NSScreen.screens.first?.frame.height {
                        let flipped = axRect.flippedForAppKit(primaryDisplayHeight: screenHeight)
                        cocoa = NSRect(
                            x: flipped.x, y: flipped.y - 2,
                            width: flipped.width, height: 5)
                    }
                    items.append(InlineSuggestion(
                        range: fullRange, original: original,
                        replacement: span.replacement, cocoaRect: cocoa))
                }
                self.lastCheckedParagraph = paragraph
                self.checkedValue = context.value
                self.checkedParagraph = paragraph
                self.suggestions = items
                self.underlinesParagraph = paragraph
                self.drawUnderlines(reason: "new suggestions")
                let withBounds = items.filter { $0.cocoaRect != nil }.count
                self.logger.log("Inline: \(items.count) suggestion(s) in current paragraph (\(withBounds) with bounds)")
                self.hud.show("\(items.count) suggestion\(items.count == 1 ? "" : "s") — ⌘⇧J to review", seconds: 2.5)
            }
        }
    }

    // MARK: - Underlines

    private func drawUnderlines(reason: String = "redraw") {
        clearOverlays(reason: reason)
        for item in suggestions {
            guard let frame = item.cocoaRect else { continue }
            let window = NSWindow(
                contentRect: frame,
                styleMask: .borderless, backing: .buffered, defer: false)
            window.backgroundColor = .clear
            window.isOpaque = false
            window.ignoresMouseEvents = true
            window.level = .floating
            window.collectionBehavior = [.canJoinAllSpaces]
            window.contentView = SquiggleView(frame: NSRect(origin: .zero, size: frame.size))
            window.orderFrontRegardless()
            underlineWindows.append(window)
        }
    }

    private func clearOverlays(reason: String) {
        if !underlineWindows.isEmpty {
            logger.log("Inline: clearing \(underlineWindows.count) underline(s) (\(reason))")
        }
        for window in underlineWindows { window.orderOut(nil) }
        underlineWindows = []
    }

    private func clearAll() {
        debounceWork?.cancel()
        clearOverlays(reason: "inline disabled")
        suggestions = []
        underlinesParagraph = nil
        cardPanel?.orderOut(nil)
        cardPanel = nil
        lastCheckedParagraph = nil
    }

    // MARK: - Suggestion card

    func showCard() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if self.suggestions.isEmpty {
                self.logger.log("Inline card: no suggestions right now")
                return
            }
            self.buildCard()
        }
    }

    private func buildCard() {
        cardPanel?.orderOut(nil)
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: CGFloat(60 + suggestions.count * 46)),
            styleMask: [.titled, .closable, .nonactivatingPanel, .utilityWindow],
            backing: .buffered, defer: false)
        panel.title = "Polisher — Suggestions"
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces]

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)

        for (index, item) in suggestions.enumerated() {
            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = 8
            row.alignment = .centerY

            let label = NSTextField(labelWithString: "\(item.original) → \(item.replacement)")
            label.font = NSFont.systemFont(ofSize: 12)
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            row.addArrangedSubview(label)

            let apply = NSButton(title: "Apply", target: self, action: #selector(applySuggestion(_:)))
            apply.tag = index
            apply.bezelStyle = .rounded
            row.addArrangedSubview(apply)

            let why = NSButton(title: "Why?", target: self, action: #selector(explainSuggestion(_:)))
            why.tag = index
            why.bezelStyle = .rounded
            row.addArrangedSubview(why)

            stack.addArrangedSubview(row)
        }

        let bottom = NSStackView()
        bottom.orientation = .horizontal
        bottom.spacing = 8
        let applyAll = NSButton(title: "Apply All", target: self, action: #selector(applyAllSuggestions))
        applyAll.bezelStyle = .rounded
        let dismiss = NSButton(title: "Dismiss", target: self, action: #selector(dismissCard))
        dismiss.bezelStyle = .rounded
        bottom.addArrangedSubview(applyAll)
        bottom.addArrangedSubview(dismiss)
        stack.addArrangedSubview(bottom)

        panel.contentView?.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: panel.contentView!.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: panel.contentView!.trailingAnchor),
            stack.topAnchor.constraint(equalTo: panel.contentView!.topAnchor),
            stack.bottomAnchor.constraint(equalTo: panel.contentView!.bottomAnchor),
        ])

        // Anchor near the first suggestion when we know where it is.
        if let first = suggestions.first?.cocoaRect, let screen = NSScreen.main {
            let frame = screen.visibleFrame
            let x = min(max(first.minX, frame.minX + 8), frame.maxX - 400)
            let y = min(max(first.minY - panel.frame.height - 8, frame.minY + 8), frame.maxY - panel.frame.height - 8)
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        } else {
            panel.center()
        }
        panel.orderFrontRegardless()
        cardPanel = panel
    }

    /// Serializes applies: each apply waits for the previous one to
    /// finish, so Apply All lands every write instead of the second one
    /// failing its liveness check against the first one's write.
    private var applyChain: Task<Void, Never>?

    private func enqueueApply(at index: Int) {
        let previous = applyChain
        applyChain = Task { [weak self] in
            _ = await previous?.value
            guard let self else { return }
            await self.performApply(at: index)
        }
    }

    @objc private func applySuggestion(_ sender: NSButton) {
        enqueueApply(at: sender.tag)
    }

    @objc private func applyAllSuggestions() {
        // Back-to-front so earlier offsets stay valid; enqueued in order
        // so each apply's fresh re-capture sees the previous write.
        for index in suggestions.indices.reversed() {
            enqueueApply(at: index)
        }
    }

    @objc private func dismissCard() {
        PolisherSettings.shared.incrementStat("statDismisses", by: suggestions.count)
        cardPanel?.orderOut(nil)
        cardPanel = nil
    }

    @objc private func explainSuggestion(_ sender: NSButton) {
        let index = sender.tag
        guard suggestions.indices.contains(index) else { return }
        let item = suggestions[index]
        let paragraph = checkedParagraph
        Task { [weak self] in
            guard let self else { return }
            do {
                let text = try await makeWritingEngine().explain(
                    original: item.original, replacement: item.replacement, context: paragraph)
                await MainActor.run { self.showExplanation(text, for: item) }
            } catch {
                await MainActor.run {
                    self.logger.log("Inline: explain failed: \(error.localizedDescription)")
                    self.hud.show("Couldn't explain that one — \(error.localizedDescription)", seconds: 3)
                }
            }
        }
    }

    private func showExplanation(_ text: String, for item: InlineSuggestion) {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 150),
            styleMask: [.titled, .closable, .nonactivatingPanel, .utilityWindow],
            backing: .buffered, defer: false)
        panel.title = "Why this fix"
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces]
        let label = NSTextField(wrappingLabelWithString: "\"\(item.original)\" → \"\(item.replacement)\"\n\n\(text)")
        label.font = NSFont.systemFont(ofSize: 12)
        label.isEditable = false
        let stack = NSStackView(views: [label])
        stack.orientation = .vertical
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14)
        stack.translatesAutoresizingMaskIntoConstraints = false
        panel.contentView?.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: panel.contentView!.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: panel.contentView!.trailingAnchor),
            stack.topAnchor.constraint(equalTo: panel.contentView!.topAnchor),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: panel.contentView!.bottomAnchor),
        ])
        if let card = cardPanel {
            var origin = card.frame.origin
            origin.x += card.frame.width + 8
            panel.setFrameOrigin(origin)
        } else {
            panel.center()
        }
        panel.orderFrontRegardless()
    }

    private func performApply(at index: Int) async {
        // Re-resolve the item at execution time: earlier applies in the
        // chain may have removed rows already.
        guard suggestions.indices.contains(index) else { return }
        let item = suggestions[index]
        logger.log("Inline: applying \"\(preview(item.original, maxCharacters: 40))\" → \"\(preview(item.replacement, maxCharacters: 40))\"")
        // Re-capture at write time (M2 rule: never apply blind).
        let fresh = await MainActor.run { self.probe.captureTextContext() }
        guard let fresh, fresh.value == self.checkedValue else {
            await MainActor.run { self.logger.log("Inline: apply aborted — text changed since check") }
            return
        }
        let ok = await MainActor.run {
            self.probe.replaceRange(context: fresh, range: item.range, replacement: item.replacement)
        }
        await MainActor.run {
            if ok {
                // Remove by range identity, not the original index:
                // earlier applies in the chain shift indices.
                if let i = self.suggestions.firstIndex(where: { $0.range == item.range }) {
                    self.suggestions.remove(at: i)
                }
                // Advance the baseline the next apply in the chain
                // re-validates against — the write was verified, so the
                // live value now holds the replacement here.
                let nsFresh = fresh.value as NSString
                self.checkedValue = nsFresh.replacingCharacters(
                    in: NSRange(location: item.range.location, length: item.range.length),
                    with: item.replacement)
                self.lastCheckedParagraph = nil   // force a re-check of the new text
                self.drawUnderlines()
                self.buildCard()                  // refresh the rows
                PolisherSettings.shared.incrementStat("statApplies")
                self.logger.log("Inline: applied ✓")
            } else {
                self.logger.log("Inline: apply FAILED — text changed or app refused the write")
            }
        }
    }
}

/// Wavy underline view for inline suggestions. Click-through; the card
/// (⌘⇧J) is the interactive surface.
private final class SquiggleView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let color = NSColor.systemOrange
        color.set()
        let path = NSBezierPath()
        let amplitude: CGFloat = 1.6
        let wavelength: CGFloat = 7
        let y = bounds.height / 2
        path.move(to: NSPoint(x: 0, y: y))
        var x: CGFloat = 0
        while x < bounds.width {
            let next = min(x + wavelength / 2, bounds.width)
            let midY = (Int(x / wavelength) % 2 == 0) ? y - amplitude : y + amplitude
            path.line(to: NSPoint(x: next, y: midY))
            x = next
        }
        path.lineWidth = 1.4
        path.stroke()
    }
}
