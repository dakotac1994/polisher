import Foundation
import PolisherCore

/// Baseline: never edits. Must score 100% on clean/protected and 0 exact
/// matches on errors — if it doesn't, the scorer is broken, not the engine.
struct NoopEngine: EvalEngine {
    var name: String { "noop" }
    func correct(text: String) async -> EngineOutput {
        EngineOutput(anchoredEdits: [], rawResponse: "{\"edits\":[]}",
                     parseSucceeded: true, latencyMs: 0, errorMessage: nil)
    }
}

/// Any OpenAI-compatible chat endpoint. This is how the bake-off tests
/// models/runtimes without embedding each one yet:
///   - llama.cpp:  llama-server (GGUF, e.g. Qwen3-4B)     http://localhost:8080/v1
///   - Ollama:     ollama serve (qwen3.5:4b)                http://localhost:11434/v1
///   - LM Studio:  local server                           http://localhost:1234/v1
///   - MLX:        SwiftLM / basalt / mlx server          http://localhost:8080/v1 (varies)
struct OpenAICompatibleEngine: EvalEngine {
    var name: String
    var baseURL: String
    var model: String

    func correct(text: String) async -> EngineOutput {
        let started = Date()
        func done(_ edits: [AnchoredEdit], _ raw: String, _ ok: Bool, _ err: String?) -> EngineOutput {
            EngineOutput(anchoredEdits: edits, rawResponse: raw, parseSucceeded: ok,
                         latencyMs: Date().timeIntervalSince(started) * 1000, errorMessage: err)
        }
        guard let url = URL(string: baseURL.trimmingCharacters(in: .whitespaces) + "/chat/completions") else {
            return done([], "", false, "bad base URL: \(baseURL)")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 60
        let payload: [String: Any] = [
            "model": model,
            "temperature": 0,
            // Cap output and disable reasoning modes (Qwen3.5 "thinking"
            // otherwise burns thousands of tokens before the JSON, which
            // is why a 200-case sequential run crawls). Servers that
            // don't know these fields ignore them.
            "max_tokens": 1024,
            "reasoning_effort": "none",
            "messages": [
                ["role": "system", "content": grammarSystemPrompt],
                ["role": "user", "content": text],
            ],
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                let code = (response as? HTTPURLResponse)?.statusCode ?? -1
                return done([], String(data: data, encoding: .utf8) ?? "", false, "HTTP \(code)")
            }
            struct ChatResponse: Decodable {
                struct Choice: Decodable {
                    struct Message: Decodable { var content: String }
                    var message: Message
                }
                var choices: [Choice]
            }
            let decoded = try JSONDecoder().decode(ChatResponse.self, from: data)
            let raw = decoded.choices.first?.message.content ?? ""
            if let edits = parseEditsJSON(raw) {
                return done(edits, raw, true, nil)
            }
            return done([], raw, false, "response was not valid edits JSON")
        } catch {
            return done([], "", false, "request failed: \(error.localizedDescription)")
        }
    }
}
