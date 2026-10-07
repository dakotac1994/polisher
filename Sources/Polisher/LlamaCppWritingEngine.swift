import Foundation
import LlamaCore
import PolisherCore

/// Embedded llama.cpp writing engine (M6 phase 4).
///
/// Implements `WritingEngine` on top of `LlamaCore`: the GGUF runs
/// in-process on Metal, no server process. Opt-in via Settings until
/// the M6 gates pass; the default stays HTTP.
///
/// Model lifecycle: one shared `LlamaCore` actor, loaded lazily on first
/// use (background, ~3 s warm). Until ready, inference throws
/// `.unavailable` with a human-readable reason.
///
/// Template drift: if the loaded model's chat template doesn't match
/// the hardcoded Gemma 4 format, inference delegates to the HTTP
/// engine with a stderr log line (graceful degradation, per the M6
/// plan — never silently generate with the wrong format).
struct LlamaCppWritingEngine: WritingEngine {
    /// Process-shared core. Static lets initialize lazily and safely;
    /// the actor serializes all llama.cpp access.
    private static let core = LlamaCore()

    var displayName: String { "Embedded llama.cpp" }

    /// Start loading the model in the background. Call once at app
    /// launch when embedded is the active engine so the first hotkey
    /// press isn't waiting on a 2.5 GB mmap. Safe to call repeatedly;
    /// the actor starts the load exactly once.
    static func prewarm() {
        Task.detached { await Self.core.ensureLoaded() }
    }

    func status() async -> String {
        switch await Self.core.loadState {
        case .idle:
            // Kick off the background load; report immediately.
            Task.detached { await Self.core.ensureLoaded() }
            return "Loading model…"
        case .loading:
            let pct = Int((await Self.core.loadProgress) * 100)
            return "Loading model… \(pct)%"
        case .ready:
            let short = (await Self.core.loadedModelName)
                .replacingOccurrences(of: ".gguf", with: "")
            if await Self.core.chatTemplateOK {
                return "Ready (embedded, \(short))"
            } else {
                return "Ready (embedded, \(short)) — template drift, HTTP fallback active"
            }
        case .failed(let why):
            return why
        }
    }

    /// Throws unless the model finished loading.
    private func ensureReady() async throws {
        await Self.core.ensureLoaded()
        switch await Self.core.loadState {
        case .ready:
            return
        case .failed(let why):
            throw WritingEngineError.unavailable(why)
        case .idle, .loading:
            throw WritingEngineError.unavailable("Model still loading — try again in a moment")
        }
    }

    private func isDrifted() async -> Bool {
        !(await Self.core.chatTemplateOK)
    }

    private var httpFallback: HTTPWritingEngine {
        HTTPWritingEngine(baseURL: PolisherSettings.shared.httpBaseURL,
                          model: PolisherSettings.shared.httpModel)
    }

    private func logDriftFallback(_ method: String) {
        fputs("[polisher] embedded \(method): chat template drifted — falling back to HTTP engine\n", stderr)
    }

    func check(text: String, customInstruction: String) async throws -> [AnchoredEdit] {
        try await ensureReady()
        if await isDrifted() {
            logDriftFallback("check")
            return try await httpFallback.check(text: text, customInstruction: customInstruction)
        }
        let system = grammarSystemWithExtras(customInstruction: customInstruction)
        let raw = try await Self.core.checkJSON(systemPrompt: system, text: text)
        guard let edits = parseEditsJSON(raw) else {
            throw WritingEngineError.badResponse("embedded check() returned invalid edits JSON")
        }
        return edits
    }

    func rewrite(text: String, instruction: String) async throws -> String {
        try await ensureReady()
        if await isDrifted() {
            logDriftFallback("rewrite")
            return try await httpFallback.rewrite(text: text, instruction: instruction)
        }
        let system = "You rewrite text. \(instruction) Preserve all names, numbers, dates, URLs, code, and Markdown formatting. Return ONLY the rewritten text, no commentary."
        let prompt = LlamaChat.formatChat(system: system, user: text)
        return try await Self.core.complete(prompt: prompt, maxTokens: 1024)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func explain(original: String, replacement: String, context: String) async throws -> String {
        try await ensureReady()
        if await isDrifted() {
            logDriftFallback("explain")
            return try await httpFallback.explain(original: original, replacement: replacement, context: context)
        }
        let system = "You explain grammar corrections. In one or two short sentences, say which rule makes the correction right. No preamble, no hedging."
        let user = "Text: \(context)\nCorrection: \"\(original)\" → \"\(replacement)\"\nWhy is this correction right?"
        let prompt = LlamaChat.formatChat(system: system, user: user)
        return try await Self.core.complete(prompt: prompt, maxTokens: 256)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func complete(prefix: String) async throws -> String {
        try await ensureReady()
        if await isDrifted() {
            logDriftFallback("complete")
            return try await httpFallback.complete(prefix: prefix)
        }
        let system = "Continue the user's text with the next few words, as they would most likely write them. Match their language, tone, and style. Return ONLY the continuation — no quotes, no commentary, no leading space handling. Stop at a natural phrase boundary, at most about eight words."
        let prompt = LlamaChat.formatChat(system: system, user: prefix)
        let raw = try await Self.core.complete(prompt: prompt, maxTokens: 32)
        // Single line, trimmed; the ghost overlay renders one line.
        let line = raw.components(separatedBy: .newlines).first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // Cap length so the overlay never sprawls.
        if line.count > 60 { return String(line.prefix(60)) }
        return line
    }
}
