// Host-only reference for the first greedy Qwen token and its raw logits.
#include <algorithm>
#include <array>
#include <cstdio>
#include <memory>

#include "llama.h"

int main(int argc, char **argv)
{
    if (argc != 3) {
        std::fprintf(stderr, "usage: %s MODEL.gguf LOGITS.f32\n", argv[0]);
        return 1;
    }
    llama_backend_init();
    auto model_params = llama_model_default_params();
    model_params.n_gpu_layers = 0;
    std::unique_ptr<llama_model, decltype(&llama_model_free)> model(
        llama_model_load_from_file(argv[1], model_params), llama_model_free);
    if (!model) return 2;
    auto context_params = llama_context_default_params();
    context_params.n_ctx = 128;
    context_params.n_threads = context_params.n_threads_batch = 1;
    std::unique_ptr<llama_context, decltype(&llama_free)> context(
        llama_init_from_model(model.get(), context_params), llama_free);
    if (!context) return 2;

    constexpr char prompt[] = "The capital of France is";
    const llama_vocab *vocab = llama_model_get_vocab(model.get());
    std::array<llama_token, 128> tokens;
    int count = llama_tokenize(vocab, prompt, sizeof(prompt) - 1, tokens.data(),
                               tokens.size(), false, false);
    if (count < 1) return 3;
    std::printf("Prompt: %s\nPrompt token IDs:", prompt);
    for (int i = 0; i < count; ++i) std::printf(" %d", tokens[i]);
    std::puts("");

    if (llama_decode(context.get(), llama_batch_get_one(tokens.data(), count)) != 0) return 3;
    const float *logits = llama_get_logits_ith(context.get(), -1);
    int size = llama_vocab_n_tokens(vocab);
    if (!logits || size < 1) return 3;
    auto best = static_cast<llama_token>(std::max_element(logits, logits + size) - logits);
    char piece[128];
    int length = llama_token_to_piece(vocab, best, piece, sizeof(piece), 0, false);
    if (length < 0) return 3;
    std::printf("Greedy token: %d (%.*s), logit %.9g\n", best, length, piece, logits[best]);

    std::FILE *out = std::fopen(argv[2], "wb");
    if (!out) return 4;
    auto written = std::fwrite(logits, sizeof(float), size, out);
    int closed = std::fclose(out);
    if (written != static_cast<size_t>(size) || closed != 0) return 4;
    std::printf("Wrote %d float32 logits\n", size);
    return 0;
}
