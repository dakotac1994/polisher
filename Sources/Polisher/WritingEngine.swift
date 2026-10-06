import Foundation
import PolisherCore

/// Persistent settings for the real build. Personal tool, single Mac:
/// UserDefaults is enough (no iCloud, no database).
final class PolisherSettings {
    static let shared = PolisherSettings()
    private let defaults = UserDefaults.standard

    enum EngineKind: String, CaseIterable {
        case local = "Embedded local model (Gemma 4)"
        case foundationModels = "Apple Foundation Models"
        case http = "Local server (Ollama / llama.cpp / LM Studio)"
    }

    var engineKind: EngineKind {
        // Default: embedded (M6). No subprocess, no port — the GGUF loads
        // in-process via llama.cpp. Apple Intelligence stays opt-in per
        // user; the HTTP engine remains for Ollama/LM Studio users.
        // See docs/engine-decision.md.
        get { EngineKind(rawValue: defaults.string(forKey: "engineKind") ?? "") ?? .local }
        set { defaults.set(newValue.rawValue, forKey: "engineKind") }
    }
    var httpBaseURL: String {
        // Default: llama-server serving Gemma 4 (Tools/run-gemma-local.sh).
        // Ollama users switch this to http://localhost:11434/v1.
        get { defaults.string(forKey: "httpBaseURL") ?? "http://localhost:8080/v1" }
        set { defaults.set(newValue, forKey: "httpBaseURL") }
    }
    var httpModel: String {
        get { defaults.string(forKey: "httpModel") ?? "gemma-4-local" }
        set { defaults.set(newValue, forKey: "httpModel") }
    }
    var customInstruction: String {
        get { defaults.string(forKey: "customInstruction") ?? "" }
        set { defaults.set(newValue, forKey: "customInstruction") }
    }

    /// Personal dictionary: words/phrases the engine must never edit,
    /// even if they look misspelled. Appended to the grammar prompt.
    var dictionaryWords: [String] {
        get { defaults.stringArray(forKey: "dictionaryWords") ?? [] }
        set { defaults.set(newValue, forKey: "dictionaryWords") }
    }

    /// Per-app instructions, keyed by bundle ID
    /// (e.g. "com.apple.TextEdit"). Combined with the global instruction.
    var perAppInstructions: [String: String] {
        get { (defaults.dictionary(forKey: "perAppInstructions") as? [String: String]) ?? [:] }
        set { defaults.set(newValue, forKey: "perAppInstructions") }
    }

    /// Instruction for a check in a given app: global + per-app.
    func effectiveInstruction(forBundleID bundleID: String?) -> String {
        var parts: [String] = []
        if !customInstruction.isEmpty { parts.append(customInstruction) }
        if let id = bundleID,
           let appInstruction = perAppInstructions[id]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !appInstruction.isEmpty {
            parts.append("For this app (\(id)): \(appInstruction)")
        }
        return parts.joined(separator: "\n")
    }

    // MARK: - Autocomplete (M5)

    /// Ghost-text completions while typing. Off by default (experimental).
    var autocompleteEnabled: Bool {
        get { defaults.bool(forKey: "autocompleteEnabled") }
        set { defaults.set(newValue, forKey: "autocompleteEnabled") }
    }

    /// Bundle IDs where autocomplete never triggers (comma-separated in
    /// Settings; e.g. terminals, code editors).
    var autocompleteDisabledApps: [String] {
        get { defaults.stringArray(forKey: "autocompleteDisabledApps") ?? [] }
        set { defaults.set(newValue, forKey: "autocompleteDisabledApps") }
    }

    // MARK: - Local-only stats (counts, never text)

    func incrementStat(_ key: String, by amount: Int = 1) {
        defaults.set(defaults.integer(forKey: key) + amount, forKey: key)
    }
    var statChecks: Int { defaults.integer(forKey: "statChecks") }
    var statApplies: Int { defaults.integer(forKey: "statApplies") }
    var statDismisses: Int { defaults.integer(forKey: "statDismisses") }
    func resetStats() {
        for key in ["statChecks", "statApplies", "statDismisses"] {
            defaults.removeObject(forKey: key)
        }
    }

    var didOnboard: Bool {
        get { defaults.bool(forKey: "didOnboard") }
        set { defaults.set(newValue, forKey: "didOnboard") }
    }

    private init() {}
}

/// Grammar prompt plus the user's extras: personal dictionary (never-edit
/// words) and the effective instruction. App-only: the eval harness keeps
/// using the bare `grammarSystemPrompt` so corpus numbers stay comparable.
func grammarSystemWithExtras(customInstruction: String) -> String {
    buildGrammarSystemPrompt(
        dictionary: PolisherSettings.shared.dictionaryWords,
        customInstruction: customInstruction)
}

/// What the Floating Editor needs from an engine. The M0 bake-off winner
/// plugs in here; until that decision lands, both engines ship and the
/// user picks in Settings.
protocol WritingEngine {
    var displayName: String { get }
    /// Human-readable readiness, e.g. "Ready" / "Apple Intelligence is off".
    func status() async -> String
    func check(text: String, customInstruction: String) async throws -> [AnchoredEdit]
    func rewrite(text: String, instruction: String) async throws -> String
    /// One or two sentences explaining why an edit is correct. Lazy —
    /// only called when the user taps "Why?".
    func explain(original: String, replacement: String, context: String) async throws -> String
    /// Continue the text with the next few words (autocomplete).
    /// Returns the continuation only, or "" when nothing sensible.
    func complete(prefix: String) async throws -> String
}

enum WritingEngineError: Error, LocalizedError {
    case unavailable(String)
    case badResponse(String)
    case http(Int, String)

    var errorDescription: String? {
        switch self {
        case .unavailable(let why): return why
        case .badResponse(let why): return "Bad engine response: \(why)"
        case .http(let code, _): return "Local server returned HTTP \(code)"
        }
    }
}

func makeWritingEngine() -> WritingEngine {
    switch PolisherSettings.shared.engineKind {
    case .local:
        return LlamaWritingEngine()
    case .foundationModels:
        return FoundationWritingEngine()
    case .http:
        return HTTPWritingEngine(
            baseURL: PolisherSettings.shared.httpBaseURL,
            model: PolisherSettings.shared.httpModel
        )
    }
}

// MARK: - Embedded llama.cpp engine (M6)

/// In-process inference via the llama.xcframework static lib. Zero
/// subprocesses, zero ports. Greedy (temp 0) everywhere to match the
/// server path's determinism. Blocking C decode runs on a detached
/// task so the caller's executor never stalls.
struct LlamaWritingEngine: WritingEngine {
    var displayName: String { "Embedded Gemma 4" }

    func status() async -> String {
        let engine = LlamaEngine.shared
        if await engine.isLoaded {
            let name = await engine.modelPath?.split(separator: "/").last.map(String.init) ?? "?"
            return "Ready (embedded, \(name))"
        }
        if LlamaEngine.discoverGGUF() != nil {
            return "Ready to load (model cached, loads on first use)"
        }
        return "No Gemma 4 GGUF in ~/.cache/huggingface/hub"
    }

    private func run<T>(_ work: @escaping () async throws -> T) async throws -> T {
        try await Task.detached(operation: work).value
    }

    func check(text: String, customInstruction: String) async throws -> [AnchoredEdit] {
        let system = grammarSystemWithExtras(customInstruction: customInstruction)
        let raw = try await run { try await LlamaEngine.shared.generate(system: system, user: text) }
        guard let edits = parseEditsJSON(raw) else {
            throw WritingEngineError.badResponse("not valid edits JSON")
        }
        return edits
    }

    func rewrite(text: String, instruction: String) async throws -> String {
        let system = "You rewrite text. \(instruction) Preserve all names, numbers, dates, URLs, code, and Markdown formatting. Return ONLY the rewritten text, no commentary."
        return try await run { try await LlamaEngine.shared.generate(system: system, user: text) }
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func explain(original: String, replacement: String, context: String) async throws -> String {
        let system = "You explain grammar corrections. In one or two short sentences, say which rule makes the correction right. No preamble, no hedging."
        let user = "Text: \(context)\nCorrection: \"\(original)\" → \"\(replacement)\"\nWhy is this correction right?"
        return try await run { try await LlamaEngine.shared.generate(system: system, user: user) }
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func complete(prefix: String) async throws -> String {
        let raw = try await run { try await LlamaEngine.shared.complete(prefix: prefix) }
        let line = raw.components(separatedBy: .newlines).first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if line.count > 60 { return String(line.prefix(60)) }
        return line
    }
}

// MARK: - OpenAI-compatible local server engine

struct HTTPWritingEngine: WritingEngine {
    var baseURL: String
    var model: String
    var displayName: String { "Local server: \(model)" }

    func status() async -> String {
        guard let url = URL(string: baseURL + "/models") else { return "Bad server URL" }
        var req = URLRequest(url: url)
        req.timeoutInterval = 3
        do {
            let (_, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
            return code == 200 ? "Ready (\(model) @ \(baseURL))" : "Server answered HTTP \(code)"
        } catch {
            return "Server not reachable at \(baseURL) — start Ollama / llama-server / LM Studio"
        }
    }

    private func chat(system: String, user: String, maxTokens: Int = 1024) async throws -> String {
        guard let url = URL(string: baseURL.trimmingCharacters(in: .whitespaces) + "/chat/completions") else {
            throw WritingEngineError.unavailable("Bad server URL: \(baseURL)")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 120
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model, "temperature": 0,
            // Cap output + disable reasoning modes (see PolisherEval):
            // thinking models otherwise stall before answering.
            "max_tokens": maxTokens,
            "reasoning_effort": "none",
            "messages": [["role": "system", "content": system], ["role": "user", "content": user]],
        ])
        let (data, resp) = try await URLSession.shared.data(for: request)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        guard code == 200 else {
            throw WritingEngineError.http(code, String(data: data, encoding: .utf8) ?? "")
        }
        struct ChatResponse: Decodable {
            struct Choice: Decodable {
                struct Message: Decodable { var content: String }
                var message: Message
            }
            var choices: [Choice]
        }
        let decoded = try JSONDecoder().decode(ChatResponse.self, from: data)
        guard let content = decoded.choices.first?.message.content else {
            throw WritingEngineError.badResponse("empty choices")
        }
        return content
    }

    func check(text: String, customInstruction: String) async throws -> [AnchoredEdit] {
        let system = grammarSystemWithExtras(customInstruction: customInstruction)
        let raw = try await chat(system: system, user: text)
        guard let edits = parseEditsJSON(raw) else {
            throw WritingEngineError.badResponse("not valid edits JSON")
        }
        return edits
    }

    func rewrite(text: String, instruction: String) async throws -> String {
        let system = "You rewrite text. \(instruction) Preserve all names, numbers, dates, URLs, code, and Markdown formatting. Return ONLY the rewritten text, no commentary."
        return try await chat(system: system, user: text)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func explain(original: String, replacement: String, context: String) async throws -> String {
        let system = "You explain grammar corrections. In one or two short sentences, say which rule makes the correction right. No preamble, no hedging."
        let user = "Text: \(context)\nCorrection: \"\(original)\" → \"\(replacement)\"\nWhy is this correction right?"
        return try await chat(system: system, user: user)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func complete(prefix: String) async throws -> String {
        let system = "Continue the user's text with the next few words, as they would most likely write them. Match their language, tone, and style. Return ONLY the continuation — no quotes, no commentary, no leading space handling. Stop at a natural phrase boundary, at most about eight words."
        let raw = try await chat(system: system, user: prefix, maxTokens: 32)
        // Single line, trimmed; the ghost overlay renders one line.
        let line = raw.components(separatedBy: .newlines).first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // Cap length so the overlay never sprawls.
        if line.count > 60 { return String(line.prefix(60)) }
        return line
    }
}
