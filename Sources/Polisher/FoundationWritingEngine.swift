import Foundation
import PolisherCore

#if canImport(FoundationModels)
import FoundationModels

/// Apple Foundation Models writing engine (macOS 26+). Guided generation
/// for checks; free-form respond for rewrites. Mirrors the PolisherEval
/// engine so bake-off numbers transfer directly.
@available(macOS 26.0, *)
final class FoundationWritingEngineImpl {
    @Generable
    struct EditsResult: Codable {
        @Guide(description: "List of grammar corrections. Empty if the text is already correct.")
        var edits: [EditItem]
    }

    @Generable
    struct EditItem: Codable {
        @Guide(description: "Exact substring from the input text that needs to change, copied character for character. Smallest substring possible.")
        var original: String
        @Guide(description: "The corrected replacement for that substring.")
        var replacement: String
    }

    func status() -> String {
        SystemLanguageModel.default.isAvailable
            ? "Ready (on-device, macOS 26)"
            : "Apple Intelligence is off or unavailable on this Mac"
    }

    func check(text: String, customInstruction: String) async throws -> [AnchoredEdit] {
        guard SystemLanguageModel.default.isAvailable else {
            throw WritingEngineError.unavailable("Apple Foundation Models unavailable — enable Apple Intelligence, or switch engine in Settings")
        }
        var instructions = grammarSystemPrompt
        if !customInstruction.isEmpty { instructions += "\nAdditional instruction: \(customInstruction)" }
        let session = LanguageModelSession(instructions: instructions)
        let response = try await session.respond(to: text, generating: EditsResult.self)
        return response.content.edits.map {
            AnchoredEdit(original: $0.original, replacement: $0.replacement)
        }
    }

    func rewrite(text: String, instruction: String) async throws -> String {
        guard SystemLanguageModel.default.isAvailable else {
            throw WritingEngineError.unavailable("Apple Foundation Models unavailable")
        }
        let session = LanguageModelSession(
            instructions: "You rewrite text. \(instruction) Preserve all names, numbers, dates, URLs, code, and Markdown formatting. Return ONLY the rewritten text, no commentary."
        )
        let response = try await session.respond(to: text)
        return response.content.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
#endif

/// WritingEngine facade that compiles on any SDK and dispatches to the
/// FM implementation where it exists. On macOS < 26 (or older SDKs) it
/// reports itself unavailable and Settings can switch to the HTTP engine.
struct FoundationWritingEngine: WritingEngine {
    var displayName: String { "Apple Foundation Models" }

    func status() async -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            return FoundationWritingEngineImpl().status()
        }
        #endif
        return "Requires macOS 26 (this Mac/build does not have it)"
    }

    func check(text: String, customInstruction: String) async throws -> [AnchoredEdit] {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            return try await FoundationWritingEngineImpl().check(text: text, customInstruction: customInstruction)
        }
        #endif
        throw WritingEngineError.unavailable("Apple Foundation Models requires macOS 26+")
    }

    func rewrite(text: String, instruction: String) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            return try await FoundationWritingEngineImpl().rewrite(text: text, instruction: instruction)
        }
        #endif
        throw WritingEngineError.unavailable("Apple Foundation Models requires macOS 26+")
    }
}
