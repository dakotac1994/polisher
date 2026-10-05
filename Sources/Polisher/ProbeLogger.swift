import Foundation
import PolisherCore

/// Writes probe results to ~/Library/Logs/Polisher/ as JSON lines plus a
/// human-readable log, and keeps an in-memory buffer for the log window.
/// Only truncated text previews are stored — never full document text.
final class ProbeLogger {
    private(set) var lines: [String] = []
    var onUpdate: ((String) -> Void)?

    private let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private lazy var logDirectory: URL? = {
        guard let base = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = base.appendingPathComponent("Logs/Polisher", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    var logFileURL: URL? { logDirectory?.appendingPathComponent("probe.log") }
    var jsonlFileURL: URL? { logDirectory?.appendingPathComponent("probe.jsonl") }

    func timestamp() -> String { iso.string(from: Date()) }

    func log(_ message: String) {
        let line = "[\(timestamp())] \(message)"
        lines.append(line)
        if lines.count > 2000 { lines.removeFirst(lines.count - 2000) }
        append(line + "\n", to: logFileURL)
        onUpdate?(line)
    }

    func logResult(_ result: ProbeResult) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(result),
           let json = String(data: data, encoding: .utf8) {
            append(json + "\n", to: jsonlFileURL)
        }
        var summary = "PROBE \(result.appName ?? "?") [\(result.bundleID ?? "?")] "
            + "role=\(result.role ?? "?") valueLen=\(result.valueLength.map(String.init) ?? "?") "
            + "sel=\(result.selectedRange.map { "\($0.location)+\($0.length)" } ?? "?")"
        if let b = result.boundsForSelection {
            summary += " bounds=(\(Int(b.x)),\(Int(b.y)) \(Int(b.width))x\(Int(b.height))"
        } else if let e = result.boundsError {
            summary += " boundsError=\(e)"
        }
        if !result.notes.isEmpty {
            summary += " notes=" + result.notes.joined(separator: "; ")
        }
        log(summary)
    }

    private func append(_ text: String, to url: URL?) {
        guard let url, let data = text.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: url, options: .atomic)
        }
    }
}
