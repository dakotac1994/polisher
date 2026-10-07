import llama
import Foundation

/// Errors from the embedded engine.
public enum LlamaError: Error, LocalizedError {
    case notLoaded
    case loadFailed(String)
    case tokenizeFailed
    case decodeFailed
    case grammarFailed(String)
    case samplerFailed(String)

    public var errorDescription: String? {
        switch self {
        case .notLoaded: return "Model not loaded"
        case .loadFailed(let why): return "Model load failed: \(why)"
        case .tokenizeFailed: return "Tokenization failed"
        case .decodeFailed: return "Decode failed"
        case .grammarFailed(let why): return "Grammar setup failed: \(why)"
        case .samplerFailed(let why): return "Sampler setup failed: \(why)"
        }
    }
}

/// Thin Swift wrapper over the embedded llama.cpp C API (M6).
///
/// All opaque llama.cpp handles live inside this actor: `llama_context`
/// is not thread-safe, so the actor's serialized executor is the
/// synchronization. `OpaquePointer`s never escape actor isolation.
/// `llama_backend_init()` is process-global — it runs once.
///
/// `llama_decode` blocks the calling thread (~50–200 ms). It runs on the
/// actor's executor directly (same as upstream's LibLlama.swift);
/// inference is strictly serial, one request at a time. This is fine for
/// a personal writing tool; revisit if concurrent inference is ever needed.
public actor LlamaCore {
    // Opaque llama.cpp handles. Not Sendable — they never leave the actor.
    private var model: OpaquePointer?    // llama_model *
    private var context: OpaquePointer?  // llama_context *
    private var vocab: OpaquePointer?    // llama_vocab * (borrowed from the model)
    private var backendReady = false
    private var nPast: Int32 = 0

    public enum LoadState: Sendable {
        case idle
        case loading
        case ready
        case failed(String)
    }
    public private(set) var loadState: LoadState = .idle

    /// 0.0–1.0 progress of the current/last load. For status reporting.
    public private(set) var loadProgress: Double = 0

    /// Filename of the loaded GGUF (e.g. "gemma-4-e2b-q8_0.gguf").
    public private(set) var loadedModelName: String = ""

    public init() {}

    // MARK: - Backend

    /// Process-global init. Idempotent; safe to call repeatedly.
    public func ensureBackend() {
        if !backendReady {
            llama_backend_init()
            backendReady = true
        }
    }

    public func systemInfo() -> String {
        ensureBackend()
        return String(cString: llama_print_system_info())
    }

    // MARK: - Model discovery

    /// Best local GGUF, if any. Mirrors the app's discovery ranking:
    /// prefers E4B over E2B, Q4 quants over Q8, skips projector (mmproj)
    /// and draft (mtp) files.
    public static func discoverGGUF() -> URL? {
        let hub = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".cache/huggingface/hub")
        guard let repos = try? FileManager.default.contentsOfDirectory(at: hub, includingPropertiesForKeys: nil) else {
            return nil
        }
        var candidates: [URL] = []
        for repo in repos where repo.lastPathComponent.lowercased().contains("gemma-4") {
            let snapshots = repo.appendingPathComponent("snapshots")
            guard let revs = try? FileManager.default.contentsOfDirectory(at: snapshots, includingPropertiesForKeys: nil) else { continue }
            for rev in revs {
                guard let files = try? FileManager.default.contentsOfDirectory(at: rev, includingPropertiesForKeys: nil) else { continue }
                for file in files where file.pathExtension.lowercased() == "gguf" {
                    let name = file.lastPathComponent.lowercased()
                    if name.hasPrefix("mmproj") || name.hasPrefix("mtp") { continue }
                    candidates.append(file)
                }
            }
        }
        func score(_ url: URL) -> Int {
            let name = url.lastPathComponent.lowercased()
            var s = 0
            if name.contains("e4b") { s += 100 }
            if name.contains("q4") { s += 40 } else if name.contains("q8") { s += 10 }
            if name.contains("e2b") { s += 20 }
            return s
        }
        return candidates.sorted { score($0) > score($1) }.first
    }

    // MARK: - Loading

    /// Box for the C progress callback. The continuation is thread-safe;
    /// the callback fires on the loader thread during the blocking load.
    private final class ProgressSink: @unchecked Sendable {
        let continuation: AsyncStream<Double>.Continuation
        init(_ c: AsyncStream<Double>.Continuation) { continuation = c }
    }

    private struct LoadedHandles: @unchecked Sendable {
        var model: OpaquePointer
        var context: OpaquePointer
        var vocab: OpaquePointer
        /// Runtime chat-template drift check (phase 3): the model's own
        /// template must contain Gemma 4's `<|turn>` marker, matching
        /// the hardcoded format in `LlamaChat.formatChat`.
        var templateOK: Bool
        var modelName: String
    }

    /// Result of the drift check. When false, the engine layer must fall
    /// back to HTTP rather than generating with a mismatched format.
    public private(set) var chatTemplateOK = false

    /// Load a GGUF. Returns immediately with a progress stream (0.0–1.0);
    /// the blocking load runs on a background thread. Failures surface
    /// via `loadState` (`.failed`).
    public func loadModel(at url: URL) -> AsyncStream<Double> {
        let (stream, continuation) = AsyncStream<Double>.makeStream()
        loadState = .loading
        let sink = Unmanaged.passRetained(ProgressSink(continuation))
        Task.detached(priority: .userInitiated) { [weak self] in
            let sinkValue = sink.takeRetainedValue()
            let result = Self.blockingLoad(url: url, sink: sinkValue)
            await self?.finishLoad(result)
            // Terminate the progress stream. Without this, `for await`
            // consumers hang forever even after progress reaches 100%.
            sinkValue.continuation.yield(1.0)
            sinkValue.continuation.finish()
        }
        return stream
    }

    /// Ensure a model is loaded, starting a background load on first use.
    /// Safe to call repeatedly and concurrently (actor-serialized): the
    /// first caller starts the load, others wait for an in-progress one.
    /// When this returns, `loadState` is `.ready` or `.failed`.
    public func ensureLoaded() async {
        switch loadState {
        case .idle:
            guard let url = Self.discoverGGUF() else {
                loadState = .failed("No GGUF found in ~/.cache/huggingface/hub")
                return
            }
            loadProgress = 0
            let stream = loadModel(at: url) // sets .loading
            for await p in stream { loadProgress = p }
        case .loading:
            // Another task started the load; wait for it to finish.
            while case .loading = loadState {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        case .ready, .failed:
            break
        }
    }

    /// Runs off-actor. Never touches actor state.
    private static func blockingLoad(url: URL, sink: ProgressSink) -> Result<LoadedHandles, LlamaError> {
        llama_backend_init()

        var mparams = llama_model_default_params()
        mparams.n_gpu_layers = -1 // all layers to Metal (critical for the <1s bar)
        // Progress callback: non-capturing closure -> C function pointer.
        // The sink outlives the load by construction (released after return).
        mparams.progress_callback = { progress, userData in
            if let userData {
                Unmanaged<ProgressSink>.fromOpaque(userData).takeUnretainedValue()
                    .continuation.yield(Double(progress))
            }
            return true
        }
        mparams.progress_callback_user_data = Unmanaged.passUnretained(sink).toOpaque()

        guard let model = llama_model_load_from_file(url.path, mparams) else {
            return .failure(.loadFailed("llama_model_load_from_file returned NULL"))
        }
        guard let vocab = llama_model_get_vocab(model) else {
            llama_model_free(model)
            return .failure(.loadFailed("model has no vocabulary"))
        }
        var cparams = llama_context_default_params()
        // Match llama-server's default: 4096 (was 8192). Halves KV memory;
        // tests whether context size explains the per-token gap vs server.
        cparams.n_ctx = 4096
        guard let context = llama_init_from_model(model, cparams) else {
            llama_model_free(model)
            return .failure(.loadFailed("llama_init_from_model returned NULL"))
        }
        // Phase 3 drift check: the GGUF's own chat template must contain
        // Gemma 4's `<|turn>` marker, matching `LlamaChat.formatChat`.
        // A null template also counts as drift.
        let templateOK: Bool = {
            guard let cstr = llama_model_chat_template(model, nil) else { return false }
            return String(cString: cstr).contains("<|turn>")
        }()
        return .success(LoadedHandles(model: model, context: context, vocab: vocab, templateOK: templateOK, modelName: url.lastPathComponent))
    }

    private func finishLoad(_ result: Result<LoadedHandles, LlamaError>) {
        close() // drop any previous model; resets state to .idle
        switch result {
        case .success(let h):
            model = h.model
            context = h.context
            vocab = h.vocab
            nPast = 0
            chatTemplateOK = h.templateOK
            loadedModelName = h.modelName
            loadProgress = 1.0
            loadState = .ready
        case .failure(let why):
            loadState = .failed(why.localizedDescription)
        }
    }

    /// Free model + context. The engine is process-lifetime; call this
    /// for explicit teardown (e.g. switching models).
    public func close() {
        if let context { llama_free(context) }
        if let model { llama_model_free(model) }
        self.context = nil
        self.model = nil
        self.vocab = nil
        nPast = 0
        chatTemplateOK = false
        loadProgress = 0
        loadedModelName = ""
        loadState = .idle
    }

    // MARK: - Inference

    private func tokenize(_ text: String, vocab: OpaquePointer) throws -> [llama_token] {
        // Worst case: ~1 token per byte; +16 headroom for BOS etc.
        let nMax = Int32(text.utf8.count + 16)
        var tokens = [llama_token](repeating: 0, count: Int(nMax))
        let n = text.withCString { cstr in
            llama_tokenize(vocab, cstr, Int32(text.utf8.count), &tokens, nMax, true, true)
        }
        guard n >= 0 else { throw LlamaError.tokenizeFailed }
        return Array(tokens.prefix(Int(n)))
    }

    private func decode(tokens: [llama_token], context: OpaquePointer) throws {
        var batch = llama_batch_init(Int32(tokens.count), 0, 1)
        defer { llama_batch_free(batch) }
        batch.n_tokens = Int32(tokens.count) // init leaves this at 0; decode needs the count
        for (i, t) in tokens.enumerated() {
            batch.token[i] = t
            batch.pos[i] = nPast + Int32(i)
            batch.n_seq_id[i] = 1
            batch.seq_id[i]![0] = 0
            batch.logits[i] = (i == tokens.count - 1) ? 1 : 0
        }
        guard llama_decode(context, batch) == 0 else { throw LlamaError.decodeFailed }
        nPast += Int32(tokens.count)
    }

    private func pieceBytes(token: llama_token, vocab: OpaquePointer, into out: inout [UInt8]) {
        // 32 bytes covers any single piece; bytes accumulate and decode
        // once at the end, so split UTF-8 sequences are never an issue.
        var buf = [CChar](repeating: 0, count: 32)
        let n = buf.withUnsafeMutableBufferPointer { b in
            llama_token_to_piece(vocab, token, b.baseAddress, 32, 0, false)
        }
        if n > 0 {
            out.append(contentsOf: buf.prefix(Int(n)).map { UInt8(bitPattern: $0) })
        }
    }

    /// Shared token loop: sample → EOG check → decode, until maxTokens.
    /// The caller owns the sampler chain (greedy for `complete`,
    /// grammar-constrained for `checkJSON`).
    private func generate(chain: UnsafeMutablePointer<llama_sampler>, context: OpaquePointer,
                          vocab: OpaquePointer, maxTokens: Int) throws -> String {
        var outBytes: [UInt8] = []
        var generated = 0
        while generated < maxTokens {
            let token = llama_sampler_sample(chain, context, -1)
            if llama_vocab_is_eog(vocab, token) { break }
            pieceBytes(token: token, vocab: vocab, into: &outBytes)
            try decode(tokens: [token], context: context)
            generated += 1
        }
        return String(decoding: outBytes, as: UTF8.self)
    }

    /// Greedy sampler chain: temp(0.0) -> dist. The caller frees it.
    private func makeGreedyChain() throws -> UnsafeMutablePointer<llama_sampler> {
        guard let chain = llama_sampler_chain_init(llama_sampler_chain_default_params()) else {
            throw LlamaError.samplerFailed("llama_sampler_chain_init returned NULL")
        }
        llama_sampler_chain_add(chain, llama_sampler_init_temp(0.0))
        llama_sampler_chain_add(chain, llama_sampler_init_dist(1234))
        return chain
    }

    /// Grammar-constrained chain for `check()`: the GBNF edits grammar
    /// prunes invalid tokens first, then greedy picks the best valid one.
    /// Throws if the chain or grammar doesn't construct (fail loud, not wrong).
    private func makeGrammarChain(vocab: OpaquePointer) throws -> UnsafeMutablePointer<llama_sampler> {
        guard let chain = llama_sampler_chain_init(llama_sampler_chain_default_params()) else {
            throw LlamaError.samplerFailed("llama_sampler_chain_init returned NULL")
        }
        guard let grammar = llama_sampler_init_grammar(vocab, LlamaChat.editsGrammar, "root") else {
            llama_sampler_free(chain)
            throw LlamaError.grammarFailed("llama_sampler_init_grammar returned NULL")
        }
        llama_sampler_chain_add(chain, grammar)
        llama_sampler_chain_add(chain, llama_sampler_init_temp(0.0))
        llama_sampler_chain_add(chain, llama_sampler_init_dist(1234))
        return chain
    }

    /// Greedy single-turn completion. `prompt` is used as-is (use
    /// `LlamaChat.formatChat` for chat prompts); returns the generated
    /// text only, up to `maxTokens` tokens. Fresh KV cache per call.
    public func complete(prompt: String, maxTokens: Int) async throws -> String {
        guard let model, let context, let vocab else { throw LlamaError.notLoaded }
        _ = model // (kept alive by context)

        // LLAMA_TIMING=1 prints a stderr breakdown (prompt vs generation).
        let timing = ProcessInfo.processInfo.environment["LLAMA_TIMING"] != nil
        let t0 = Date()

        // Fresh conversation: reset sequence state. Use data=false (metadata
        // only) — data=true tears down Metal buffers and was implicated in
        // per-token slowness; stale KV beyond nPast is never read anyway
        // because attention is causal and nPast restarts at 0.
        llama_memory_clear(llama_get_memory(context), false)
        nPast = 0

        let chain = try makeGreedyChain()
        defer { llama_sampler_free(chain) }

        let promptTokens = try tokenize(prompt, vocab: vocab)
        guard !promptTokens.isEmpty else { return "" }
        try decode(tokens: promptTokens, context: context)
        let tPrompt = Date()

        let out = try generate(chain: chain, context: context, vocab: vocab, maxTokens: maxTokens)
        if timing {
            let promptMs = tPrompt.timeIntervalSince(t0) * 1000
            let genMs = Date().timeIntervalSince(tPrompt) * 1000
            fputs(String(format: "[timing] prompt_decode=%.0fms gen_total=%.0fms\n",
                         promptMs, genMs), stderr)
        }
        return out
    }

    /// Grammar-constrained `check()`: formats a Gemma chat prompt and
    /// generates JSON matching `LlamaChat.editsGrammar`, parsed
    /// downstream by `parseEditsJSON` (unchanged). Returns the raw JSON.
    public func checkJSON(systemPrompt: String, text: String, maxTokens: Int = 512) async throws -> String {
        guard let model, let context, let vocab else { throw LlamaError.notLoaded }
        _ = model // (kept alive by context)

        llama_memory_clear(llama_get_memory(context), false)
        nPast = 0

        let prompt = LlamaChat.formatChat(system: systemPrompt, user: text)
        let promptTokens = try tokenize(prompt, vocab: vocab)
        guard !promptTokens.isEmpty else { return "" }
        try decode(tokens: promptTokens, context: context)

        let chain = try makeGrammarChain(vocab: vocab)
        defer { llama_sampler_free(chain) }

        return try generate(chain: chain, context: context, vocab: vocab, maxTokens: maxTokens)
    }

    /// Raw chat template string from the model (nil when the model has
    /// none). Used by `--dump-template` and the drift check.
    public func chatTemplateString() -> String? {
        guard let model else { return nil }
        guard let cstr = llama_model_chat_template(model, nil) else { return nil }
        return String(cString: cstr)
    }

    /// Micro-benchmark: isolates batch decode vs single-token decode vs
    /// sampler cost. Prints to stderr. Used to chase the 1.9 tok/s mystery.
    public func bench() async throws {
        guard let context, let vocab else { throw LlamaError.notLoaded }

        let toks = try tokenize("The quick brown fox jumps over the lazy dog", vocab: vocab)
        let ten = Array(toks.prefix(10))
        guard ten.count == 10 else { throw LlamaError.tokenizeFailed }

        // 1. Batched decode: 10 tokens, 3 reps (fresh KV each rep).
        var tBatch: Double = 0
        for _ in 0..<3 {
            llama_memory_clear(llama_get_memory(context), true)
            nPast = 0
            let t0 = Date()
            try decode(tokens: ten, context: context)
            tBatch += Date().timeIntervalSince(t0) * 1000
        }

        // 2. Single-token decodes: 20 reps (fresh KV each rep, no sampler).
        var tSingle: Double = 0
        for _ in 0..<20 {
            llama_memory_clear(llama_get_memory(context), true)
            nPast = 0
            let t0 = Date()
            try decode(tokens: [ten[0]], context: context)
            tSingle += Date().timeIntervalSince(t0) * 1000
        }

        // 2b. Accumulating KV: clear once, then 10 sequential single-token
        // decodes (no clear between). Prints per-iteration ms to see growth.
        llama_memory_clear(llama_get_memory(context), true)
        nPast = 0
        var accTimes: [String] = []
        for _ in 0..<10 {
            let t0 = Date()
            try decode(tokens: [ten[0]], context: context)
            accTimes.append(String(format: "%.0f", Date().timeIntervalSince(t0) * 1000))
        }

        // 3. Sampler only: decode once for logits, then 20 samples (no decode).
        llama_memory_clear(llama_get_memory(context), true)
        nPast = 0
        try decode(tokens: ten, context: context)
        let chain = llama_sampler_chain_init(llama_sampler_chain_default_params())
        defer { llama_sampler_free(chain) }
        llama_sampler_chain_add(chain, llama_sampler_init_temp(0.0))
        llama_sampler_chain_add(chain, llama_sampler_init_dist(1234))
        let tS0 = Date()
        for _ in 0..<20 {
            _ = llama_sampler_sample(chain, context, -1)
        }
        let tSample = Date().timeIntervalSince(tS0) * 1000

        fputs(String(format: "[bench] batch10=%.1fms/call single1=%.1fms/call sampler=%.1fms/call\n",
                     tBatch / 3, tSingle / 20, tSample / 20), stderr)
        fputs("[bench] accum_kv_ms_per_iter: \(accTimes.joined(separator: ","))\n", stderr)
    }
}
