import Foundation

/// Gemma chat formatting + GBNF grammars (M6 phase 3).
///
/// The prebuilt XCFramework ships `llama.h` but not `common/chat.h`, so
/// the chat template is hardcoded here in Swift. LlamaCore runs a
/// runtime drift check at load time (the model's template must contain
/// the `<|turn>` marker); on mismatch the engine layer falls back to
/// HTTP rather than generating with the wrong format.
///
/// NOTE: Gemma 4 uses `<|turn>role\n…<turn|>` markers — NOT Gemma 2/3's
/// `<start_of_turn>`/`<end_of_turn>`. The drift check caught this.
public enum LlamaChat {
    /// Gemma 4 chat format (from the model's canonical Jinja template):
    /// `<|turn>user\n{content}<turn|>\n<|turn>model\n`.
    /// Gemma has no system role, so a system prompt folds into the first
    /// user turn — the same convention llama-server uses here.
    /// BOS is added by the tokenizer (`add_special=true`), not here.
    public static func formatChat(system: String, user: String) -> String {
        let block = system.isEmpty ? user : system + "\n\n" + user
        return "<|turn>user\n\(block)<turn|>\n<|turn>model\n"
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
