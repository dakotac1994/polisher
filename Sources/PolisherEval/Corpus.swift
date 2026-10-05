import Foundation
import PolisherCore

struct Corpus: Codable {
    var version: Int
    var cases: [EvalCase]
}

struct EvalCase: Codable {
    var id: String
    var category: String
    var text: String
    var expectedText: String
    var notes: String
}

/// One engine's raw output for one case, before scoring.
struct EngineOutput {
    var anchoredEdits: [AnchoredEdit]
    var rawResponse: String
    var parseSucceeded: Bool
    var latencyMs: Double
    var errorMessage: String?
}

/// An engine under test. Implementations: NoopEngine (baseline sanity),
/// OpenAICompatibleEngine (llama-server / Ollama / LM Studio / MLX server),
/// FoundationModelsEngine (macOS 26, guarded — see its file).
protocol EvalEngine {
    var name: String { get }
    func correct(text: String) async -> EngineOutput
}

let grammarSystemPrompt = """
You are a grammar correction engine. Fix ONLY grammar, spelling, and punctuation mistakes in the user's text. Do not rephrase, do not change style, tone, word choice, names, numbers, dates, URLs, code, or Markdown formatting. If the text is already correct, return an empty edits list.

Return ONLY a JSON object in exactly this shape, with no other text:
{"edits":[{"original":"<exact substring from the text>","replacement":"<corrected substring>","type":"grammar"}]}

Each "original" must be copied exactly from the text, character for character, and be the smallest substring that needs to change.
"""

/// Parse an engine's raw response into anchored edits. Tolerant: finds the
/// first {...} block, tolerates markdown fences. This parse step is what the
/// "JSON validity" metric measures for prompt-based engines.
func parseEditsJSON(_ raw: String) -> [AnchoredEdit]? {
    var candidate = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if candidate.hasPrefix("```") {
        candidate = candidate
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    guard let start = candidate.firstIndex(of: "{"),
          let end = candidate.lastIndex(of: "}") else { return nil }
    let jsonText = String(candidate[start...end])
    struct Response: Decodable {
        struct Edit: Decodable {
            var original: String
            var replacement: String
            var type: String?
        }
        var edits: [Edit]
    }
    guard let data = jsonText.data(using: .utf8),
          let decoded = try? JSONDecoder().decode(Response.self, from: data) else { return nil }
    return decoded.edits.map {
        AnchoredEdit(original: $0.original, replacement: $0.replacement, type: $0.type ?? "grammar")
    }
}
