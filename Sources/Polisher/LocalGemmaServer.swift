import Foundation

/// Zero-download local engine bootstrap.
///
/// Scans the Hugging Face cache (`~/.cache/huggingface/hub`) for a Gemma 4
/// GGUF the user already has (from Cotypist / Refine / HF downloads), and
/// serves it with llama-server on :8080 — the same llama.cpp + Gemma 4
/// stack Cotypist and Refine ship. No model download ever happens here;
/// if nothing is found, the user keeps using Ollama/Settings as before.
enum LocalGemmaServer {
    static let port = 8080
    private static var spawnedProcess: Process?

    // MARK: - Discovery

    /// Best local Gemma 4 GGUF, if any. Prefers E4B over E2B, Q4 quants
    /// over Q8 (faster), and skips projector (mmproj) / draft (mtp) files.
    static func discoverGGUF() -> URL? {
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

    static func llamaServerPath() -> String? {
        let candidates = ["/opt/homebrew/bin/llama-server", "/usr/local/bin/llama-server"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static var discoveredDescription: String {
        if let gguf = discoverGGUF() {
            return "Local model found: \(gguf.lastPathComponent)"
        }
        return "No Gemma 4 GGUF found in ~/.cache/huggingface/hub"
    }

    // MARK: - Lifecycle

    static func healthCheck() async -> Bool {
        guard let url = URL(string: "http://localhost:\(port)/health") else { return false }
        var req = URLRequest(url: url)
        req.timeoutInterval = 1.5
        guard let (_, resp) = try? await URLSession.shared.data(for: req) else { return false }
        return (resp as? HTTPURLResponse)?.statusCode == 200
    }

    enum StartResult {
        case alreadyRunning
        case started(URL)
        case noModelFound
        case noLlamaServer
        case failed(String)
    }

    /// Make sure a llama-server with the discovered GGUF is answering on
    /// :8080. Polls health for up to ~30 s after spawning.
    static func ensureRunning() async -> StartResult {
        if await healthCheck() { return .alreadyRunning }
        guard let gguf = discoverGGUF() else { return .noModelFound }
        guard let binary = llamaServerPath() else { return .noLlamaServer }

        if spawnedProcess?.isRunning != true {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: binary)
            process.arguments = ["-m", gguf.path, "--port", "\(port)", "--ctx-size", "8192"]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                spawnedProcess = process
            } catch {
                return .failed(error.localizedDescription)
            }
        }
        for _ in 0..<60 {
            if await healthCheck() { return .started(gguf) }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        return .failed("llama-server did not become healthy on :\(port)")
    }

    static func stopIfSpawned() {
        spawnedProcess?.terminate()
        spawnedProcess = nil
    }
}
