import Foundation

/// Pure helpers for Polisher. Kept free of AppKit / Accessibility calls so the
/// geometry and range logic can be unit-tested on CI without a live UI.

/// A text range in UTF-16 / character offsets, mirroring CFRange.
public struct ProbeRange: Equatable, Codable, Sendable {
    public var location: Int
    public var length: Int
    public init(location: Int, length: Int) {
        self.location = location
        self.length = length
    }

    /// Clamp this range so it lies inside a string of `count` characters.
    /// Selections reported by host apps can be stale after edits; never trust
    /// a range blindly (this is the class of bug that corrupts user text).
    public func clamped(to count: Int) -> ProbeRange {
        let loc = max(0, min(location, count))
        let len = max(0, min(length, count - loc))
        return ProbeRange(location: loc, length: len)
    }

    public var isEmpty: Bool { length == 0 }
}

/// A rectangle in points. AX reports bounds with the origin at the
/// top-left of the primary display, y growing downwards; AppKit windows
/// use bottom-left origin, y growing upwards.
public struct ProbeRect: Equatable, Codable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }

    /// Convert an AX (top-left origin) rect into AppKit (bottom-left origin)
    /// coordinates on a primary display of the given height.
    public func flippedForAppKit(primaryDisplayHeight: Double) -> ProbeRect {
        ProbeRect(
            x: x,
            y: primaryDisplayHeight - y - height,
            width: width,
            height: height
        )
    }
}

/// The paragraph (single-newline delimited) containing `caretLocation`.
/// Inline checking sends one paragraph at a time to the model — small
/// context, fast, and bounds stay local to what the user is editing.
public func paragraphRange(in text: String, caretLocation: Int) -> ProbeRange {
    let chars = Array(text)
    guard !chars.isEmpty else { return ProbeRange(location: 0, length: 0) }
    let caret = max(0, min(caretLocation, chars.count))
    var start = caret
    while start > 0 && chars[start - 1] != "\n" { start -= 1 }
    var end = caret
    while end < chars.count && chars[end] != "\n" { end += 1 }
    return ProbeRange(location: start, length: end - start)
}

/// Shorten a string for logging, collapsing whitespace runs.
public func preview(_ text: String, maxCharacters: Int = 160) -> String {
    let collapsed = text
        .components(separatedBy: .whitespacesAndNewlines)
        .filter { !$0.isEmpty }
        .joined(separator: " ")
    if collapsed.count <= maxCharacters { return collapsed }
    return String(collapsed.prefix(maxCharacters)) + "…"
}

/// Map an AXError raw value to a readable name. Values from AXError.h.
public func axErrorName(_ code: Int32) -> String {
    switch code {
    case 0: return "success"
    case -25200: return "failure"
    case -25201: return "illegalArgument"
    case -25202: return "invalidUIElement"
    case -25203: return "invalidUIElementObserver"
    case -25204: return "cannotComplete"
    case -25205: return "attributeUnsupported"
    case -25206: return "actionUnsupported"
    case -25207: return "notificationUnsupported"
    case -25208: return "notImplemented"
    case -25209: return "notificationAlreadyRegistered"
    case -25210: return "notificationNotRegistered"
    case -25211: return "apiDisabled"
    case -25212: return "noValue"
    case -25213: return "parameterizedAttributeUnsupported"
    case -25214: return "notEnoughPrecision"
    default: return "unknown(\(code))"
    }
}

/// One probe result, written as a JSON line to probe.jsonl.
/// Text previews are truncated; full user text is never logged.
public struct ProbeResult: Codable {
    public var timestamp: String
    public var appName: String?
    public var bundleID: String?
    public var pid: Int32
    public var windowTitle: String?
    public var role: String?
    public var subrole: String?
    public var elementDescription: String?
    public var valueLength: Int?
    public var valuePreview: String?
    public var valueSettable: Bool?
    public var selectedRange: ProbeRange?
    public var selectedTextPreview: String?
    public var boundsForSelection: ProbeRect?
    public var boundsError: String?
    public var elementPosition: ProbeRect?
    public var supportedParameterizedAttributes: [String]
    public var notes: [String]

    public init(
        timestamp: String, appName: String?, bundleID: String?, pid: Int32,
        windowTitle: String?, role: String?, subrole: String?,
        elementDescription: String?, valueLength: Int?, valuePreview: String?,
        valueSettable: Bool?, selectedRange: ProbeRange?,
        selectedTextPreview: String?, boundsForSelection: ProbeRect?,
        boundsError: String?, elementPosition: ProbeRect?,
        supportedParameterizedAttributes: [String], notes: [String]
    ) {
        self.timestamp = timestamp
        self.appName = appName
        self.bundleID = bundleID
        self.pid = pid
        self.windowTitle = windowTitle
        self.role = role
        self.subrole = subrole
        self.elementDescription = elementDescription
        self.valueLength = valueLength
        self.valuePreview = valuePreview
        self.valueSettable = valueSettable
        self.selectedRange = selectedRange
        self.selectedTextPreview = selectedTextPreview
        self.boundsForSelection = boundsForSelection
        self.boundsError = boundsError
        self.elementPosition = elementPosition
        self.supportedParameterizedAttributes = supportedParameterizedAttributes
        self.notes = notes
    }
}
