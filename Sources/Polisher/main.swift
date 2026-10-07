import AppKit
import ApplicationServices

/// Polisher — personal, local-first writing assistant.
///
/// Phase 0 AX spike (probe hotkeys below) + M1 Floating Editor.
/// Personal tool, local-first (see docs/real-build-plan.md).
///
/// Hotkeys (work while another app is focused):
///   Cmd+Shift+F  Fix in Place: check + apply corrections to the selection
///   Cmd+Shift+E  Open Floating Editor with the current selection
///   Cmd+Shift+I  Toggle inline suggestions (wavy underlines while typing)
///   Cmd+Shift+J  Show the inline suggestion card
///   Cmd+Shift+P  Probe focused element now
///   Cmd+Shift+O  Show overlay on selection bounds (geometry test)
///   Cmd+Shift+U  Write test: UPPERCASE the selection (throwaway text only!)
///   Cmd+Shift+L  Show the log window
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let logger = ProbeLogger()
    private lazy var engine = AXProbeEngine(logger: logger)
    private lazy var editor = FloatingEditorController()
    private lazy var fixer = FixInPlaceController(probe: engine, logger: logger)
    private lazy var inline = InlineSuggestionController(probe: engine, logger: logger)
    private lazy var autocomplete = AutocompleteController(probe: engine, logger: logger)
    private var autocompleteMenuItem: NSMenuItem?
    private let hud = HUDPanel()
    private lazy var settings = SettingsController()
    private lazy var onboarding: OnboardingController = {
        let controller = OnboardingController()
        controller.onRequestAccessibility = { [weak self] in self?.requestAccessibility() }
        return controller
    }()
    private var statusItem: NSStatusItem?
    private var inlineMenuItem: NSMenuItem?
    private var logWindow: NSWindow?
    private var logTextView: NSTextView?
    /// The app that was frontmost before Polisher/editor took focus.
    private var lastExternalPID: pid_t = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        setupStatusItem()
        setupLogWindow()
        setupHotKeys()
        observeFrontmostApp()

        logger.log("Polisher AX probe launched. Accessibility trusted: \(AXIsProcessTrusted())")
        if !AXIsProcessTrusted() {
            requestAccessibility()
        }
        // Force the inline + autocomplete controllers to exist at launch
        // (they are lazy): enabled features must run without waiting for
        // the first toggle.
        _ = inline
        _ = autocomplete
        refreshAutocompleteMenuItem()

        // M6 cutover: migrate stock server setups to the embedded
        // engine, then pre-warm the model in the background so the
        // first hotkey press doesn't wait on a cold 2.5 GB mmap.
        PolisherSettings.shared.migrateToEmbeddedIfStock()
        if PolisherSettings.shared.engineKind == .embedded {
            LlamaCppWritingEngine.prewarm()
        }

        if !PolisherSettings.shared.didOnboard {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.onboarding.show()
            }
        }
        if let url = logger.logFileURL {
            logger.log("Log file: \(url.path)")
            logger.log("JSON lines: \(logger.jsonlFileURL?.path ?? "?")")
        }
        logger.log("Switch to TextEdit/Notes, type something, select it, press Cmd+Shift+P.")
    }

    // MARK: Status item + menu

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "✦ Polisher"
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Fix in Place  (⌘⇧F)", action: #selector(fixInPlace), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Floating Editor  (⌘⇧E)", action: #selector(openEditor), keyEquivalent: ""))
        let inlineItem = NSMenuItem(title: "Inline Suggestions  (⌘⇧I)", action: #selector(toggleInline), keyEquivalent: "")
        menu.addItem(inlineItem)
        inlineMenuItem = inlineItem
        menu.addItem(NSMenuItem(title: "Suggestion Card  (⌘⇧J)", action: #selector(showInlineCard), keyEquivalent: ""))
        let autocompleteItem = NSMenuItem(title: "Autocomplete  (⌘⇧A)", action: #selector(toggleAutocomplete), keyEquivalent: "")
        menu.addItem(autocompleteItem)
        autocompleteMenuItem = autocompleteItem
        menu.addItem(NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Probe Focused Element  (⌘⇧P)", action: #selector(probeNow), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Show Overlay on Selection  (⌘⇧O)", action: #selector(showOverlay), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Write Test: UPPERCASE Selection  (⌘⇧U)", action: #selector(writeTest), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Clipboard Probe (Cmd+C fallback)", action: #selector(clipboardProbe), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Show Log Window  (⌘⇧L)", action: #selector(showLog), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Open Log Folder", action: #selector(openLogFolder), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Show Onboarding…", action: #selector(showOnboarding), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Request Accessibility Permission…", action: #selector(requestAccessibility), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Polisher", action: #selector(quit), keyEquivalent: "q"))
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    func menuWillOpen(_ menu: NSMenu) {
        inlineMenuItem?.state = inline.isEnabled ? .on : .off
    }

    // MARK: Log window

    private func setupLogWindow() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 420),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered, defer: false
        )
        window.title = "Polisher — AX Probe Log"
        window.isReleasedWhenClosed = false

        let scroll = NSScrollView(frame: window.contentView!.bounds)
        scroll.autoresizingMask = [.width, .height]
        scroll.hasVerticalScroller = true
        let textView = NSTextView(frame: scroll.bounds)
        textView.isEditable = false
        textView.isRichText = false
        textView.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        textView.autoresizingMask = [.width]
        scroll.documentView = textView
        window.contentView?.addSubview(scroll)

        logTextView = textView
        logWindow = window
        window.center()

        logger.onUpdate = { [weak self] _ in
            DispatchQueue.main.async { self?.refreshLogView() }
        }
    }

    private func refreshLogView() {
        guard let textView = logTextView else { return }
        textView.string = logger.lines.joined(separator: "\n")
        textView.scrollToEndOfDocument(nil)
    }

    // MARK: Hotkeys

    private func setupHotKeys() {
        HotKeyManager.shared.register(id: 1, keyCode: 35) { [weak self] in self?.probeNow() }       // P
        HotKeyManager.shared.register(id: 2, keyCode: 31) { [weak self] in self?.showOverlay() }    // O
        HotKeyManager.shared.register(id: 3, keyCode: 32) { [weak self] in self?.writeTest() }      // U
        HotKeyManager.shared.register(id: 4, keyCode: 37) { [weak self] in self?.showLog() }        // L
        HotKeyManager.shared.register(id: 5, keyCode: 14) { [weak self] in self?.openEditor() }     // E
        HotKeyManager.shared.register(id: 6, keyCode: 3) { [weak self] in self?.fixInPlace() }     // F
        HotKeyManager.shared.register(id: 7, keyCode: 34) { [weak self] in self?.toggleInline() }   // I
        HotKeyManager.shared.register(id: 8, keyCode: 38) { [weak self] in self?.showInlineCard() } // J
        HotKeyManager.shared.register(id: 9, keyCode: 0) { [weak self] in self?.toggleAutocomplete() } // A
    }

    // MARK: Frontmost app tracking

    private func observeFrontmostApp() {
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            if app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                self?.lastExternalPID = app.processIdentifier
            }
            self?.engine.watch(app: app)
        }
        if let front = NSWorkspace.shared.frontmostApplication {
            lastExternalPID = front.processIdentifier
            engine.watch(app: front)
        }
    }

    // MARK: Actions

    /// Summon the Floating Editor with the current selection: AX selected
    /// text first, clipboard capture as the universal fallback.
    @objc private func openEditor() {
        let pid = lastExternalPID
        if let selected = engine.selectedTextViaAX() {
            logger.log("Editor: captured \(selected.count) chars via AX")
            editor.show(text: selected, fromPID: pid)
            return
        }
        engine.captureSelectionViaClipboard { [weak self] copied in
            if let copied {
                self?.logger.log("Editor: captured \(copied.count) chars via clipboard")
            } else {
                self?.logger.log("Editor: no selection captured — opening empty")
            }
            self?.editor.show(text: copied, fromPID: pid)
        }
    }

    @objc private func fixInPlace() {
        fixer.run(targetPID: lastExternalPID)
    }

    @objc private func toggleInline() {
        inline.toggle()
    }

    @objc private func toggleAutocomplete() {
        let s = PolisherSettings.shared
        s.autocompleteEnabled = !s.autocompleteEnabled
        refreshAutocompleteMenuItem()
        if !s.autocompleteEnabled {
            // Next text change hides any ghost; force it now.
            logger.log("Autocomplete disabled")
        } else {
            logger.log("Autocomplete ENABLED")
        }
        hud.show(s.autocompleteEnabled ? "Autocomplete ON" : "Autocomplete off")
    }

    private func refreshAutocompleteMenuItem() {
        let on = PolisherSettings.shared.autocompleteEnabled
        autocompleteMenuItem?.state = on ? .on : .off
    }

    @objc private func showInlineCard() {
        inline.showCard()
    }

    @objc private func openSettings() {
        settings.onSaved = { [weak self] in self?.editor.refreshStatus() }
        settings.show()
    }

    @objc private func showOnboarding() {
        onboarding.show()
    }

    @objc private func probeNow() { engine.probeNow(reason: "manual-hotkey") }
    @objc private func showOverlay() { engine.showOverlayForSelection() }
    @objc private func writeTest() { engine.transformSelection(uppercase: true) }
    @objc private func clipboardProbe() { engine.clipboardProbe() }

    @objc private func showLog() {
        refreshLogView()
        logWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func openLogFolder() {
        if let url = logger.logFileURL {
            NSWorkspace.shared.open(url.deletingLastPathComponent())
        }
    }

    @objc private func requestAccessibility() {
        let options: CFDictionary = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(options)
        logger.log("Accessibility trusted: \(trusted). If false, enable Polisher in System Settings > Privacy & Security > Accessibility, then relaunch.")
        if !trusted {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }

    func applicationWillTerminate(_ notification: Notification) {
        LocalGemmaServer.stopIfSpawned()
    }
}

let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApplication.shared.run()
