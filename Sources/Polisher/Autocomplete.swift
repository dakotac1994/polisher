import AppKit
import ApplicationServices
import PolisherCore

/// Autocomplete (M5): ghost-text continuation as you type, Tab to accept.
/// Watches typing, asks the engine to continue the text before the caret,
/// and shows the continuation as click-through gray ghost text at the
/// caret. A CGEvent tap catches Tab (accept) and Escape (dismiss) only
/// while a suggestion is visible and the watched app is frontmost;
/// otherwise keys pass through untouched.
///
/// Independent toggle from inline suggestions; off by default.
final class AutocompleteController: NSObject {
    private let probe: AXProbeEngine
    private let logger: ProbeLogger
    private let hud = HUDPanel()

    private var debounceWorkItem: DispatchWorkItem?
    private var checkGeneration = 0

    private var ghostPanel: NSPanel?
    private var ghostText: String = ""
    /// Full text the suggestion was computed against (liveness check).
    private var ghostBaseline: String = ""
    /// Caret location the suggestion was computed for.
    private var ghostCaret: Int = 0

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    private var settings: PolisherSettings { PolisherSettings.shared }
    private var enabled: Bool { settings.autocompleteEnabled }

    init(probe: AXProbeEngine, logger: ProbeLogger) {
        self.probe = probe
        self.logger = logger
        super.init()
        logger.log("Autocomplete controller ready (enabled=\(enabled))")
        probe.addTextDidChangeHandler { [weak self] in self?.textDidChange() }
        probe.addFocusDidChangeHandler { [weak self] in self?.hideGhost(reason: "focus changed") }
        probe.addGeometryDidChangeHandler { [weak self] in self?.hideGhost(reason: "window geometry changed") }
        startEventTap()
        // Pre-warm the model server so the first completion isn't cold:
        // otherwise the first Tab lands before the ghost appears and goes
        // through as a literal tab (seen 2026-10-06).
        if enabled,
           settings.engineKind == .http,
           settings.httpBaseURL.contains("localhost:8080") {
            Task { [weak self] in
                let result = await LocalGemmaServer.ensureRunning()
                await MainActor.run { [weak self] in
                    self?.logger.log("Autocomplete: pre-warmed local Gemma (\(result))")
                }
            }
        }
    }

    // MARK: - Trigger

    private func textDidChange() {
        hideGhost(reason: "text changed")
        guard enabled else { return }
        // Keep the Tab-intercept tap fresh: macOS can disable event taps
        // behind our back, and a disabled tap means Tab goes through as a
        // literal tab even with a ghost showing (seen 2026-10-06).
        ensureTapEnabled()
        debounceWorkItem?.cancel()
        checkGeneration += 1
        let generation = checkGeneration
        let item = DispatchWorkItem { [weak self] in
            guard let self, generation == self.checkGeneration else { return }
            self.requestCompletion(generation: generation)
        }
        debounceWorkItem = item
        // Slightly quicker than the inline check: completions must feel live.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: item)
    }

    private func requestCompletion(generation: Int) {
        logger.log("Autocomplete: requesting completion")
        Task { [weak self] in
            guard let self else { return }
            let context = await MainActor.run { self.probe.captureTextContext() }
            guard let context else { return }
            let caret = context.range.location
            // Need something to continue from; take up to 300 chars of prefix.
            guard caret > 0 else { return }
            let chars = Array(context.value)
            let prefixStart = max(0, caret - 300)
            let prefix = String(chars[prefixStart..<caret])
            guard !prefix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

            // Disabled for this app?
            let bundleID = await MainActor.run { self.probe.watchedBundleID }
            if let id = bundleID, self.settings.autocompleteDisabledApps.contains(id) { return }

            // Make sure the local model is up (same as FixInPlace/inline):
            // without this, chat() just fails against a dead port.
            if self.settings.engineKind == .http,
               self.settings.httpBaseURL.contains("localhost:8080") {
                let result = await LocalGemmaServer.ensureRunning()
                await MainActor.run { self.logger.log("Autocomplete: local Gemma \(result)") }
            }

            await MainActor.run { self.logger.log("Autocomplete: completing at caret \(caret), prefix \(prefix.count) chars") }
            let engine = makeWritingEngine()
            let completion: String
            do {
                completion = try await engine.complete(prefix: prefix)
            } catch {
                await MainActor.run { self.logger.log("Autocomplete: engine error: \(error.localizedDescription)") }
                return
            }
            if completion.isEmpty {
                await MainActor.run { self.logger.log("Autocomplete: empty completion (gen \(generation)), no ghost") }
                return
            }
            guard generation == self.checkGeneration else {
                await MainActor.run { self.logger.log("Autocomplete: dropped stale generation \(generation) (now \(self.checkGeneration))") }
                return
            }
            await MainActor.run {
                self.showGhost(completion, baseline: context.value, caret: caret, context: context)
            }
        }
    }

    // MARK: - Ghost overlay

    private func caretRect(context: AXProbeEngine.TextContext, caret: Int) -> NSRect? {
        // Zero-length ranges are unreliable in AX; use the char before
        // the caret and take its right edge.
        guard caret > 0 else { return nil }
        let range = ProbeRange(location: caret - 1, length: 1)
        guard let axRect = probe.boundsForRange(range, in: context.element),
              let screenHeight = NSScreen.screens.first?.frame.height else { return nil }
        let flippedY = screenHeight - axRect.y - axRect.height
        return NSRect(x: axRect.x + axRect.width, y: flippedY - 2,
                      width: 400, height: axRect.height + 4)
    }

    private func showGhost(_ text: String, baseline: String, caret: Int, context: AXProbeEngine.TextContext) {
        guard let frame = caretRect(context: context, caret: caret) else {
            logger.log("Autocomplete: no caret bounds, skipping ghost")
            return
        }
        hideGhost(reason: "replaced")
        ghostText = text
        ghostBaseline = baseline
        ghostCaret = caret

        let panel = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary]

        let label = NSTextField(labelWithString: text)
        label.font = NSFont.systemFont(ofSize: 13)
        label.textColor = NSColor.tertiaryLabelColor
        label.backgroundColor = .clear
        label.isBordered = false
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        panel.contentView?.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: panel.contentView!.leadingAnchor),
            label.trailingAnchor.constraint(equalTo: panel.contentView!.trailingAnchor),
            label.centerYAnchor.constraint(equalTo: panel.contentView!.centerYAnchor),
        ])
        panel.orderFrontRegardless()
        ghostPanel = panel
        ensureTapEnabled()
        logger.log("Autocomplete: ghost shown (\(text.count) chars)")
    }

    private func hideGhost(reason: String) {
        guard ghostPanel != nil else { return }
        ghostPanel?.orderOut(nil)
        ghostPanel = nil
        ghostText = ""
        logger.log("Autocomplete: ghost hidden (\(reason))")
    }

    private var hasSuggestion: Bool { ghostPanel != nil && !ghostText.isEmpty }

    // MARK: - Tab / Escape interception

    private func startEventTap() {
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { proxy, type, event, refcon in
                guard let refcon else { return Unmanaged.passRetained(event) }
                let controller = Unmanaged<AutocompleteController>.fromOpaque(refcon).takeUnretainedValue()
                return controller.handleKeyDown(proxy: proxy, event: event)
            },
            userInfo: refcon
        ) else {
            logger.log("Autocomplete: event tap creation failed (needs Accessibility)")
            return
        }
        eventTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        logger.log("Autocomplete: event tap installed")
    }

    private func ensureTapEnabled() {
        // The tap is created at launch, but that fails when Accessibility
        // isn't granted yet. Retry here — by the time a ghost is showing,
        // the user has had every chance to grant it (possibly followed by
        // a relaunch, which is the reliable route on macOS).
        if eventTap == nil {
            logger.log("Autocomplete: (re)creating event tap")
            startEventTap()
            return
        }
        guard let tap = eventTap else { return }
        if !CGEvent.tapIsEnabled(tap: tap) {
            CGEvent.tapEnable(tap: tap, enable: true)
        }
    }

    private func handleKeyDown(proxy: CGEventTapProxy, event: CGEvent) -> Unmanaged<CGEvent>? {
        let keycode = event.getIntegerValueField(.keyboardEventKeycode)
        guard hasSuggestion else { return Unmanaged.passRetained(event) }
        // Only intercept when the watched app is frontmost.
        let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        guard let watched = probe.watchedBundleID, frontmost == watched else {
            return Unmanaged.passRetained(event)
        }
        if keycode == 48 {  // Tab: accept
            acceptSuggestion()
            return nil
        }
        if keycode == 53 {  // Escape: dismiss
            hideGhost(reason: "escape")
            return Unmanaged.passRetained(event)
        }
        return Unmanaged.passRetained(event)
    }

    private func acceptSuggestion() {
        let text = ghostText
        let baseline = ghostBaseline
        let caret = ghostCaret
        hideGhost(reason: "accepted")
        guard !text.isEmpty else { return }
        // Fresh capture + liveness check, same rule as every other write.
        guard let context = probe.captureTextContext(),
              context.value == baseline else {
            logger.log("Autocomplete: accept aborted — text changed since suggestion")
            return
        }
        let inserted = (text.hasPrefix(" ") || baseline.hasSuffix(" ") || baseline.isEmpty)
            ? text : " " + text
        let ok = probe.replaceRange(
            context: context,
            range: ProbeRange(location: caret, length: 0),
            replacement: inserted)
        logger.log(ok ? "Autocomplete: accepted ✓" : "Autocomplete: accept FAILED — app refused the write")
        if ok { settings.incrementStat("statApplies") }
    }
}
