import AppKit
import ApplicationServices
import PolisherCore

/// Phase 0 Accessibility probe.
///
/// Watches the frontmost app with an AXObserver and, on demand, answers the
/// four questions the whole Polisher product depends on, per host app:
///   1. Can we READ the focused element's text and selection?
///   2. Can we get SCREEN BOUNDS for a text range (to draw underlines)?
///   3. Can we WRITE a replacement back without corrupting neighbours?
///   4. Which of these need the clipboard fallback instead?
///
/// Results are logged as ProbeResult JSON lines. See docs/test-checklist.md
/// for the manual per-app test script and docs/app-compat-matrix.md for
/// recording go / no-go per app.
final class AXProbeEngine {
    private let logger: ProbeLogger
    private let overlay = ProbeOverlay()

    private var observer: AXObserver?
    private var observedPID: pid_t = 0
    private var appElement: AXUIElement?
    private var debounceWorkItem: DispatchWorkItem?
    private var valueChangeCount = 0
    /// Bundle ID of the app currently being watched (for per-app
    /// instructions). Nil for Polisher itself / unknown.
    private(set) var watchedBundleID: String?
    /// Inline-suggestion hooks (M3). Called on the main queue.
    /// Multi-observer hooks: inline suggestions and autocomplete both
    /// subscribe (M5). Add via the add* methods, never assign directly.
    private var textDidChangeHandlers: [() -> Void] = []
    private var focusDidChangeHandlers: [() -> Void] = []
    private var geometryDidChangeHandlers: [() -> Void] = []

    func addTextDidChangeHandler(_ handler: @escaping () -> Void) {
        textDidChangeHandlers.append(handler)
    }
    func addFocusDidChangeHandler(_ handler: @escaping () -> Void) {
        focusDidChangeHandlers.append(handler)
    }
    func addGeometryDidChangeHandler(_ handler: @escaping () -> Void) {
        geometryDidChangeHandlers.append(handler)
    }

    init(logger: ProbeLogger) {
        self.logger = logger
    }

    // MARK: - Watching the frontmost app

    func watch(app: NSRunningApplication) {
        stopWatching()
        let pid = app.processIdentifier
        guard pid != ProcessInfo.processInfo.processIdentifier else { return }
        observedPID = pid
        let element = AXUIElementCreateApplication(pid)
        appElement = element
        watchedBundleID = app.bundleIdentifier

        logger.log("Watching \(app.localizedName ?? "?") [\(app.bundleIdentifier ?? "?")] pid=\(pid)")

        var newObserver: AXObserver?
        let callback: AXObserverCallback = { _, _, notification, refcon in
            guard let refcon else { return }
            let engine = Unmanaged<AXProbeEngine>.fromOpaque(refcon).takeUnretainedValue()
            engine.handleNotification(notification as String)
        }
        guard AXObserverCreate(pid, callback, &newObserver) == .success, let obs = newObserver else {
            logger.log("AXObserverCreate FAILED for pid=\(pid) — app may not be AX-ready yet")
            return
        }
        observer = obs

        let notifications = [
            kAXFocusedUIElementChangedNotification,
            kAXValueChangedNotification,
            // kAXSelectedTextRangeChangedNotification is not exported to Swift
            // under that name on all SDKs; the literal is the same string.
            "AXSelectedTextRangeChanged",
            kAXFocusedWindowChangedNotification,
            kAXWindowMovedNotification,
            kAXWindowResizedNotification,
        ]
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        for name in notifications {
            let err = AXObserverAddNotification(obs, element, name as CFString, refcon)
            if err != .success {
                logger.log("  notification \(name): FAILED \(axErrorName(err.rawValue))")
            }
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .defaultMode)
    }

    func stopWatching() {
        if let obs = observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .defaultMode)
        }
        observer = nil
        appElement = nil
        observedPID = 0
        debounceWorkItem?.cancel()
    }

    private func handleNotification(_ name: String) {
        switch name {
        case kAXFocusedUIElementChangedNotification:
            focusDidChangeHandlers.forEach { $0() }
            scheduleProbe(reason: "focus-changed", delay: 0.15)
        case "AXSelectedTextRangeChanged":
            scheduleProbe(reason: "selection-changed", delay: 0.35)
        case kAXValueChangedNotification:
            valueChangeCount += 1
            textDidChangeHandlers.forEach { $0() }
            // Typing fires this constantly; only note it. Manual probe reads live text.
            if valueChangeCount % 50 == 1 {
                logger.log("value-changed x\(valueChangeCount) (typing in watched app)")
            }
        default:
            geometryDidChangeHandlers.forEach { $0() }
            scheduleProbe(reason: name, delay: 0.35)
        }
    }

    private func scheduleProbe(reason: String, delay: TimeInterval) {
        debounceWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            _ = self?.probeNow(reason: reason)
        }
        debounceWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    // MARK: - Focused element helpers

    func focusedElement() -> AXUIElement? {
        guard let appElement else { return nil }
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(appElement, kAXFocusedUIElementAttribute as CFString, &value)
        guard err == .success, let value else { return nil }
        // The returned value is an AXUIElement; verify the type before casting.
        guard CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private func stringAttribute(_ element: AXUIElement, _ name: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        return nil
    }

    private func rangeAttribute(_ element: AXUIElement, _ name: String) -> ProbeRange? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &range) else { return nil }
        return ProbeRange(location: range.location, length: range.length)
    }

    private func pointAttribute(_ element: AXUIElement, _ name: String) -> CGPoint? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        guard AXValueGetValue(value as! AXValue, .cgPoint, &point) else { return nil }
        return point
    }

    private func sizeAttribute(_ element: AXUIElement, _ name: String) -> CGSize? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        guard AXValueGetValue(value as! AXValue, .cgSize, &size) else { return nil }
        return size
    }

    private func isSettable(_ element: AXUIElement, _ name: String) -> Bool {
        var settable: DarwinBoolean = false
        let err = AXUIElementIsAttributeSettable(element, name as CFString, &settable)
        return err == .success && settable.boolValue
    }

    private func parameterizedAttributeNames(_ element: AXUIElement) -> [String] {
        var names: CFArray?
        guard AXUIElementCopyParameterizedAttributeNames(element, &names) == .success,
              let names = names as? [String] else { return [] }
        return names
    }

    /// Bounds (AX coordinates, top-left origin) for a character range.
    private func bounds(for range: ProbeRange, in element: AXUIElement) -> (ProbeRect?, String?) {
        var cfRange = CFRange(location: range.location, length: max(range.length, 1))
        guard let param = AXValueCreate(.cfRange, &cfRange) else {
            return (nil, "AXValueCreate failed")
        }
        var result: CFTypeRef?
        let err = AXUIElementCopyParameterizedAttributeValue(
            element, kAXBoundsForRangeParameterizedAttribute as CFString, param, &result
        )
        guard err == .success else {
            return (nil, axErrorName(err.rawValue))
        }
        guard let result, CFGetTypeID(result) == AXValueGetTypeID() else {
            return (nil, "unexpected result type")
        }
        var rect = CGRect.zero
        guard AXValueGetValue(result as! AXValue, .cgRect, &rect) else {
            return (nil, "AXValueGetValue(cgRect) failed")
        }
        return (ProbeRect(x: rect.origin.x, y: rect.origin.y, width: rect.width, height: rect.height), nil)
    }

    // MARK: - Probe

    @discardableResult
    func probeNow(reason: String) -> ProbeResult? {
        guard let appElement, observedPID != 0 else {
            logger.log("Probe (\(reason)): no watched app")
            return nil
        }
        let app = NSRunningApplication(processIdentifier: observedPID)
        var notes: [String] = ["trigger=\(reason)"]

        var windowTitle: String?
        var winValue: CFTypeRef?
        if AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &winValue) == .success,
           let winValue, CFGetTypeID(winValue) == AXUIElementGetTypeID() {
            windowTitle = stringAttribute(winValue as! AXUIElement, kAXTitleAttribute)
        }

        guard let focused = focusedElement() else {
            notes.append("no focused UI element (AX read failed)")
            let result = ProbeResult(
                timestamp: logger.timestamp(), appName: app?.localizedName,
                bundleID: app?.bundleIdentifier, pid: observedPID,
                windowTitle: windowTitle, role: nil, subrole: nil,
                elementDescription: nil, valueLength: nil, valuePreview: nil,
                valueSettable: nil, selectedRange: nil, selectedTextPreview: nil,
                boundsForSelection: nil, boundsError: "no-focused-element",
                elementPosition: nil, supportedParameterizedAttributes: [],
                notes: notes
            )
            logger.logResult(result)
            return result
        }

        let value = stringAttribute(focused, kAXValueAttribute)
        let selectedRange = rangeAttribute(focused, kAXSelectedTextRangeAttribute)
        let selectedText = stringAttribute(focused, kAXSelectedTextAttribute)

        var boundsRect: ProbeRect?
        var boundsError: String?
        if let range = selectedRange, let value {
            let clamped = range.clamped(to: value.count)
            if clamped != range { notes.append("selection range was clamped (stale range)") }
            (boundsRect, boundsError) = bounds(for: clamped, in: focused)
        } else {
            boundsError = "no-selection-or-value"
        }

        var elementRect: ProbeRect?
        if let pos = pointAttribute(focused, kAXPositionAttribute),
           let size = sizeAttribute(focused, kAXSizeAttribute) {
            elementRect = ProbeRect(x: pos.x, y: pos.y, width: size.width, height: size.height)
        }

        let parameterized = parameterizedAttributeNames(focused)
        if !parameterized.contains(kAXBoundsForRangeParameterizedAttribute) {
            notes.append("boundsForRange NOT in parameterized attributes")
        }

        let result = ProbeResult(
            timestamp: logger.timestamp(), appName: app?.localizedName,
            bundleID: app?.bundleIdentifier, pid: observedPID,
            windowTitle: windowTitle,
            role: stringAttribute(focused, kAXRoleAttribute),
            subrole: stringAttribute(focused, kAXSubroleAttribute),
            elementDescription: stringAttribute(focused, kAXDescriptionAttribute),
            valueLength: value?.count,
            valuePreview: value.map { preview($0) },
            valueSettable: isSettable(focused, kAXValueAttribute),
            selectedRange: selectedRange,
            selectedTextPreview: selectedText.map { preview($0) },
            boundsForSelection: boundsRect,
            boundsError: boundsError,
            elementPosition: elementRect,
            supportedParameterizedAttributes: parameterized,
            notes: notes
        )
        logger.logResult(result)
        return result
    }

    // MARK: - Overlay geometry test

    func showOverlayForSelection() {
        guard let result = probeNow(reason: "overlay-test"), let bounds = result.boundsForSelection else {
            logger.log("Overlay test: no bounds available — see probe above")
            return
        }
        overlay.show(axRect: bounds)
        logger.log("Overlay shown at AX bounds (\(Int(bounds.x)),\(Int(bounds.y))) \(Int(bounds.width))x\(Int(bounds.height)) for 2.5s — does the red box outline your selection/caret?")
    }

    // MARK: - Write-back test

    /// Replace the current selection with its upper/lowercase form.
    /// Tests both write paths and verifies by reading the value back.
    /// Only run this on throwaway text (see test checklist).
    func transformSelection(uppercase: Bool) {
        guard let focused = focusedElement() else {
            logger.log("Write test: no focused element")
            return
        }
        guard let value = stringAttribute(focused, kAXValueAttribute),
              let range = rangeAttribute(focused, kAXSelectedTextRangeAttribute),
              let selected = stringAttribute(focused, kAXSelectedTextAttribute),
              !selected.isEmpty else {
            logger.log("Write test: need a non-empty text selection in the host app first")
            return
        }
        let clamped = range.clamped(to: value.count)
        let replacement = uppercase ? selected.uppercased() : selected.lowercased()
        guard replacement != selected else {
            logger.log("Write test: selection is already \(uppercase ? "UPPERCASE" : "lowercase") — pick other text")
            return
        }

        // Path A: set the selected-text attribute directly.
        let errA = AXUIElementSetAttributeValue(focused, kAXSelectedTextAttribute as CFString, replacement as CFString)
        if errA == .success, verify(focused, range: clamped, expected: replacement) {
            logger.log("Write test: PATH A (kAXSelectedText set) SUCCEEDED and verified")
            return
        }
        logger.log("Write test: path A failed/!verified (\(axErrorName(errA.rawValue))) — trying path B")

        // Path B: rewrite the whole value with the substring replaced, restore selection.
        let nsValue = value as NSString
        guard clamped.location + clamped.length <= nsValue.length else {
            logger.log("Write test: clamped range out of bounds for NSString value")
            return
        }
        let newValue = nsValue.replacingCharacters(
            in: NSRange(location: clamped.location, length: clamped.length), with: replacement
        )
        let errB = AXUIElementSetAttributeValue(focused, kAXValueAttribute as CFString, newValue as CFString)
        if errB == .success {
            var newRange = CFRange(location: clamped.location, length: replacement.count)
            if let selValue = AXValueCreate(.cfRange, &newRange) {
                _ = AXUIElementSetAttributeValue(focused, kAXSelectedTextRangeAttribute as CFString, selValue)
            }
            if verify(focused, range: ProbeRange(location: clamped.location, length: replacement.count), expected: replacement) {
                logger.log("Write test: PATH B (kAXValue rewrite) SUCCEEDED and verified — surrounding text unchanged check is manual (see checklist)")
                return
            }
        }
        logger.log("Write test: BOTH paths failed (B: \(axErrorName(errB.rawValue))). This app needs the clipboard fallback.")
    }

    private func verify(_ element: AXUIElement, range: ProbeRange, expected: String) -> Bool {
        guard let value = stringAttribute(element, kAXValueAttribute) else { return false }
        let ns = value as NSString
        let clamped = range.clamped(to: ns.length)
        guard clamped.location + clamped.length <= ns.length else { return false }
        let got = ns.substring(with: NSRange(location: clamped.location, length: clamped.length))
        return got == expected
    }

    /// Some host apps publish the AX value update asynchronously after a
    /// successful set (browsers/Electron especially). Poll briefly before
    /// declaring the write refused.
    private func verifyWithRetry(_ element: AXUIElement, range: ProbeRange, expected: String) -> Bool {
        for attempt in 0..<10 {
            if verify(element, range: range, expected: expected) { return true }
            if attempt < 9 { Thread.sleep(forTimeInterval: 0.05) }
        }
        return false
    }

    // MARK: - Selection capture (M1 Floating Editor)

    /// The watched app's current selected text, via AX. Nil when the app
    /// does not expose it (then use the clipboard path below).
    func selectedTextViaAX() -> String? {
        guard let focused = focusedElement() else { return nil }
        let text = stringAttribute(focused, kAXSelectedTextAttribute)
        return (text?.isEmpty == false) ? text : nil
    }

    /// Capture the selection by simulating Cmd+C, then restore the user's
    /// previous clipboard. The Floating Editor calls this when AX has no
    /// selected text. Completion runs on the main queue.
    func captureSelectionViaClipboard(completion: @escaping (String?) -> Void) {
        let pasteboard = NSPasteboard.general
        let saved = pasteboard.string(forType: .string)
        let source = CGEventSource(stateID: .hidSystemState)
        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 8, keyDown: true)
        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 8, keyDown: false)
        keyDown?.flags = .maskCommand
        keyUp?.flags = .maskCommand
        keyDown?.post(tap: .cghidEventTap)
        keyUp?.post(tap: .cghidEventTap)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            let copied = pasteboard.string(forType: .string)
            pasteboard.clearContents()
            if let saved { pasteboard.setString(saved, forType: .string) }
            completion((copied?.isEmpty == false) ? copied : nil)
        }
    }

    // MARK: - Fix-in-place support (M2)

    /// Everything needed to safely write a corrected selection back:
    /// the element, its full value, and the selection within it.
    struct SelectionContext {
        let element: AXUIElement
        let value: String
        let range: ProbeRange
        let text: String
    }

    func captureSelectionContext() -> SelectionContext? {
        guard let focused = focusedElement(),
              let value = stringAttribute(focused, kAXValueAttribute),
              let range = rangeAttribute(focused, kAXSelectedTextRangeAttribute),
              let selected = stringAttribute(focused, kAXSelectedTextAttribute),
              !selected.isEmpty else { return nil }
        let clamped = range.clamped(to: value.count)
        // Paranoia: the reported selection must match the value slice.
        let ns = value as NSString
        guard clamped.location + clamped.length <= ns.length,
              ns.substring(with: NSRange(location: clamped.location, length: clamped.length)) == selected
        else { return nil }
        return SelectionContext(element: focused, value: value, range: clamped, text: selected)
    }

    /// The element's current full AX value, for post-write verification
    /// by callers that applied text through a non-AX path (paste).
    func currentValue(for context: SelectionContext) -> String? {
        stringAttribute(context.element, kAXValueAttribute)
    }

    /// Everything the inline checker needs: the element, its full value,
    /// and the current caret/selection range. Unlike SelectionContext
    /// the selection may be empty (a caret), since nobody has to apply
    /// anything until a suggestion is accepted.
    ///
    /// Marked @unchecked Sendable: it crosses into the check Task from
    /// MainActor, but every AX call on it happens back on the main thread.
    struct TextContext: @unchecked Sendable {
        let element: AXUIElement
        let value: String
        let range: ProbeRange
    }

    /// The focused element's full value plus caret range, or nil when the
    /// app doesn't expose them (then inline suggestions stay quiet).
    func captureTextContext() -> TextContext? {
        guard let focused = focusedElement(),
              let value = stringAttribute(focused, kAXValueAttribute),
              let range = rangeAttribute(focused, kAXSelectedTextRangeAttribute) else { return nil }
        return TextContext(element: focused, value: value, range: range.clamped(to: value.count))
    }

    /// Screen bounds (AX coordinates, top-left origin) for a character
    /// range in an element. Nil when the app doesn't support it — the
    /// suggestion card still works, just without underlines.
    func boundsForRange(_ range: ProbeRange, in element: AXUIElement) -> ProbeRect? {
        let (rect, _) = bounds(for: range, in: element)
        return rect
    }

    /// Replace an arbitrary range in the captured value (used by inline
    /// suggestion apply): select the range, try the selected-text set,
    /// fall back to a whole-value rewrite. Verifies by read-back.
    func replaceRange(context: TextContext, range: ProbeRange, replacement: String) -> Bool {
        let clamped = range.clamped(to: context.value.count)
        guard let liveValue = stringAttribute(context.element, kAXValueAttribute),
              liveValue == context.value else { return false }

        let ns = context.value as NSString
        let expected = ns.replacingCharacters(
            in: NSRange(location: clamped.location, length: clamped.length), with: replacement)

        // Point the selection at the range first so path A has something
        // to replace.
        var selRange = CFRange(location: clamped.location, length: clamped.length)
        if let selValue = AXValueCreate(.cfRange, &selRange) {
            _ = AXUIElementSetAttributeValue(
                context.element, kAXSelectedTextRangeAttribute as CFString, selValue)
        }
        let errA = AXUIElementSetAttributeValue(
            context.element, kAXSelectedTextAttribute as CFString, replacement as CFString)
        let correctedRange = ProbeRange(location: clamped.location, length: replacement.count)
        if errA == .success, verifyWithRetry(context.element, range: correctedRange, expected: replacement) {
            return true
        }
        if let liveAfterA = stringAttribute(context.element, kAXValueAttribute),
           liveAfterA == expected {
            return true
        }

        guard let liveValue2 = stringAttribute(context.element, kAXValueAttribute),
              liveValue2 == context.value else { return false }
        let errB = AXUIElementSetAttributeValue(
            context.element, kAXValueAttribute as CFString, expected as CFString)
        guard errB == .success else {
            logger.log("FixInPlace inline: range write failed (A: \(axErrorName(errA.rawValue)), B: \(axErrorName(errB.rawValue)))")
            return false
        }
        var restore = CFRange(location: clamped.location, length: replacement.count)
        if let selValue = AXValueCreate(.cfRange, &restore) {
            _ = AXUIElementSetAttributeValue(
                context.element, kAXSelectedTextRangeAttribute as CFString, selValue)
        }
        let okB = verifyWithRetry(context.element, range: correctedRange, expected: replacement)
        if !okB { logger.log("FixInPlace inline: range write set succeeded but verification failed") }
        return okB
    }

    /// Replace the captured selection with `corrected`, verifying against
    /// the live text first. Returns false (and writes nothing via AX) when
    /// the selection itself changed since capture or verification fails;
    /// the caller may then try the clipboard fallback.
    func replaceSelection(context: SelectionContext, corrected: String) -> Bool {
        guard let initialLive = stringAttribute(context.element, kAXValueAttribute) else {
            logger.log("FixInPlace write: no live AX value")
            return false
        }

        // The whole field does not have to be byte-identical to capture
        // time: host apps normalize text outside the selection while the
        // model runs (trailing newlines, smart substitutions), and text
        // inserted before the selection shifts its range. What must
        // still match is the selected text itself; when it does, write
        // against the LIVE range/value instead of the captured ones.
        var baseValue = context.value
        var effectiveRange = context.range
        if initialLive != context.value {
            let liveRange = rangeAttribute(context.element, kAXSelectedTextRangeAttribute)
            let liveSelected = stringAttribute(context.element, kAXSelectedTextAttribute)
            guard let liveRange, liveSelected == context.text else {
                logger.log("FixInPlace write: selection changed since capture (range \(String(describing: liveRange)) vs \(context.range))")
                return false
            }
            if liveRange != context.range {
                logger.log("FixInPlace write: selection moved \(context.range) -> \(liveRange); using live range")
            } else {
                logger.log("FixInPlace write: field changed outside the selection; proceeding against live value")
            }
            effectiveRange = liveRange
            baseValue = initialLive
        }

        // The value the element should hold if the write lands. Path A's
        // verification must use the CORRECTED selection length: the
        // captured range has the original length, so any correction that
        // changes the selection's length ("Helo" -> "Hello") failed
        // verification even when the write had actually succeeded.
        let nsBase = baseValue as NSString
        let expectedValue = nsBase.replacingCharacters(
            in: NSRange(location: effectiveRange.location, length: effectiveRange.length),
            with: corrected)
        let correctedRange = ProbeRange(location: effectiveRange.location, length: corrected.count)

        // Path A: set selected-text attribute directly.
        let errA = AXUIElementSetAttributeValue(
            context.element, kAXSelectedTextAttribute as CFString, corrected as CFString)
        if errA == .success, verifyWithRetry(context.element, range: correctedRange, expected: corrected) {
            return true
        }
        // The write may have landed even though the slice check raced a
        // host-side update; accept only an exact whole-value match.
        if let liveAfterA = stringAttribute(context.element, kAXValueAttribute),
           liveAfterA == expectedValue {
            return true
        }
        logger.log("FixInPlace write: path A failed (set=\(axErrorName(errA.rawValue)), verified=false) — trying path B")

        // Re-check liveness before path B (path A may have partially run).
        guard let liveValue2 = stringAttribute(context.element, kAXValueAttribute),
              liveValue2 == baseValue else {
            logger.log("FixInPlace write: value changed before path B")
            return false
        }

        // Path B: rewrite the whole value, restore the selection.
        let errB = AXUIElementSetAttributeValue(
            context.element, kAXValueAttribute as CFString, expectedValue as CFString)
        guard errB == .success else {
            logger.log("FixInPlace write: path B set failed (\(axErrorName(errB.rawValue)))")
            return false
        }
        var newRange = CFRange(location: effectiveRange.location, length: corrected.count)
        if let selValue = AXValueCreate(.cfRange, &newRange) {
            _ = AXUIElementSetAttributeValue(
                context.element, kAXSelectedTextRangeAttribute as CFString, selValue)
        }
        let okB = verifyWithRetry(context.element, range: correctedRange, expected: corrected)
        if !okB {
            logger.log("FixInPlace write: path B set succeeded but verification failed")
        }
        return okB
    }

    // MARK: - Clipboard fallback probe

    /// Simulates Cmd+C in the watched app, reads the pasteboard, restores it.
    /// Proves the universal fallback works where AX read/write does not.
    func clipboardProbe() {
        guard observedPID != 0 else {
            logger.log("Clipboard probe: no watched app")
            return
        }
        let pasteboard = NSPasteboard.general
        let saved = pasteboard.string(forType: .string)

        let source = CGEventSource(stateID: .hidSystemState)
        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 8, keyDown: true) // 'c'
        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 8, keyDown: false)
        keyDown?.flags = .maskCommand
        keyUp?.flags = .maskCommand
        keyDown?.post(tap: .cghidEventTap)
        keyUp?.post(tap: .cghidEventTap)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self else { return }
            let copied = pasteboard.string(forType: .string)
            if let copied, !copied.isEmpty {
                self.logger.log("Clipboard probe: copied \(copied.count) chars — \"\(preview(copied, maxCharacters: 80))\"")
            } else {
                self.logger.log("Clipboard probe: pasteboard empty after Cmd+C (no selection? app blocks synthetic copy?)")
            }
            pasteboard.clearContents()
            if let saved { pasteboard.setString(saved, forType: .string) }
            self.logger.log("Clipboard probe: previous pasteboard contents restored")
        }
    }
}
