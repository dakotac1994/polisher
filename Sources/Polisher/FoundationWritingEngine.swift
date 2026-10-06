import Foundation
import PolisherCore

#if canImport(FoundationModels)
import FoundationModels

/// Apple Foundation Models writing engine (macOS 26+). Uses a dynamic
/// generation schema for checks (no @Generable macros — those need the
/// full Xcode macro plugin and break plain `swift build` with the
/// Command Line Tools toolchain) and free-form respond for rewrites.
/// Mirrors the PolisherEval engine so bake-off numbers transfer.
@available(macOS 26.0, *)
final class FoundationWritingEngineImpl {
    static func editsSchema() throws -> GenerationSchema {
        let editItem = DynamicGenerationSchema(
            name: "EditItem",
            description: "A single grammar correction",
            properties: [
                DynamicGenerationSchema.Property(
                    name: "original",
                    description: "Exact substring from the input text that needs to change, copied character for character. Smallest substring possible.",
                    schema: DynamicGenerationSchema(type: String.self)
                ),
                DynamicGenerationSchema.Property(
                    name: "replacement",
                    description: "The corrected replacement for that substring.",
                    schema: DynamicGenerationSchema(type: String.self)
                ),
            ]
        )
        let root = DynamicGenerationSchema(
            name: "GrammarEdits",
            description: "Grammar corrections for a piece of text. Empty edits list if already correct.",
            properties: [
                DynamicGenerationSchema.Property(
                    name: "edits",
                    description: "List of corrections",
                    schema: DynamicGenerationSchema(arrayOf: DynamicGenerationSchema(referenceTo: "EditItem"))
                ),
            ]
        )
        return try GenerationSchema(root: root, dependencies: [editItem])
    }

    static func availabilityReason() -> String {
        switch SystemLanguageModel.default.availability {
        case .available:
            return "available"
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible:
                return "device not eligible for Apple Intelligence"
            case .appleIntelligenceNotEnabled:
                return "Apple Intelligence is not enabled (System Settings > Apple Intelligence & Siri)"
            case .modelNotReady:
                return "on-device model not ready yet (still downloading/preparing — wait and retry)"
            @unknown default:
                return "unavailable (unknown reason)"
            }
        }
    }

    func status() -> String {
        SystemLanguageModel.default.isAvailable
            ? "Ready (on-device, macOS 26)"
            : "Unavailable: \(Self.availabilityReason())"
    }

    func check(text: String, customInstruction: String) async throws -> [AnchoredEdit] {
        guard SystemLanguageModel.default.isAvailable else {
            throw WritingEngineError.unavailable("Apple Foundation Models unavailable: \(Self.availabilityReason()) — or switch engine in Settings")
        }
        var instructions = grammarSystemWithExtras(customInstruction: customInstruction)
        let session = LanguageModelSession(instructions: instructions)
        let response = try await session.respond(to: text, schema: Self.editsSchema())
        let raw = response.content.jsonString
        guard let edits = parseEditsJSON(raw) else {
            throw WritingEngineError.badResponse("schema-shaped response did not parse as edits JSON")
        }
        return edits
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

    func explain(original: String, replacement: String, context: String) async throws -> String {
        guard SystemLanguageModel.default.isAvailable else {
            throw WritingEngineError.unavailable("Apple Foundation Models unavailable")
        }
        let session = LanguageModelSession(
            instructions: "You explain grammar corrections. In one or two short sentences, say which rule makes the correction right. No preamble, no hedging."
        )
        let response = try await session.respond(
            to: "Text: \(context)\nCorrection: \"\(original)\" → \"\(replacement)\"\nWhy is this correction right?")
        return response.content.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func complete(prefix: String) async throws -> String {
        guard SystemLanguageModel.default.isAvailable else {
            throw WritingEngineError.unavailable("Apple Foundation Models unavailable")
        }
        let session = LanguageModelSession(
            instructions: "Continue the user's text with the next few words, as they would most likely write them. Match their language, tone, and style. Return ONLY the continuation — no quotes, no commentary. Stop at a natural phrase boundary, at most about eight words."
        )
        let response = try await session.respond(to: prefix)
        let line = response.content.components(separatedBy: .newlines).first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if line.count > 60 { return String(line.prefix(60)) }
        return line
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

    func explain(original: String, replacement: String, context: String) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            return try await FoundationWritingEngineImpl().explain(original: original, replacement: replacement, context: context)
        }
        #endif
        throw WritingEngineError.unavailable("Apple Foundation Models requires macOS 26+")
    }

    func complete(prefix: String) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            return try await FoundationWritingEngineImpl().complete(prefix: prefix)
        }
        #endif
        throw WritingEngineError.unavailable("Apple Foundation Models requires macOS 26+")
    }
}
