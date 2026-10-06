import llama
import Foundation

/// Thin Swift wrapper over the embedded llama.cpp C API (M6).
///
/// All opaque llama.cpp handles live inside this actor: `llama_context`
/// is not thread-safe, so the actor's serialized executor is the
/// synchronization. `OpaquePointer`s never escape actor isolation.
/// `llama_backend_init()` is process-global — it runs once and is never
/// freed for the resident model.
public actor LlamaCore {
    private var backendReady = false

    public init() {}

    /// Process-global init. Idempotent; safe to call repeatedly.
    public func ensureBackend() {
        if !backendReady {
            llama_backend_init()
            backendReady = true
        }
    }

    /// e.g. "AVX2=1 | F16C=1 | ..." — proves the C API is reachable.
    public func systemInfo() -> String {
        ensureBackend()
        return String(cString: llama_print_system_info())
    }
}
