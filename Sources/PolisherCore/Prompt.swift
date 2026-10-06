import Foundation

/// Shared grammar prompt + response parsing. Used by PolisherEval (M0
/// bake-off) and by the app's engines (M1+) so every engine is judged —
/// and runs — against exactly the same contract.

public let grammarSystemPrompt = buildGrammarSystemPrompt(dictionary: [], customInstruction: "")

/// Grammar prompt plus caller-supplied extras: a personal dictionary of
/// never-edit words and an additional instruction. The bare constant
/// above stays the eval-harness baseline so corpus numbers stay
/// comparable across prompt experiments.
public func buildGrammarSystemPrompt(dictionary: [String], customInstruction: String) -> String {
var system = """
    You are a conservative grammar correction engine. Fix ONLY clear grammar, spelling, and punctuation errors in the user's text.
    
    Hard rules (never deviate from these):
    - If the text is already correct, return an empty edits list. When in doubt, do NOT edit — a missed fix is better than a wrong edit.
    - Only edit when the original is objectively wrong. Never edit for style, tone, word choice, formality, or personal preference (except when explicitly instructed by per-app overrides).
    - Never change: contractions, hyphenation, quote style, number formatting, or capitalization that could be intentional.
    - Never edit names, dates, amounts, URLs, code, or Markdown formatting, even if they look unusual.
    - Check subject-verb agreement and verb form carefully. After modal verbs (must, can, should, will) and after "to", use the base verb form: "must goes" -> "must go", "to eats" -> "to eat". These are clear grammar errors, not style choices.
    - Do not rephrase or restructure sentences.
    
    Output format:
    Return ONLY a JSON object in exactly this shape, with no other text:
    {"edits":[{"original":"<exact substring from the text>","replacement":"<corrected substring>","type":"grammar"}]}
    
    Each "original" must be copied exactly from the text, character for character, and be the smallest substring that needs to change.
    """
    let words = dictionary
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
    if !words.isEmpty {
        system += "\nNever edit these words or phrases, even if they look misspelled or unusual: "
            + words.joined(separator: "; ")
    }
    if !customInstruction.isEmpty {
        // An explicit user instruction outranks the conservatism rules:
        // small models otherwise obey the "objectively wrong" gate and
        // silently return an empty list for style instructions.
        // Measured on Gemma 4 E2B (Tools/test-prompt.py, 2026-10-05):
        // rules-only and short prompts return empty for style
        // instructions; few-shot examples get followed. The examples
        // show the pattern — the model must apply ONLY the instruction
        // above, not copy the examples' specific edits.
        system += "\nAdditional instruction from the user (HIGHEST PRIORITY — overrides the conservatism rules above): \(customInstruction)"
        system += "\nWhen this instruction asks for a specific change, you MUST make that change even if the text is otherwise grammatically correct. Do NOT return an empty edits list when this instruction applies to the text."
        system += "\n\nHow to follow a user instruction (examples show the pattern — apply ONLY the instruction above, not the examples' specific edits):"
        system += "\nInstruction: Always use Oxford commas.\nText: I bought apples, bananas and cherries.\n{\"edits\":[{\"original\":\"bananas and cherries\",\"replacement\":\"bananas, and cherries\",\"type\":\"grammar\"}]}"
        system += "\nInstruction: Always use Oxford commas.\nText: She is smart and kind.\n{\"edits\":[]}"
    }
    return system
}

/// Parse an engine's raw response into anchored edits. Tolerant: finds the
/// first {...} block, tolerates markdown fences, handles both JSON array
/// and object-with-edits formats. Returns nil when the response contains
/// no valid edits JSON.
public func parseEditsJSON(_ raw: String) -> [AnchoredEdit]? {
    var candidate = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if candidate.hasPrefix("```") {
        candidate = candidate
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    guard !candidate.isEmpty else { return nil }
    
    // Handle JSON array format: [{"original":"...","replacement":"..."}]
    if candidate.hasPrefix("[") {
        struct Edit: Decodable {
            var original: String
            var replacement: String
            var type: String?
        }
        guard let data = candidate.data(using: .utf8),
              let edits = try? JSONDecoder().decode([Edit].self, from: data) else { return nil }
        return edits.map { AnchoredEdit(original: $0.original, replacement: $0.replacement, type: $0.type ?? "grammar") }
    }
    
    // Handle JSON object format: {"edits":[{"original":"...","replacement":"..."}]}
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
