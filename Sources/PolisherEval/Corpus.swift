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
struct EngineOutput: Sendable {
    var anchoredEdits: [AnchoredEdit]
    var rawResponse: String
    var parseSucceeded: Bool
    var latencyMs: Double
    var errorMessage: String?
}

/// An engine under test. Implementations: NoopEngine (baseline sanity),
/// OpenAICompatibleEngine (llama-server / Ollama / LM Studio / MLX server),
/// FoundationModelsEngine (macOS 26, guarded — see its file).
/// The shared prompt and JSON parser live in PolisherCore (Prompt.swift).
protocol EvalEngine: Sendable {
    var name: String { get }
    func correct(text: String) async -> EngineOutput
}
