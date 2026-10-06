import Foundation
import LlamaCore
import PolisherCore

/// Dev smoke test for the embedded engine (M6 phase 2).
/// Loads a GGUF in-process and runs one greedy completion, printing
/// load time and completion latency (the <1s gate).
///
/// Usage:
///   swift run LlamaSmoke [--model <path.gguf>] [--tokens N] [prompt...]
/// Without --model, scans ~/.cache/huggingface/hub like the app does.
@main
struct LlamaSmoke {
    static func main() async {
        let args = CommandLine.arguments
        func flag(_ name: String) -> String? {
            guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
            return args[i + 1]
        }

        let modelURL: URL
        if let p = flag("--model") {
            modelURL = URL(fileURLWithPath: p)
        } else if let found = LlamaCore.discoverGGUF() {
            modelURL = found
        } else {
            printErr("no model: pass --model <gguf> or leave a GGUF in ~/.cache/huggingface/hub\n")
            exit(1)
        }

        let maxTokens = Int(flag("--tokens") ?? "") ?? 32
        let skipValues = Set([flag("--model"), flag("--tokens")].compactMap { $0 })
        let promptWords = args.dropFirst().filter {
            !$0.hasPrefix("--") && !skipValues.contains($0)
        }
        let prompt = promptWords.isEmpty ? "The quick brown fox jumps over the lazy" : promptWords.joined(separator: " ")

        let core = LlamaCore()
        print("model: \(modelURL.lastPathComponent)")

        let t0 = Date()
        var lastPct = -1
        for await p in await core.loadModel(at: modelURL) {
            let pct = Int(p * 100)
            if pct != lastPct {
                lastPct = pct
                print("\rloading… \(pct)%", terminator: "")
                fflush(stdout)
            }
        }
        print("")
        switch await core.loadState {
        case .ready:
            print(String(format: "loaded in %.1fs", Date().timeIntervalSince(t0)))
        case .failed(let why):
            printErr("load failed: \(why)\n")
            exit(1)
        default:
            printErr("unexpected load state\n")
            exit(1)
        }

        // Diagnostic: print the model's raw chat template (runs before
        // the drift gate, so it works even when the template drifted).
        if args.contains("--dump-template") {
            if let t = await core.chatTemplateString() {
                print("=== raw chat template ===")
                print(t)
                print("=== end template ===")
            } else {
                print("no chat template in model")
            }
            return
        }

        // Phase 3 drift check: the GGUF's own chat template must match the
        // hardcoded Gemma format. Mismatch -> the engine layer falls back
        // to HTTP (never generate with the wrong format).
        let templateOK = await core.chatTemplateOK
        print("chat template drift check: \(templateOK ? "OK" : "DRIFTED")")
        if !templateOK {
            printErr("template drifted — embedded check() must not run\n")
            exit(1)
        }

        do {
            if args.contains("--bench") {
                try await core.bench()
                return
            }
            // Phase 3 gate: grammar-constrained check() whose output
            // parseEditsJSON accepts. Oxford-comma case:
            // "I bought apples, bananas and cherries." ->
            // one edit: "bananas and cherries" -> "bananas, and cherries".
            if let checkText = flag("--check") {
                let system = buildGrammarSystemPrompt(
                    dictionary: [],
                    customInstruction: "Always use Oxford commas.")
                let c0 = Date()
                let raw = try await core.checkJSON(systemPrompt: system, text: checkText)
                let ms = Date().timeIntervalSince(c0) * 1000
                print("raw JSON (\(Int(ms)) ms): \(raw)")
                guard let edits = parseEditsJSON(raw) else {
                    print("CHECK FAIL: parseEditsJSON rejected the output")
                    exit(1)
                }
                print("parsed \(edits.count) edit(s):")
                for e in edits {
                    print("  \"\(e.original)\" -> \"\(e.replacement)\" [\(e.type)]")
                }
                print("CHECK PASS: valid edits JSON")
                return
            }
            let c0 = Date()
            let out = try await core.complete(prompt: prompt, maxTokens: maxTokens)
            let ms = Date().timeIntervalSince(c0) * 1000
            print("completion (\(Int(ms)) ms): \(out)")
            print(ms < 1000 ? "GATE PASS (<1s)" : "GATE FAIL (>=1s)")
        } catch {
            printErr("completion failed: \(error.localizedDescription)\n")
            exit(1)
        }
    }
}

private func printErr(_ s: String) {
    FileHandle.standardError.write(Data(s.utf8))
}
