#ifndef LLAMA_BRIDGE_H
#define LLAMA_BRIDGE_H

#include <stdint.h>

/// Opaque model+context handle. 0 = init failed (see last_error).
int64_t llama_bridge_init(const char * gguf_path, int32_t n_ctx);

/// Single-turn chat completion using the model's built-in chat template.
/// temp <= 0 means greedy (deterministic). Returns heap string the caller
/// must release with llama_bridge_free_string(). Never NULL ("" on error).
char * llama_bridge_generate(int64_t handle, const char * system,
                             const char * user, int32_t max_tokens,
                             float temp);

/// Plain continuation (no chat template) for autocomplete ghosts.
char * llama_bridge_complete(int64_t handle, const char * prefix,
                             int32_t max_tokens, float temp);

void llama_bridge_free_string(char * s);
void llama_bridge_free(int64_t handle);
const char * llama_bridge_last_error(void);

#endif
