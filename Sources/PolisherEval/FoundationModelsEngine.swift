import Foundation
import PolisherCore

#if canImport(FoundationModels)
import FoundationModels

/// Apple Foundation Models engine (macOS 26+). Zero-download candidate:
/// the ~3B on-device model behind Apple Intelligence, with guided
/// generation (@Generable) so the output shape is guaranteed by the
/// framework — for this engine, JSON validity should be 100% by
/// construction, and the metric that matters is correction quality.
///
/// Context budget: 4,096 tokens per session — fine for our per-paragraph
/// checks, which is why the corpus caps case length.
@available(macOS 26.0, *)
struct FoundationModelsEngine: EvalEngine {
    var name: String { "apple-foundation-models" }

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

    func correct(text: String) async -> EngineOutput {
        let started = Date()
        func done(_ edits: [AnchoredEdit], _ raw: String, _ ok: Bool, _ err: String?) -> EngineOutput {
            EngineOutput(anchoredEdits: edits, rawResponse: raw, parseSucceeded: ok,
                         latencyMs: Date().timeIntervalSince(started) * 1000, errorMessage: err)
        }
        guard SystemLanguageModel.default.isAvailable else {
            return done([], "", false, "Apple Foundation Models not available (Apple Intelligence off or unsupported device)")
        }
        do {
            let session = LanguageModelSession(instructions: grammarSystemPrompt)
            let response = try await session.respond(to: text, generating: EditsResult.self)
            let edits = response.content.edits.map {
                AnchoredEdit(original: $0.original, replacement: $0.replacement)
            }
            let raw = (try? String(data: JSONEncoder().encode(response.content), encoding: .utf8)) ?? ""
            return done(edits, raw, true, nil)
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
