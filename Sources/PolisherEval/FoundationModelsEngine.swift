import Foundation
import PolisherCore

#if canImport(FoundationModels)
import FoundationModels

/// Apple Foundation Models engine (macOS 26+), using a **dynamic**
/// generation schema — no @Generable macros, so this builds with the
/// plain Command Line Tools Swift toolchain (the macro plugin only
/// ships with full Xcode, which is why `@Generable` failed locally with
/// "FoundationModelsMacros plugin not found"). Constrained decoding
/// still applies: the schema, not the prompt, guarantees the shape.
///
/// The ~3B on-device model behind Apple Intelligence. Context budget:
/// 4,096 tokens per session — fine for per-paragraph checks.
@available(macOS 26.0, *)
struct FoundationModelsEngine: EvalEngine {
    var name: String { "apple-foundation-models" }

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

    func correct(text: String) async -> EngineOutput {
        let started = Date()
        func done(_ edits: [AnchoredEdit], _ raw: String, _ ok: Bool, _ err: String?) -> EngineOutput {
            EngineOutput(anchoredEdits: edits, rawResponse: raw, parseSucceeded: ok,
                         latencyMs: Date().timeIntervalSince(started) * 1000, errorMessage: err)
        }
        guard SystemLanguageModel.default.isAvailable else {
            return done([], "", false, "Apple Foundation Models unavailable: \(Self.availabilityReason())")
        }
        do {
            let session = LanguageModelSession(instructions: grammarSystemPrompt)
            let response = try await session.respond(to: text, schema: Self.editsSchema())
            let raw = response.content.jsonString
            if let edits = parseEditsJSON(raw) {
                return done(edits, raw, true, nil)
            }
            return done([], raw, false, "schema-shaped response did not parse as edits JSON")
        } catch {
            return done([], "", false, "FM error: \(error.localizedDescription)")
        }
    }
}
#endif

/// Factory used by main. On SDKs without FoundationModels (e.g. the
/// macos-14 CI runner), `--engine fm` reports itself unavailable instead
/// of failing the build.
func makeFoundationModelsEngine() -> EvalEngine? {
    #if canImport(FoundationModels)
    if #available(macOS 26.0, *) {
        return FoundationModelsEngine()
    }
    #endif
    return nil
}

struct UnavailableFMEngine: EvalEngine {
    var name: String { "apple-foundation-models (unavailable on this OS/SDK)" }
    func correct(text: String) async -> EngineOutput {
        EngineOutput(anchoredEdits: [], rawResponse: "", parseSucceeded: false,
                     latencyMs: 0, errorMessage: "FoundationModels not available: build/run on macOS 26+")
    }
}
