import Foundation

/// Gemma chat formatting + GBNF grammars (M6 phase 3).
///
/// The prebuilt XCFramework ships `llama.h` but not `common/chat.h`, so
/// the chat template is hardcoded here in Swift. LlamaCore runs a
/// runtime drift check at load time (`llama_model_chat_template()` must
/// contain `start_of_turn`); on mismatch the engine layer falls back to
/// HTTP rather than generating with the wrong format.
public enum LlamaChat {
    /// Gemma 4 chat format. Gemma has no system role, so a system prompt
    /// folds into the first user turn — the same convention llama-server
    /// uses for this model family.
    public static func formatChat(system: String, user: String) -> String {
        let block = system.isEmpty ? user : system + "\n\n" + user
        return "<start_of_turn>user\n\(block)<end_of_turn>\n<start_of_turn>model\n"
    }

    /// GBNF grammar constraining `check()` output to exactly
    /// `{"edits":[{"original":"…","replacement":"…","type":"…"}]}`.
    /// Parsed downstream by `parseEditsJSON` (unchanged).
    ///
    /// Notes on the llama.cpp GBNF dialect used here:
    /// - `root` is the required start-rule name.
    /// - `\"` / `\\` are escapes inside string literals and char classes.
    /// - `ws` admits spaces only (no tabs/newlines) — JSON stays valid
    ///   and the grammar has no exotic escapes to get wrong.
    public static let editsGrammar = #"""
    root ::= "{" ws "\"edits\"" ws ":" ws "[" ws (edit (ws "," ws edit)*)? ws "]" ws "}"
    edit ::= "{" ws "\"original\"" ws ":" ws string ws "," ws "\"replacement\"" ws ":" ws string ws "," ws "\"type\"" ws ":" ws string ws "}"
    string ::= "\"" ([^"\\] | "\\" (["\\/bfnrt] | "u" [0-9a-fA-F] [0-9a-fA-F] [0-9a-fA-F] [0-9a-fA-F]))* "\""
    ws ::= " "*
    """#
}
