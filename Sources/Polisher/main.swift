import AppKit
import ApplicationServices

/// Polisher — Phase 0 AX spike.
///
/// A menu-bar probe that answers, per host app: can we read its text,
/// get selection bounds on screen, and write a correction back safely?
/// Personal tool, local-first (see ../refine-clone-plan/PLAN.md).
///
/// Hotkeys (work while another app is focused):
///   Cmd+Shift+P  Probe focused element now
///   Cmd+Shift+O  Show overlay on selection bounds (geometry test)
///   Cmd+Shift+U  Write test: UPPERCASE the selection (throwaway text only!)
///   Cmd+Shift+L  Show the log window
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let logger = ProbeLogger()
    private lazy var engine = AXProbeEngine(logger: logger)
    private var statusItem: NSStatusItem?
    private var logWindow: NSWindow?
    private var logTextView: NSTextView?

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
        menu.addItem(NSMenuItem(title: "Probe Focused Element  (⌘⇧P)", action: #selector(probeNow), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Show Overlay on Selection  (⌘⇧O)", action: #selector(showOverlay), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Write Test: UPPERCASE Selection  (⌘⇧U)", action: #selector(writeTest), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Clipboard Probe (Cmd+C fallback)", action: #selector(clipboardProbe), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Show Log Window  (⌘⇧L)", action: #selector(showLog), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Open Log Folder", action: #selector(openLogFolder), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Request Accessibility Permission…", action: #selector(requestAccessibility), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Polisher", action: #selector(quit), keyEquivalent: "q"))
        item.menu = menu
        statusItem = item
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
    }

    // MARK: Frontmost app tracking

    private func observeFrontmostApp() {
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self?.engine.watch(app: app)
        }
        if let front = NSWorkspace.shared.frontmostApplication {
            engine.watch(app: front)
        }
    }

    // MARK: Actions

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
}

let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApplication.shared.run()
