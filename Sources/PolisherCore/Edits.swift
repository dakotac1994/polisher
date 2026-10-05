import Foundation

/// A single grammar/fluency correction against a specific text.
///
/// Engines return edits anchored by the exact `original` substring (small
/// local models are unreliable at counting character offsets), and
/// `anchorEdits` converts them to offset-based SpanEdits against the live
/// text. `applyEdits` then applies them with validation.
public struct SpanEdit: Equatable, Codable, Sendable {
    public var range: ProbeRange
    public var replacement: String
    public var type: String
    public init(range: ProbeRange, replacement: String, type: String = "grammar") {
        self.range = range
        self.replacement = replacement
        self.type = type
    }
}

/// What an engine returns before anchoring: the exact substring it wants to
/// change, and what it wants there instead. Empty `original` is invalid.
public struct AnchoredEdit: Equatable, Codable, Sendable {
    public var original: String
    public var replacement: String
    public var type: String
    public init(original: String, replacement: String, type: String = "grammar") {
        self.original = original
        self.replacement = replacement
        self.type = type
    }
}

public enum EditValidationError: Error, Equatable {
    case anchorNotFound(String)
    case anchorAmbiguousHandled
    case overlap
    case staleRange
    case changeRatioExceeded(Double)
    case noOpEdit(String)
}

/// Character-wise quote/dash normalization used as an anchor fallback:
/// models routinely return straight quotes where the text has
/// typographic ones ("Paul dont" vs "Paul don’t"), and an exact-match
/// anchor drops those edits entirely. The mapping is 1 Character → 1
/// Character, so offsets in normalized space are valid in the original.
public func anchorNormalized(_ s: String) -> String {
    var out = ""
    out.reserveCapacity(s.count)
    for ch in s {
        switch ch {
        case "\u{2019}", "\u{2018}", "\u{02BC}": out.append("'")
        case "\u{201C}", "\u{201D}": out.append("\"")
        case "\u{2013}", "\u{2014}", "\u{2015}": out.append("-")
        case "\u{00A0}": out.append(" ")
        default: out.append(ch)
        }
    }
    return out
}

/// Occurrences of `needle` in `haystack`, with fallbacks for the ways
/// models mangle anchors:
/// 1. exact
/// 2. quote/dash-normalized (1:1, offsets carry over)
/// 3. apostrophe-insensitive: models drop apostrophes entirely
///    ("Paul dont" for "Paul don’t") — uses an index map back to the
///    original offsets since stripping changes lengths.
public func occurrencesWithFallback(of needle: String, in haystack: String) -> [ProbeRange] {
    let exact = occurrences(of: needle, in: haystack)
    if !exact.isEmpty { return exact }

    let normalizedNeedle = anchorNormalized(needle)
    if normalizedNeedle != needle {
        let normalized = occurrences(of: normalizedNeedle, in: anchorNormalized(haystack))
        if !normalized.isEmpty { return normalized }
    }

    // Apostrophe-insensitive: strip ', ’, ‘ from both sides.
    func stripped(_ s: String) -> (chars: [Character], map: [Int]) {
        var chars: [Character] = []
        var map: [Int] = []
        for (i, ch) in Array(s).enumerated() {
            if ch == "'" || ch == "\u{2019}" || ch == "\u{2018}" { continue }
            chars.append(ch)
            map.append(i)
        }
        return (chars, map)
    }
    let (hayChars, hayMap) = stripped(haystack)
    let (ndlChars, _) = stripped(needle)
    guard !ndlChars.isEmpty, ndlChars.count <= hayChars.count else { return [] }
    var results: [ProbeRange] = []
    var i = 0
    while i + ndlChars.count <= hayChars.count {
        if Array(hayChars[i..<(i + ndlChars.count)]) == ndlChars {
            let start = hayMap[i]
            let end = hayMap[i + ndlChars.count - 1]
            results.append(ProbeRange(location: start, length: end - start + 1))
            i += max(ndlChars.count, 1)
        } else {
            i += 1
        }
    }
    return results
}

/// Find every Character-offset range where `needle` occurs in `haystack`.
public func occurrences(of needle: String, in haystack: String) -> [ProbeRange] {
    guard !needle.isEmpty else { return [] }
    let hay = Array(haystack)
    let ndl = Array(needle)
    guard ndl.count <= hay.count else { return [] }
    var results: [ProbeRange] = []
    var i = 0
    while i + ndl.count <= hay.count {
        if Array(hay[i..<(i + ndl.count)]) == ndl {
            results.append(ProbeRange(location: i, length: ndl.count))
            i += max(ndl.count, 1)
        } else {
            i += 1
        }
    }
    return results
}

/// Convert anchored edits to all candidate span edits against `text`,
/// without dropping overlaps. Callers that need a guaranteed
/// non-overlapping, change-bounded set should pass the result through
/// `safeEditSubset`; `anchorEdits` below keeps the original
/// first-by-location overlap behaviour for existing callers.
///
/// - Anchors that don't occur are dropped and reported.
/// - Repeated anchors consume occurrences in order (first edit takes the
///   first occurrence, second edit the next, ...).
public func anchorCandidateEdits(
    _ anchored: [AnchoredEdit], in text: String
) -> (edits: [SpanEdit], dropped: [String]) {
    var dropped: [String] = []
    var usedByAnchor: [String: Int] = [:]
    var spans: [SpanEdit] = []

    for edit in anchored {
        if edit.original == edit.replacement {
            dropped.append("no-op edit dropped: \(edit.original)")
            continue
        }
        let all = occurrencesWithFallback(of: edit.original, in: text)
        let used = usedByAnchor[edit.original, default: 0]
        guard used < all.count else {
            dropped.append("anchor not found: \(edit.original)")
            continue
        }
        usedByAnchor[edit.original] = used + 1
        spans.append(SpanEdit(range: all[used], replacement: edit.replacement, type: edit.type))
    }

    spans.sort { $0.range.location < $1.range.location }
    return (spans, dropped)
}

/// Convert anchored edits to span edits against `text`.
///
/// - Anchors that don't occur are dropped and reported.
/// - Repeated anchors consume occurrences in order (first edit takes the
///   first occurrence, second edit the next, ...).
/// - Overlapping span edits are dropped (later one loses) and reported.
public func anchorEdits(
    _ anchored: [AnchoredEdit], in text: String
) -> (edits: [SpanEdit], dropped: [String]) {
    let candidate = anchorCandidateEdits(anchored, in: text)
    let spans = candidate.edits
    var dropped = candidate.dropped
    var accepted: [SpanEdit] = []
    var lastEnd = -1
    for span in spans {
        if span.range.location < lastEnd {
            dropped.append("overlapping edit dropped at \(span.range.location)")
            continue
        }
        accepted.append(span)
        lastEnd = span.range.location + span.range.length
    }
    return (accepted, dropped)
}

/// Validate a batch of span edits against the text they were computed for.
/// Grammar tasks that change more than `maxChangeRatio` of the text's
/// characters (measured as Levenshtein distance between each original
/// span and its replacement) are rejected wholesale — over-correction is
/// worse than silence. Span length alone is NOT the measure: fixing
/// "Hell, wordl" touches most of a 12-char selection but changes only
/// 3 characters, and must pass.
public func validateEdits(
    _ edits: [SpanEdit], in text: String, maxChangeRatio: Double = 0.30
) -> Result<[SpanEdit], EditValidationError> {
    let count = text.count
    let chars = Array(text)
    var lastEnd = -1
    var changedChars = 0
    let sorted = edits.sorted { $0.range.location < $1.range.location }
    for edit in sorted {
        let r = edit.range
        guard r.location >= 0, r.location + r.length <= count else {
            return .failure(.staleRange)
        }
        if r.location < lastEnd { return .failure(.overlap) }
        lastEnd = r.location + r.length
        let originalSpan = String(chars[r.location..<(r.location + r.length)])
        changedChars += levenshtein(originalSpan, edit.replacement)
    }
    if count > 0 {
        let ratio = Double(changedChars) / Double(count)
        if ratio > maxChangeRatio { return .failure(.changeRatioExceeded(ratio)) }
    }
    return .success(sorted)
}

/// Apply validated span edits to `text`. Returns nil if validation fails.
/// After applying, the caller should confirm the result differs from the
/// input only inside the edited ranges (the tests do exactly this).
public func applyEdits(_ edits: [SpanEdit], to text: String) -> String? {
    switch validateEdits(edits, in: text) {
    case .failure:
        return nil
    case .success(let sorted):
        var chars = Array(text)
        // Apply back-to-front so earlier offsets stay valid.
        for edit in sorted.reversed() {
            let r = edit.range
            chars.replaceSubrange(r.location..<(r.location + r.length), with: Array(edit.replacement))
        }
        return String(chars)
    }
}

/// The largest subset of edits, considered in text order, that passes
/// validation together. Fix-in-place uses this when a model returns a
/// mixture of small, safe corrections and one over-broad edit: applying
/// the safe corrections is better than discarding all of them, while the
/// over-broad edit is still never written.
public func safeEditSubset(
    _ edits: [SpanEdit], in text: String, maxChangeRatio: Double = 0.30
) -> [SpanEdit] {
    let sorted = edits.sorted { $0.range.location < $1.range.location }
    var accepted: [SpanEdit] = []
    for edit in sorted {
        let candidate = accepted + [edit]
        if case .success = validateEdits(candidate, in: text, maxChangeRatio: maxChangeRatio) {
            accepted = candidate
        }
    }
    return accepted
}

/// Character-level Levenshtein distance. Corpus paragraphs are short, so the
/// O(n*m) table is fine, and the scorer uses it to measure "closer to the
/// expected text than the original was".
public func levenshtein(_ a: String, _ b: String) -> Int {
    let aChars = Array(a), bChars = Array(b)
    if aChars.isEmpty { return bChars.count }
    if bChars.isEmpty { return aChars.count }
    var previous = Array(0...bChars.count)
    var current = [Int](repeating: 0, count: bChars.count + 1)
    for i in 1...aChars.count {
        current[0] = i
        for j in 1...bChars.count {
            let cost = aChars[i - 1] == bChars[j - 1] ? 0 : 1
            current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
        }
        swap(&previous, &current)
    }
    return previous[bChars.count]
}
