// Minimal single-model llama.cpp bridge for Polisher (M6).
//
// One model + one context per handle. Polisher issues serial requests
// (debounced UI), so no concurrent decode on the same handle — callers
// serialize via Swift actor. Keeps the C surface tiny: init / generate /
// complete / free.

#include "llama_bridge.h"
#include "llama.h"

#include <stdlib.h>
#include <string.h>
#include <stdio.h>

#define MAX_HANDLES 4

typedef struct {
    int in_use;
    struct llama_model * model;
    struct llama_context * ctx;
    int32_t n_ctx;
} bridge_handle_t;

static bridge_handle_t g_handles[MAX_HANDLES];
static char g_last_error[1024];
static char g_loader_log[4096];

static void set_error(const char * msg) {
    snprintf(g_last_error, sizeof(g_last_error), "%s", msg ? msg : "unknown");
}

// Capture llama.cpp loader diagnostics (goes to stderr by default,
// invisible inside the app). Ring-kept, surfaced on load failure.
static void bridge_log_cb(enum ggml_log_level level, const char * text, void * user_data) {
    (void)level; (void)user_data;
    if (!text) return;
    size_t have = strlen(g_loader_log);
    size_t add = strlen(text);
    if (have + add + 1 >= sizeof(g_loader_log)) {
        // Drop oldest half to make room.
        size_t half = sizeof(g_loader_log) / 2;
        memmove(g_loader_log, g_loader_log + half, sizeof(g_loader_log) - half);
        g_loader_log[sizeof(g_loader_log) - 1] = '\0';
        have = strlen(g_loader_log);
        add = strlen(text);
    }
    if (have + add + 1 < sizeof(g_loader_log)) strcat(g_loader_log, text);
}

const char * llama_bridge_last_error(void) { return g_last_error; }

int64_t llama_bridge_init(const char * gguf_path, int32_t n_ctx) {
    if (!gguf_path || !gguf_path[0]) { set_error("empty GGUF path"); return 0; }
    // One-time backend init (Metal/CPU). The CLI/server do this in
    // common_init; without it model load fails.
    static int backend_ready = 0;
    if (!backend_ready) {
        llama_log_set(bridge_log_cb, NULL);
        llama_backend_init();
        backend_ready = 1;
    }
    g_loader_log[0] = '\0';
    int slot = -1;
    for (int i = 0; i < MAX_HANDLES; i++) {
        if (!g_handles[i].in_use) { slot = i; break; }
    }
    if (slot < 0) { set_error("too many open handles"); return 0; }

    struct llama_model_params mparams = llama_model_default_params();
    mparams.n_gpu_layers = 999; // offload all to Metal
    struct llama_model * model = llama_model_load_from_file(gguf_path, mparams);
    if (!model) {
        // Surface the tail of the loader log so Swift can report why.
        // Prefer the actual error line if present, else the log tail.
        const char * err = strstr(g_loader_log, "error");
        if (!err) err = strstr(g_loader_log, "failed");
        if (!err) err = strstr(g_loader_log, "unsupported");
        if (!err) err = strstr(g_loader_log, "invalid");
        if (!err) {
            err = g_loader_log;
            size_t n = strlen(err);
            if (n > 700) err += n - 700;
        }
        snprintf(g_last_error, sizeof(g_last_error), "load failed: %.700s", err);
        return 0;
    }

    struct llama_context_params cparams = llama_context_default_params();
    cparams.n_ctx = n_ctx > 0 ? (uint32_t)n_ctx : 8192;
    cparams.n_threads = 8;
    cparams.n_threads_batch = 8;
    cparams.flash_attn_type = LLAMA_FLASH_ATTN_TYPE_ENABLED;
    struct llama_context * ctx = llama_init_from_model(model, cparams);
    if (!ctx) {
        llama_model_free(model);
        set_error("llama_init_from_model failed");
        return 0;
    }

    g_handles[slot].in_use = 1;
    g_handles[slot].model = model;
    g_handles[slot].ctx = ctx;
    g_handles[slot].n_ctx = (int32_t)cparams.n_ctx;
    return (int64_t)(slot + 1);
}

// Decode one prompt token array, then sample up to max_tokens.
// out_cap bounds the output buffer. Returns generated length.
static int run_decode(struct llama_context * ctx,
                      const struct llama_vocab * vocab,
                      const llama_token * prompt, int n_prompt,
                      int32_t max_tokens, float temp,
                      char * out, int out_cap) {
    struct llama_batch batch = llama_batch_get_one(prompt, n_prompt);
    if (llama_decode(ctx, batch) != 0) { set_error("prompt decode failed"); return -1; }

    struct llama_sampler_chain_params sparams = llama_sampler_chain_default_params();
    struct llama_sampler * smpl = llama_sampler_chain_init(sparams);
    if (temp <= 0.0f) {
        llama_sampler_chain_add(smpl, llama_sampler_init_greedy());
    } else {
        llama_sampler_chain_add(smpl, llama_sampler_init_temp(temp));
        llama_sampler_chain_add(smpl, llama_sampler_init_dist(1337));
    }

    int n_cur = n_prompt;
    int n_ctx = llama_n_ctx(ctx);
    int out_len = 0;
    char piece[64];

    for (int i = 0; i < max_tokens; i++) {
        if (n_cur >= n_ctx) break;
        llama_token tok = llama_sampler_sample(smpl, ctx, -1);
        if (llama_vocab_is_eog(vocab, tok)) break;
        int n = llama_token_to_piece(vocab, tok, piece, sizeof(piece), 0, true);
        if (n < 0) break;
        if (out_len + n >= out_cap - 1) break;
        memcpy(out + out_len, piece, (size_t)n);
        out_len += n;
        llama_batch next = llama_batch_get_one(&tok, 1);
        if (llama_decode(ctx, next) != 0) break;
        n_cur++;
    }
    out[out_len] = '\0';
    llama_sampler_free(smpl);
    // NOTE: batch from llama_batch_get_one wraps our stack token array —
    // it owns no heap memory and must NOT be passed to llama_batch_free
    // (that aborts: "pointer being freed was not allocated"). Only
    // llama_batch_init batches need freeing.
    (void)batch;
    return out_len;
}

static char * run_chat(int64_t handle, const char * system, const char * user,
                       const char * plain_prefix, int32_t max_tokens, float temp) {
    if (handle < 1 || handle > MAX_HANDLES || !g_handles[handle - 1].in_use) {
        set_error("bad handle");
        char * e = malloc(1); if (e) e[0] = '\0'; return e;
    }
    bridge_handle_t * h = &g_handles[handle - 1];

    char * out = malloc(8192);
    if (!out) return NULL;
    out[0] = '\0';

    char prompt_buf[16384];
    int n_prompt = 0;
    llama_token tok_buf[4096];
    const struct llama_vocab * vocab = llama_model_get_vocab(h->model);
    if (!vocab) { set_error("no vocab"); return out; }

    if (plain_prefix) {
        // Autocomplete path: raw continuation, no chat template.
        n_prompt = llama_tokenize(vocab, plain_prefix, (int)strlen(plain_prefix),
                                  tok_buf, 4096, true, true);
        if (n_prompt <= 0) { set_error("tokenize failed"); return out; }
    } else {
        // Chat path: model-native template (Gemma IT) via metadata.
        struct llama_chat_message msgs[2];
        msgs[0].role = "system";
        msgs[0].content = system ? system : "";
        msgs[1].role = "user";
        msgs[1].content = user ? user : "";
        const char * tmpl = llama_model_chat_template(h->model, NULL);
        int m = llama_chat_apply_template(tmpl, msgs, 2, true,
                                          prompt_buf, sizeof(prompt_buf));
        if (m < 0 || m >= (int)sizeof(prompt_buf)) { set_error("chat template failed"); return out; }
        n_prompt = llama_tokenize(vocab, prompt_buf, m, tok_buf, 4096, true, true);
        if (n_prompt <= 0) { set_error("tokenize failed"); return out; }
    }

    if (run_decode(h->ctx, vocab, tok_buf, n_prompt,
                   max_tokens > 0 ? max_tokens : 256, temp, out, 8192) < 0) {
        // out already "" ; error recorded
    }
    llama_memory_clear(llama_get_memory(h->ctx), true);
    return out;
}

char * llama_bridge_generate(int64_t handle, const char * system,
                             const char * user, int32_t max_tokens,
                             float temp) {
    return run_chat(handle, system, user, NULL, max_tokens, temp);
}

char * llama_bridge_complete(int64_t handle, const char * prefix,
                             int32_t max_tokens, float temp) {
    return run_chat(handle, NULL, NULL, prefix ? prefix : "", max_tokens, temp);
}

void llama_bridge_free_string(char * s) { free(s); }

void llama_bridge_free(int64_t handle) {
    if (handle < 1 || handle > MAX_HANDLES || !g_handles[handle - 1].in_use) return;
    bridge_handle_t * h = &g_handles[handle - 1];
    llama_free(h->ctx);
    llama_model_free(h->model);
    memset(h, 0, sizeof(*h));
}
