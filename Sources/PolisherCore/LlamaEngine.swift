import Foundation
import LlamaBridge

/// M6: in-process llama.cpp inference. No subprocess, no port, no HTTP.
/// Serializes all decode through an actor (one context per handle; the
/// bridge holds a single loaded model). Model loads lazily on first use
/// (~seconds for a 7 GB Q8 GGUF) — callers pre-warm at launch.
public actor LlamaEngine {
    public static let shared = LlamaEngine()

    private var handle: Int64 = 0
    private var loadedPath: String?

    public init() {}

    // MARK: - GGUF discovery (mirrors LocalGemmaServer, dependency-free)

    /// Best local Gemma 4 GGUF in the HF cache. Prefers E4B over E2B,
    /// Q4 quants over Q8 (faster), skips projector/draft files.
    public static func discoverGGUF() -> URL? {
        let hub = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".cache/huggingface/hub")
        guard let repos = try? FileManager.default.contentsOfDirectory(at: hub, includingPropertiesForKeys: nil) else {
            return nil
        }
        var candidates: [URL] = []
        for repo in repos where repo.lastPathComponent.lowercased().contains("gemma-4") {
            let snapshots = repo.appendingPathComponent("snapshots")
            guard let revs = try? FileManager.default.contentsOfDirectory(at: snapshots, includingPropertiesForKeys: nil) else { continue }
            for rev in revs {
                guard let files = try? FileManager.default.contentsOfDirectory(at: rev, includingPropertiesForKeys: nil) else { continue }
                for file in files where file.pathExtension.lowercased() == "gguf" {
                    let name = file.lastPathComponent.lowercased()
                    if name.hasPrefix("mmproj") || name.hasPrefix("mtp") { continue }
                    candidates.append(file)
                }
            }
        }
        func score(_ url: URL) -> Int {
            let name = url.lastPathComponent.lowercased()
            var s = 0
            if name.contains("e4b") { s += 100 }
            if name.contains("q4") { s += 40 } else if name.contains("q8") { s += 10 }
            if name.contains("e2b") { s += 20 }
            return s
        }
        return candidates.sorted { score($0) > score($1) }.first
    }

    public static var discoveredDescription: String {
        if let gguf = discoverGGUF() {
            return "Local model found: \(gguf.lastPathComponent)"
        }
        return "No Gemma 4 GGUF found in ~/.cache/huggingface/hub"
    }

    public enum LoadError: Error, LocalizedError {
        case noModelFound
        case initFailed(String)

        public var errorDescription: String? {
            switch self {
            case .noModelFound:
                return "No Gemma 4 GGUF in ~/.cache/huggingface/hub"
            case .initFailed(let why):
                return "Embedded model failed to load: \(why)"
            }
        }
    }

    /// Load the GGUF if not already loaded. Idempotent; safe to call
    /// before every request (hot path is a pointer check).
    @discardableResult
    public func ensureLoaded() throws -> String {
        if handle != 0, let path = loadedPath { return path }
        guard let gguf = Self.discoverGGUF() else { throw LoadError.noModelFound }
        // HF snapshots are symlinks into blobs/ — resolve for the loader.
        let resolved = gguf.resolvingSymlinksInPath()
        let h = resolved.path.withCString { llama_bridge_init($0, 8192) }
        guard h != 0 else {
            let why = String(cString: llama_bridge_last_error())
            throw LoadError.initFailed(why)
        }
        handle = h
        loadedPath = gguf.path
        return gguf.path
    }

    public var isLoaded: Bool { handle != 0 }
    public var modelPath: String? { loadedPath }

    // MARK: - Inference (blocking C calls; run off the caller's executor)

    /// Single-turn chat completion. temp <= 0 = greedy (deterministic).
    public func generate(system: String, user: String, maxTokens: Int32 = 1024, temp: Float = 0) throws -> String {
        try ensureLoaded()
        guard let out = system.withCString({ s in
            user.withCString { u in
                llama_bridge_generate(handle, s, u, maxTokens, temp)
            }
        }) else { throw LoadError.initFailed("bridge returned NULL") }
        defer { llama_bridge_free_string(out) }
        return String(cString: out)
    }

    /// Raw continuation for autocomplete ghosts (no chat template).
    public func complete(prefix: String, maxTokens: Int32 = 32, temp: Float = 0) throws -> String {
        try ensureLoaded()
        guard let out = prefix.withCString({ p in
            llama_bridge_complete(handle, p, maxTokens, temp)
        }) else { throw LoadError.initFailed("bridge returned NULL") }
        defer { llama_bridge_free_string(out) }
        return String(cString: out)
    }
}
