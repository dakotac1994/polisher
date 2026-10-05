import Carbon.HIToolbox
import Foundation

/// Global hotkeys via Carbon RegisterEventHotKey. This works without the
/// Input Monitoring permission (unlike an event tap), which keeps Phase 0
/// permission surface to Accessibility only.
final class HotKeyManager {
    static let shared = HotKeyManager()

    private var handlers: [UInt32: () -> Void] = [:]
    private var refs: [EventHotKeyRef?] = []
    private var handlerRef: EventHandlerRef?

    private init() {}

    /// keyCode: virtual key code (35 = P, 32 = U, 37 = L, 31 = O).
    /// Default modifiers: Command + Shift.
    func register(id: UInt32, keyCode: UInt32, modifiers: UInt32 = UInt32(cmdKey | shiftKey), handler: @escaping () -> Void) {
        handlers[id] = handler
        installHandlerIfNeeded()
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x504F4C49), id: id) // "POLI"
        let status = RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
        if status == noErr {
            refs.append(ref)
        } else {
            NSLog("Polisher: RegisterEventHotKey id=\(id) failed status=\(status)")
        }
    }

    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let callback: EventHandlerUPP = { _, event, userData in
            guard let event else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID
            )
            guard status == noErr else { return status }
            DispatchQueue.main.async {
                HotKeyManager.shared.handlers[hotKeyID.id]?()
            }
            return noErr
        }
        InstallEventHandler(GetApplicationEventTarget(), callback, 1, &spec, nil, &handlerRef)
    }
}
