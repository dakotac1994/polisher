import AppKit
import ApplicationServices
import PolisherCore

/// Milestone 2 — Fix in Place (⌘⇧F).
///
/// Flow: capture the selection in the frontmost app (AX, clipboard
/// fallback) → run the writing engine → re-validate the live text →
/// write the corrected selection back (AX selected-text set, whole-value
/// rewrite fallback, or clipboard paste as last resort) → verify.
/// Anything that fails validation writes NOTHING and says so in the HUD.
final class FixInPlaceController {
    private let probe: AXProbeEngine
    private let logger: ProbeLogger
    private let hud = HUDPanel()
    private var running = false

    init(probe: AXProbeEngine, logger: ProbeLogger) {
        self.probe = probe
        self.logger = logger
    }

    func run(targetPID: pid_t) {
        guard !running else { return }
        guard AXIsProcessTrusted() else {
            hud.show("Polisher needs Accessibility permission (menu: Request Accessibility Permission…)", seconds: 4)
            return
        }

        // AX path: full selection context available for a verified write.
        if let context = probe.captureSelectionContext() {
            logger.log("FixInPlace: captured \(context.text.count) chars via AX")
            start(text: context.text, targetPID: targetPID) { [weak self] corrected in
                guard let self else { return false }
                return await self.applyAX(context: context, corrected: corrected, targetPID: targetPID)
            }
            return
        }

        // Clipboard path: capture via Cmd+C; apply by pasting over the
        // still-active selection in the target app.
        probe.captureSelectionViaClipboard { [weak self] copied in
            guard let self else { return }
            guard let copied, !copied.isEmpty else {
                self.hud.show("Select some text first, then ⌘⇧F", seconds: 3)
                return
            }
            self.logger.log("FixInPlace: captured \(copied.count) chars via clipboard")
            let controller = self
            controller.start(text: copied, targetPID: targetPID) { corrected in
                await MainActor.run { controller.pasteOver(corrected: corrected, targetPID: targetPID) }
            }
        }
    }

    private func start(text: String, targetPID: pid_t, apply: @escaping (String) async -> Bool) {
        running = true
        hud.show("Polisher: checking…")
        let settings = PolisherSettings.shared

        Task { [weak self] in
            guard let self else { return }

            // Make sure the local Gemma server is up when we're pointed
            // at the default :8080 endpoint (zero-download discovery).
            let engine = makeWritingEngine()
            if settings.engineKind == .http,
               settings.httpBaseURL.contains("localhost:8080") {
                await MainActor.run { self.hud.show("Polisher: starting local Gemma…") }
                switch await LocalGemmaServer.ensureRunning() {
                case .noModelFound:
                    await MainActor.run {
                        self.hud.show("No local Gemma found — start Ollama/llama-server or check Settings", seconds: 4)
                        self.running = false
                    }
                    return
                case .noLlamaServer:
                    await MainActor.run {
                        self.hud.show("llama-server not installed (brew install llama.cpp)", seconds: 4)
                        self.running = false
                    }
                    return
                case .failed(let message):
                    await MainActor.run {
                        self.hud.show("Local model failed to start: \(message)", seconds: 4)
                        self.running = false
                    }
                    return
                case .alreadyRunning, .started:
                    await MainActor.run { self.hud.show("Polisher: checking…") }
                }
            }

            do {
                // Check paragraph by paragraph (small-model context budget),
                // anchoring every edit against the full selection text.
                let bundleID = NSRunningApplication(processIdentifier: targetPID)?.bundleIdentifier
                let instruction = settings.effectiveInstruction(forBundleID: bundleID)
                self.logger.log("FixInPlace: effective instruction for \(bundleID ?? "unknown app"): \(instruction.isEmpty ? "(none)" : instruction)")
                settings.incrementStat("statChecks")
                var allEdits: [AnchoredEdit] = []
                let paragraphs = text.components(separatedBy: "\n\n")
                for paragraph in paragraphs where !paragraph.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let edits = try await engine.check(text: paragraph, customInstruction: instruction)
                    allEdits.append(contentsOf: edits)
                }

                // Small local models sometimes miss the exact verb-form
                // family in the reported regression ("must goes",
                // "to eats") while correctly leaving clean text alone.
                // Only run a focused second pass when that cheap pattern
                // is present, so ordinary clean text is not re-litigated.
                if allEdits.isEmpty, shouldRunVerbFormSecondPass(text) {
                    self.logger.log("FixInPlace: first pass empty; running focused verb-form second pass")
                    let retryInstruction = [
                        instruction,
                        "Second pass: check every verb for subject-verb agreement. After must/can/should/will and after 'to', use the base verb form. Return only clear grammar errors.",
                    ].filter { !$0.isEmpty }.joined(separator: "\n")
                    for paragraph in paragraphs where !paragraph.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        let edits = try await engine.check(text: paragraph, customInstruction: retryInstruction)
                        allEdits.append(contentsOf: edits)
                    }
                }

                let (candidateSpans, dropped) = anchorCandidateEdits(allEdits, in: text)
                if !dropped.isEmpty {
                    self.logger.log("FixInPlace: dropped anchors: \(dropped)")
                }
                let nothingFound = allEdits.isEmpty
                guard !candidateSpans.isEmpty else {
                    await MainActor.run {
                        self.hud.show(nothingFound ? "No issues found ✓" : "Couldn't apply fixes safely — no changes made", seconds: 3)
                        self.running = false
                    }
                    return
                }

                // If the model mixed small, safe corrections with one
                // over-broad or overlapping edit, apply the safe subset
                // instead of discarding the whole batch.
                let spans = safeEditSubset(candidateSpans, in: text)
                guard !spans.isEmpty, let corrected = applyEdits(spans, to: text) else {
                    await MainActor.run {
                        self.hud.show("Fixes looked unsafe (too much change) — no changes made", seconds: 4)
                        self.running = false
                    }
                    return
                }
                let skippedCount = candidateSpans.count - spans.count
                if skippedCount > 0 {
                    self.logger.log("FixInPlace: skipped \(skippedCount) unsafe/overlapping edit(s); applying \(spans.count)")
                }

                let fixCount = spans.count
                let appliedMessage = skippedCount > 0
                    ? "Applied \(fixCount) fix\(fixCount == 1 ? "" : "es") ✓ (\(skippedCount) skipped)"
                    : "Applied \(fixCount) fix\(fixCount == 1 ? "" : "es") ✓"
                let ok = await apply(corrected)
                if ok { settings.incrementStat("statApplies", by: fixCount) }
                await MainActor.run {
                    self.hud.show(ok ? appliedMessage : "Couldn't apply — text changed or app refused the write", seconds: 3.5)
                    self.running = false
                }
            } catch {
                self.logger.log("FixInPlace: check failed: \(error)")
                await MainActor.run {
                    self.hud.show("Check failed: \(error.localizedDescription)", seconds: 4)
                    self.running = false
                }
            }
        }
    }

    /// Cheap trigger for the focused second pass: modal/to + an
    /// s-ending verb ("must goes", "to eats"), or a plural/first-person
    /// pronoun + an s-ending verb ("they goes", "I goes"). Clean text
    /// such as "I must go" does not trigger it.
    private func shouldRunVerbFormSecondPass(_ text: String) -> Bool {
        let words = text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        guard words.count > 1 else { return false }
        let modals: Set<String> = ["must", "can", "could", "should", "would", "will", "shall", "may", "might", "to"]
        let pluralSubjects: Set<String> = ["i", "you", "we", "they"]
        for i in 0..<(words.count - 1) {
            let next = words[i + 1]
            guard next.count > 2, next.hasSuffix("s") else { continue }
            if modals.contains(words[i]) || pluralSubjects.contains(words[i]) {
                return true
            }
        }
        return false
    }

    /// AX-path apply, async by design: writing reliably is a sequence
    /// (bring the target app forward → let activation settle → capture a
    /// FRESH selection context → write → verify), and the old synchronous
    /// version raced every one of those steps, which is why the same
    /// correction intermittently failed with "app refused the write"
    /// and intermittently succeeded. The context captured before the
    /// model ran is only used to confirm the selection text is unchanged.
    private func applyAX(context: AXProbeEngine.SelectionContext, corrected: String, targetPID: pid_t) async -> Bool {
        await MainActor.run {
            if let app = NSRunningApplication(processIdentifier: targetPID) {
                app.activate()
            }
        }
        try? await Task.sleep(nanoseconds: 200_000_000)

        let fresh = await MainActor.run { self.probe.captureSelectionContext() }
        guard let fresh, fresh.text == context.text else {
            logger.log("FixInPlace apply: fresh selection capture failed or selection text changed")
            return false
        }

        let ok = await MainActor.run { self.probe.replaceSelection(context: fresh, corrected: corrected) }
        if ok {
            logger.log("FixInPlace apply: AX write succeeded")
            return true
        }
        logger.log("FixInPlace apply: AX write refused — paste fallback with verification")
        return await pasteOverAndVerify(corrected: corrected, targetPID: targetPID, context: fresh)
    }

    /// Paste fallback for AX-refusing apps, with read-back verification:
    /// the HUD only claims success when the field actually holds the
    /// corrected text afterwards (or the pasted text is still selected).
    private func pasteOverAndVerify(corrected: String, targetPID: pid_t, context: AXProbeEngine.SelectionContext) async -> Bool {
        let expected = (context.value as NSString).replacingCharacters(
            in: NSRange(location: context.range.location, length: context.range.length),
            with: corrected)

        let savedClipboard: String? = await MainActor.run {
            let pasteboard = NSPasteboard.general
            let saved = pasteboard.string(forType: .string)
            pasteboard.clearContents()
            pasteboard.setString(corrected, forType: .string)
            if let app = NSRunningApplication(processIdentifier: targetPID) {
                app.activate()
            }
            return saved
        }
        try? await Task.sleep(nanoseconds: 200_000_000)

        await MainActor.run {
            let source = CGEventSource(stateID: .hidSystemState)
            let down = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: true) // 'v'
            let up = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: false)
            down?.flags = .maskCommand
            up?.flags = .maskCommand
            down?.post(tap: .cghidEventTap)
            up?.post(tap: .cghidEventTap)
        }
        try? await Task.sleep(nanoseconds: 600_000_000)

        let verified = await MainActor.run {
            self.probe.currentValue(for: context) == expected || self.probe.selectedTextViaAX() == corrected
        }
        await MainActor.run {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            if let savedClipboard { pasteboard.setString(savedClipboard, forType: .string) }
        }
        if !verified {
            logger.log("FixInPlace apply: paste fallback could not be verified")
        }
        return verified
    }

    /// Clipboard-path apply: put the corrected text on the pasteboard,
    /// reactivate the target app, paste over its selection, restore the
    /// user's previous clipboard shortly after.
    private func pasteOver(corrected: String, targetPID: pid_t) -> Bool {
        let pasteboard = NSPasteboard.general
        let saved = pasteboard.string(forType: .string)
        pasteboard.clearContents()
        pasteboard.setString(corrected, forType: .string)

        if let app = NSRunningApplication(processIdentifier: targetPID) {
            app.activate()
        }
        let source = CGEventSource(stateID: .hidSystemState)
        let down = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: true) // 'v'
        let up = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            down?.post(tap: .cghidEventTap)
            up?.post(tap: .cghidEventTap)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            pasteboard.clearContents()
            if let saved { pasteboard.setString(saved, forType: .string) }
        }
        return true
    }
}

/// Minimal non-activating status pill, top-center of the main screen.
final class HUDPanel {
    private var panel: NSPanel?
    private var hideWork: DispatchWorkItem?

    func show(_ message: String, seconds: TimeInterval = 2.5) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.hideWork?.cancel()

            let label = NSTextField(labelWithString: message)
            label.font = NSFont.systemFont(ofSize: 13, weight: .medium)
            label.textColor = .white
            label.alignment = .center

            let padding: CGFloat = 14
            label.sizeToFit()
            let size = NSSize(width: label.frame.width + padding * 2, height: 34)

            let panel = self.panel ?? self.makePanel()
            self.panel = panel
            panel.contentView?.subviews.forEach { $0.removeFromSuperview() }
            label.frame = NSRect(x: padding, y: 7, width: label.frame.width, height: 20)
            panel.contentView?.addSubview(label)

            if let screen = NSScreen.main {
                let frame = screen.visibleFrame
                panel.setFrame(NSRect(
                    x: frame.midX - size.width / 2,
                    y: frame.maxY - size.height - 12,
                    width: size.width, height: size.height
                ), display: true)
            }
            panel.orderFrontRegardless()

            let work = DispatchWorkItem { [weak panel] in panel?.orderOut(nil) }
            self.hideWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
        }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 240, height: 34),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        panel.level = .floating
        panel.backgroundColor = NSColor.black.withAlphaComponent(0.82)
        panel.hasShadow = true
        panel.isOpaque = false
        panel.contentView?.wantsLayer = true
        panel.contentView?.layer?.cornerRadius = 9
        panel.collectionBehavior = [.canJoinAllSpaces]
        return panel
    }
}
