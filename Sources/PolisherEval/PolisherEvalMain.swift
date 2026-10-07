import Foundation
import PolisherCore

/// PolisherEval — Milestone 0 engine bake-off harness.
///
/// Usage:
///   PolisherEval --corpus Tests/EvalCorpus/corpus.json --engine noop
///   PolisherEval --corpus ... --engine fm
///   PolisherEval --corpus ... --engine http --base-url http://localhost:11434/v1 --model qwen3.5:4b
///   PolisherEval --corpus ... --engine embedded --concurrency 1   (M6: in-process llama.cpp, no server)
///   PolisherEval ... --out report.json --limit 20
///   PolisherEval ... --max-per-category 25   (stratified quick screen)
///
/// Exit code is 0 when the run completes (scores are data, not pass/fail);
/// gate thresholds from the plan are printed in the summary.
@main
struct PolisherEval {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        func value(for flag: String) -> String? {
            guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
            return args[i + 1]
        }
        let corpusPath = value(for: "--corpus") ?? "Tests/EvalCorpus/corpus.json"
        let engineKind = value(for: "--engine") ?? "noop"
        let outPath = value(for: "--out")
        let limit = value(for: "--limit").flatMap(Int.init)

        guard let data = try? Data(contentsOf: URL(fileURLWithPath: corpusPath)),
              let corpusFull = try? JSONDecoder().decode(Corpus.self, from: data) else {
            FileHandle.standardError.write("error: cannot load corpus at \(corpusPath)\n".data(using: .utf8)!)
            exit(2)
        }
        var corpus = corpusFull
        if let limit, limit > 0, limit < corpus.cases.count {
            corpus.cases = Array(corpus.cases.prefix(limit))
        }
        if let perStr = value(for: "--max-per-category"), let per = Int(perStr), per > 0 {
            // Stratified screen: first `per` cases of each category, so a
            // quick run still covers errors/clean/markdown/protected/long.
            var counts: [String: Int] = [:]
            corpus.cases = corpus.cases.filter { c in
                let n = counts[c.category, default: 0]
                if n >= per { return false }
                counts[c.category] = n + 1
                return true
            }
        }

        let engine: EvalEngine
        switch engineKind {
        case "noop":
            engine = NoopEngine()
        case "fm":
            engine = makeFoundationModelsEngine() ?? UnavailableFMEngine()
        case "http":
            let base = value(for: "--base-url") ?? "http://localhost:11434/v1"
            let model = value(for: "--model") ?? "qwen3.5:4b"
            engine = OpenAICompatibleEngine(name: "http(\(model) @ \(base))", baseURL: base, model: model)
        case "embedded":
            engine = EmbeddedLlamaEngine()
        default:
            FileHandle.standardError.write("error: unknown --engine \(engineKind) (noop|fm|http|embedded)\n".data(using: .utf8)!)
            exit(2)
        }

        print("Running \(corpus.cases.count) cases against \(engine.name)…")
        // Concurrent with ordered results + progress, so long runs show
        // life instead of silence. Default 4 workers (Ollama/llama.cpp
        // handle parallel requests fine on Apple Silicon); FM stays
        // serial by nature of the on-device session, and embedded stays
        // serial because one llama.cpp context can't generate concurrently.
        let concurrency = max(1, value(for: "--concurrency").flatMap(Int.init) ?? (engineKind == "fm" || engineKind == "embedded" ? 1 : 4))
        var outputs = [EngineOutput?](repeating: nil, count: corpus.cases.count)
        let total = corpus.cases.count
        await withTaskGroup(of: (Int, EngineOutput).self) { group in
            var next = 0
            var finished = 0
            func enqueue() {
                guard next < total else { return }
                let idx = next
                next += 1
                let evalCase = corpus.cases[idx]
                group.addTask { (idx, await engine.correct(text: evalCase.text)) }
            }
            for _ in 0..<min(concurrency, total) { enqueue() }
            for await (idx, output) in group {
                outputs[idx] = output
                finished += 1
                if finished % 10 == 0 || finished == total {
                    print("  …\(finished)/\(total)")
                }
                enqueue()
            }
        }
        let finalOutputs = outputs.map { $0! }

        let report = score(corpus: corpus, engineName: engine.name, outputs: finalOutputs)
        printSummary(report)

        if let outPath {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let json = try? encoder.encode(report) {
                try? json.write(to: URL(fileURLWithPath: outPath))
                print("Report written to \(outPath)")
            }
        }
    }
}
