/* Qwen2.5 prefill and optional greedy selection over the full vocabulary. */
#include <math.h>
#include <stdint.h>
#include <string.h>

#ifdef QWEN_HOST_REFERENCE
#include <stdio.h>
#include <stdlib.h>
#else
#include "gpu_transfer.h"
#include "sleep.h"
#include "xil_printf.h"
#endif

enum {
    WIDTH = 896, KV = 128, FF = 4864, LAYERS = 24, BLOCK = 32, TILE = 16,
    HEAD_SIZE = 64, HEADS = WIDTH / HEAD_SIZE, KV_HEADS = KV / HEAD_SIZE,
    Q4_BYTES = 18, Q8_BYTES = 34, VOCAB = 151936, CONTEXT = 32,
    LAYER_BYTES = 201567232, PROMPT_MAGIC = 0x51575031, PADDED_PROMPT_MAGIC = 0x51575032,
    MAX_OUTPUT = 10, CACHE_CONTEXT = CONTEXT + MAX_OUTPUT - 1
};
static const uint8_t *model;
static float hidden[WIDTH], norm[WIDTH], q[WIDTH], k[KV], v[KV], attention[WIDTH];
static float gate[FF], up[FF], delta[WIDTH];
static int8_t quant[FF];
static float scales[FF / BLOCK];
float qwen_layer_outputs[LAYERS + 1][WIDTH] __attribute__((aligned(64)));
float qwen_qk_outputs[LAYERS][WIDTH + KV] __attribute__((aligned(64)));
volatile uint32_t qwen_layers_progress __attribute__((aligned(64)));
volatile uint32_t qwen_layers_status __attribute__((aligned(64)));
uint32_t qwen_dot_errors[16] __attribute__((aligned(64)));
#ifdef QWEN_PROMPT
static float keys[LAYERS][CACHE_CONTEXT][KV], values_cache[LAYERS][CACHE_CONTEXT][KV];
float qwen_logits[VOCAB] __attribute__((aligned(64)));
uint32_t qwen_greedy __attribute__((aligned(64)));
volatile uint32_t qwen_tokens_completed __attribute__((aligned(64)));
volatile uint32_t qwen_vocab_groups __attribute__((aligned(64)));
#ifdef QWEN_GENERATE
enum { DECODE_STOP = -1 };
uint32_t qwen_generated_tokens[MAX_OUTPUT] __attribute__((aligned(64)));
volatile uint32_t qwen_generated_count __attribute__((aligned(64)));
volatile uint32_t qwen_embedding_request __attribute__((aligned(64)));
#endif
#endif

#if defined(QWEN_PADDED_PROMPT) && !defined(QWEN_HOST_REFERENCE)
static uint32_t payload_crc(const uint8_t *data, size_t bytes)
{
    uint32_t table[256];
    for (unsigned i = 0; i < 256; ++i) {
        uint32_t entry = i;
        for (unsigned bit = 0; bit < 8; ++bit)
            entry = (entry >> 1) ^ ((entry & 1) ? 0xedb88320u : 0);
        table[i] = entry;
    }
    uint32_t crc = UINT32_MAX;
    while (bytes--)
        crc = table[(crc ^ *data++) & 255] ^ (crc >> 8);
    return crc ^ UINT32_MAX;
}
#endif

static const float *take_floats(unsigned count)
{
    const float *values = (const float *)model;
    model += count * sizeof(float);
    return values;
}

static void rmsnorm(float *out, const float *in, const float *gamma)
{
    float squares = 0.0f;
    for (unsigned i = 0; i < WIDTH; ++i)
        squares += in[i] * in[i];
    float inverse = 1.0f / sqrtf(squares / WIDTH + 1e-6f);
    for (unsigned i = 0; i < WIDTH; ++i)
        out[i] = in[i] * inverse * gamma[i];
}

static void quantize(const float *in, unsigned cols)
{
    for (unsigned g = 0; g < cols / BLOCK; ++g) {
        const float *values = in + g * BLOCK;
        float max = 0.0f;
        for (unsigned i = 0; i < BLOCK; ++i)
            max = fmaxf(max, fabsf(values[i]));
        scales[g] = max / 127.0f;
        float inverse = max ? 127.0f / max : 0.0f;
        for (unsigned i = 0; i < BLOCK; ++i)
            quant[g * BLOCK + i] = (int8_t)roundf(values[i] * inverse);
    }
}

static float weight_scale(const uint8_t *block)
{
    unsigned bits = block[0] | ((unsigned)block[1] << 8);
    int exponent = (bits >> 10) & 31u;
    int mantissa = bits & 1023u;
    float value = ldexpf((float)(mantissa + (exponent ? 1024 : 0)),
                         exponent ? exponent - 25 : -24);
    return bits & 0x8000u ? -value : value;
}

#ifndef QWEN_HOST_REFERENCE
enum { A_ROW = 0, B_ROW = 2, C_WORD = 1024 };
#ifndef QWEN_BOARD_CPU_REFERENCE
static uint32_t a_dma[BLOCK] __attribute__((aligned(64)));
static uint32_t b_dma[TILE * BLOCK] __attribute__((aligned(64)));
static uint32_t c_dma[TILE] __attribute__((aligned(64)));

static int upload_activation(const int8_t *values)
{
    for (unsigned i = 0; i < BLOCK; ++i)
        a_dma[i] = (uint8_t)values[i];
    return scratch_transfer(A_ROW * 64, a_dma, sizeof a_dma, 1);
}

static int run_tile(const uint8_t *blocks, unsigned block_bytes)
{
    if (block_bytes == Q8_BYTES) {
        for (unsigned row = 0; row < TILE; ++row) {
            const uint8_t *weights = blocks + row * Q8_BYTES + 2;
            for (unsigned i = 0; i < BLOCK; ++i)
                b_dma[row * BLOCK + i] = weights[i];
        }
    } else {
        for (unsigned row = 0; row < TILE; ++row) {
            const uint8_t *packed = blocks + row * Q4_BYTES + 2;
            for (unsigned i = 0; i < BLOCK / 2; ++i) {
                b_dma[row * BLOCK + i] = (uint8_t)((packed[i] & 15) - 8);
                b_dma[row * BLOCK + BLOCK / 2 + i] = (uint8_t)((packed[i] >> 4) - 8);
            }
        }
    }
    if (scratch_transfer(B_ROW * 64, b_dma, sizeof b_dma, 1))
        return 1;
    Xil_Out32(GPU + 0x30, 1);
    uint32_t status = 0;
    for (unsigned poll = 0; poll < POLL_LIMIT; ++poll) {
        status = Xil_In32(GPU + 0x34);
        if (status & 6)
            break;
    }
    if ((status & 6) != 2)
        return 2;
    Xil_Out32(GPU + 0x34, 2);
    return scratch_transfer(C_WORD * 4, c_dma, sizeof c_dma, 0) ? 3 : 0;
}
#endif
#endif

static int cpu_dot(const uint8_t *weights, const int8_t *values, unsigned block_bytes)
{
    int dot = 0;
    if (block_bytes == Q8_BYTES) {
        const int8_t *signed_weights = (const int8_t *)(weights + 2);
        for (unsigned i = 0; i < BLOCK; ++i)
            dot += signed_weights[i] * values[i];
        return dot;
    }
    for (unsigned i = 0; i < BLOCK; ++i) {
        unsigned packed = weights[2 + i % (BLOCK / 2)];
        int weight = (i < BLOCK / 2 ? packed & 15 : packed >> 4);
        dot += (weight - 8) * values[i];
    }
    return dot;
}

static int project(float *out, const float *in, unsigned rows, unsigned cols,
                   unsigned block_bytes)
{
    quantize(in, cols);
    memset(out, 0, rows * sizeof(*out));
    for (unsigned g = 0; g < cols / BLOCK; ++g) {
        const int8_t *values = quant + g * BLOCK;
#if !defined(QWEN_HOST_REFERENCE) && !defined(QWEN_BOARD_CPU_REFERENCE)
        if (upload_activation(values))
            return 1;
#endif
        for (unsigned base = 0; base < rows; base += TILE) {
#if !defined(QWEN_HOST_REFERENCE) && !defined(QWEN_BOARD_CPU_REFERENCE)
            if (run_tile(model + base * block_bytes, block_bytes))
                return 1;
#endif
            for (unsigned r = 0; r < TILE; ++r) {
                const uint8_t *weights = model + (base + r) * block_bytes;
#if defined(QWEN_HOST_REFERENCE) || defined(QWEN_BOARD_CPU_REFERENCE)
                int dot = cpu_dot(weights, values, block_bytes);
#else
                int dot = (int32_t)c_dma[r];
                int check = cpu_dot(weights, values, block_bytes);
                if (dot != check) {
                    if (qwen_dot_errors[0]++ == 0) {
                        qwen_dot_errors[1] = qwen_layers_progress + 1;
                        qwen_dot_errors[2] = g;
                        qwen_dot_errors[3] = base + r;
                        qwen_dot_errors[4] = (uint32_t)dot;
                        qwen_dot_errors[5] = (uint32_t)check;
                        qwen_dot_errors[6] = (uint32_t)(uintptr_t)weights;
                    }
                }
#endif
                out[base + r] += ((float)dot * weight_scale(weights)) * scales[g];
            }
        }
        model += rows * block_bytes;
#ifdef QWEN_PROMPT
        if (block_bytes == Q8_BYTES) {
            qwen_vocab_groups = g + 1;
#ifndef QWEN_HOST_REFERENCE
            Xil_DCacheFlushRange((UINTPTR)&qwen_vocab_groups, sizeof qwen_vocab_groups);
#endif
        }
#endif
    }
    return 0;
}

#ifdef QWEN_PROMPT
static void rope(float *vector, unsigned heads, unsigned position)
{
    if (position == 0)
        return;
    for (unsigned i = 0; i < HEAD_SIZE / 2; ++i) {
        float angle = position * powf(1000000.0f, -2.0f * i / HEAD_SIZE);
        float cosine = cosf(angle);
        float sine = sinf(angle);
        for (unsigned head = 0; head < heads; ++head) {
            float *x = vector + head * HEAD_SIZE + i;
            float a = x[0];
            float b = x[HEAD_SIZE / 2];
            x[0] = a * cosine - b * sine;
            x[HEAD_SIZE / 2] = a * sine + b * cosine;
        }
    }
}

static void attend(unsigned layer, unsigned position)
{
    memcpy(keys[layer][position], k, sizeof k);
    memcpy(values_cache[layer][position], v, sizeof v);
    if (position == 0)
        return;

    for (unsigned head = 0; head < HEADS; ++head) {
        unsigned kv_offset = (head / (HEADS / KV_HEADS)) * HEAD_SIZE;
        const float *query = q + head * HEAD_SIZE;
        float scores[CACHE_CONTEXT];
        float max = -INFINITY;
        for (unsigned t = 0; t <= position; ++t) {
            const float *key = keys[layer][t] + kv_offset;
            float dot = 0.0f;
            for (unsigned i = 0; i < HEAD_SIZE; ++i)
                dot += query[i] * key[i];
            scores[t] = dot * 0.125f;
            max = fmaxf(max, scores[t]);
        }
        float sum = 0.0f;
        for (unsigned t = 0; t <= position; ++t) {
            scores[t] = expf(scores[t] - max);
            sum += scores[t];
        }
        float *out = attention + head * HEAD_SIZE;
        memset(out, 0, HEAD_SIZE * sizeof(*out));
        for (unsigned t = 0; t <= position; ++t) {
            const float *value = values_cache[layer][t] + kv_offset;
            float probability = scores[t] / sum;
            for (unsigned i = 0; i < HEAD_SIZE; ++i)
                out[i] += probability * value[i];
        }
    }
}
#endif

static int forward(const float *embedding, unsigned position)
{
    memcpy(hidden, embedding, sizeof hidden);
    for (unsigned layer = 0; layer < LAYERS; ++layer) {
        const float *attn_norm = take_floats(WIDTH);
        const float *q_bias = take_floats(WIDTH);
        const float *k_bias = take_floats(KV);
        const float *v_bias = take_floats(KV);
        const float *ffn_norm = take_floats(WIDTH);

        rmsnorm(norm, hidden, attn_norm);
        if (project(q, norm, WIDTH, WIDTH, Q4_BYTES) ||
            project(k, norm, KV, WIDTH, Q4_BYTES) ||
            project(v, norm, KV, WIDTH, Q4_BYTES))
            return 1;
        for (unsigned i = 0; i < WIDTH; ++i)
            q[i] += q_bias[i];
        for (unsigned i = 0; i < KV; ++i) {
            k[i] += k_bias[i];
            v[i] += v_bias[i];
        }

#ifdef QWEN_PROMPT
        rope(q, HEADS, position);
        rope(k, KV_HEADS, position);
        attend(layer, position);
#endif
        memcpy(qwen_qk_outputs[layer], q, sizeof q);
        memcpy(qwen_qk_outputs[layer] + WIDTH, k, sizeof k);
        /* With one key, softmax is 1 for each grouped value head. */
        if (position == 0) {
            for (unsigned head = 0; head < HEADS; ++head)
                memcpy(attention + head * HEAD_SIZE,
                       v + (head / (HEADS / KV_HEADS)) * HEAD_SIZE,
                       HEAD_SIZE * sizeof(float));
        }
        if (project(delta, attention, WIDTH, WIDTH, Q4_BYTES))
            return 2;
        for (unsigned i = 0; i < WIDTH; ++i)
            hidden[i] += delta[i];

        rmsnorm(norm, hidden, ffn_norm);
        if (project(gate, norm, FF, WIDTH, Q4_BYTES) ||
            project(up, norm, FF, WIDTH, Q4_BYTES))
            return 3;
        for (unsigned i = 0; i < FF; ++i)
            gate[i] = (gate[i] / (1.0f + expf(-gate[i]))) * up[i];
        if (project(delta, gate, WIDTH, FF, Q4_BYTES))
            return 4;
        for (unsigned i = 0; i < WIDTH; ++i)
            hidden[i] += delta[i];

        memcpy(qwen_layer_outputs[layer], hidden, sizeof hidden);
        qwen_layers_progress = layer + 1;
#ifndef QWEN_HOST_REFERENCE
        Xil_DCacheFlushRange((UINTPTR)&qwen_layers_progress, sizeof qwen_layers_progress);
        xil_printf("Qwen layer %d/%d complete\r\n", (int)(layer + 1), LAYERS);
#endif
    }
    rmsnorm(qwen_layer_outputs[LAYERS], hidden, take_floats(WIDTH));
    return 0;
}

#ifdef QWEN_PROMPT
static int project_vocab(const uint8_t *vocab)
{
    model = vocab;
    if (project(qwen_logits, qwen_layer_outputs[LAYERS], VOCAB, WIDTH, Q8_BYTES))
        return 7;
    qwen_greedy = 0;
    for (unsigned i = 0; i < VOCAB; ++i) {
        if (!isfinite(qwen_logits[i]))
            return 8;
        if (qwen_logits[i] > qwen_logits[qwen_greedy])
            qwen_greedy = i;
    }
    return 0;
}

static int prefill(const uint8_t *layers, const uint32_t *prompt, size_t prompt_bytes)
{
    if (prompt_bytes < 2 * sizeof(uint32_t))
        return 6;
    unsigned count = prompt[1];
    unsigned slots = prompt[0] == PADDED_PROMPT_MAGIC ? CONTEXT : count;
    if ((prompt[0] != PROMPT_MAGIC && prompt[0] != PADDED_PROMPT_MAGIC) ||
        count == 0 || count > CONTEXT ||
        prompt_bytes != 2 * sizeof(uint32_t) + slots * WIDTH * sizeof(float) +
                        VOCAB * (WIDTH / BLOCK) * Q8_BYTES)
        return 6;

    const float *embeddings = (const float *)(prompt + 2);
    for (unsigned position = 0; position < count; ++position) {
        model = layers + WIDTH * sizeof(float);
        int rc = forward(embeddings + position * WIDTH, position);
        if (rc)
            return rc;
        qwen_tokens_completed = position + 1;
#ifndef QWEN_HOST_REFERENCE
        Xil_DCacheFlushRange((UINTPTR)&qwen_tokens_completed, sizeof qwen_tokens_completed);
        xil_printf("Qwen prompt token %d/%d complete\r\n", (int)(position + 1), (int)count);
#endif
    }

    return project_vocab((const uint8_t *)(embeddings + slots * WIDTH));
}

#ifdef QWEN_GENERATE
static int receive_embedding(float *embedding, unsigned request)
{
#ifdef QWEN_HOST_REFERENCE
    (void)request;
    return fread(embedding, sizeof(float), WIDTH, stdin) == WIDTH ? 0 : 12;
#else
    const uint8_t *data = (const uint8_t *)0x0ff00000u;
    const volatile uint32_t *response = (const volatile uint32_t *)0x0ff00e00u;
    qwen_embedding_request = request;
    Xil_DCacheFlushRange((UINTPTR)&qwen_embedding_request, sizeof qwen_embedding_request);
    for (unsigned poll = 0; poll < 120000; ++poll) {
        Xil_DCacheInvalidateRange((UINTPTR)response, 64);
        if (response[0] == request) {
            if (response[2] == 1)
                return DECODE_STOP;
            Xil_DCacheInvalidateRange((UINTPTR)data, WIDTH * sizeof(float));
            memcpy(embedding, data, WIDTH * sizeof(float));
            return payload_crc((const uint8_t *)embedding, WIDTH * sizeof(float)) == response[1] ? 0 : 13;
        }
        usleep(1000);
    }
    return 12;
#endif
}

static int generate(const uint8_t *layers, const uint32_t *prompt)
{
    const uint8_t *vocab = (const uint8_t *)(prompt + 2) + CONTEXT * WIDTH * sizeof(float);
    static float embedding[WIDTH];
    for (unsigned step = 0; step < MAX_OUTPUT; ++step) {
        if (qwen_dot_errors[0])
            return 11;
        if (qwen_greedy == 151643 || qwen_greedy == 151645)
            return 0;
        qwen_generated_tokens[step] = qwen_greedy;
        qwen_generated_count = step + 1;
#ifdef QWEN_HOST_REFERENCE
        printf("Qwen generated token %u\n", qwen_greedy);
        fflush(stdout);
#else
        Xil_DCacheFlushRange((UINTPTR)qwen_generated_tokens, sizeof qwen_generated_tokens);
        Xil_DCacheFlushRange((UINTPTR)&qwen_generated_count, sizeof qwen_generated_count);
#endif
        if (step + 1 == MAX_OUTPUT)
            break;
        int rc = receive_embedding(embedding, step + 1);
        if (rc == DECODE_STOP)
            return 0;
        if (rc)
            return rc;
        model = layers + WIDTH * sizeof(float);
        rc = forward(embedding, prompt[1] + step);
        if (rc)
            return rc;
        rc = project_vocab(vocab);
        if (rc)
            return rc;
    }
    return 0;
}
#endif
#endif

#ifdef QWEN_HOST_REFERENCE
int main(int argc, char **argv)
{
#ifdef QWEN_PROMPT
    if (argc != 4)
#else
    if (argc != 3)
#endif
        return 1;
    FILE *file = fopen(argv[1], "rb");
    if (!file)
        return 1;
    uint8_t *data = malloc(LAYER_BYTES);
    int ok = data && fread(data, 1, LAYER_BYTES, file) == LAYER_BYTES && fgetc(file) == EOF;
    fclose(file);
    if (!ok) {
        free(data);
        return 1;
    }
#ifdef QWEN_PROMPT
    enum { MAX_PROMPT_BYTES = 8 + CONTEXT * WIDTH * 4 + VOCAB * (WIDTH / BLOCK) * Q8_BYTES };
    uint32_t *prompt = malloc(MAX_PROMPT_BYTES);
    file = fopen(argv[2], "rb");
    if (!prompt || !file) {
        if (file)
            fclose(file);
        free(prompt);
        free(data);
        return 1;
    }
    size_t bytes = fread(prompt, 1, MAX_PROMPT_BYTES, file);
    int rc = fgetc(file) == EOF && !ferror(file) ? prefill(data, prompt, bytes) : 6;
    fclose(file);
#ifdef QWEN_GENERATE
    if (!rc && prompt[0] == PADDED_PROMPT_MAGIC)
        rc = generate(data, prompt);
#endif
    free(prompt);
    free(data);
    if (rc) {
        fprintf(stderr, "Qwen prompt failed, status %d\n", rc);
        return rc;
    }
    printf("Greedy token %u, logit %.9g\n", qwen_greedy, qwen_logits[qwen_greedy]);
    file = fopen(argv[3], "wb");
    if (!file)
        return 1;
    ok = fwrite(qwen_logits, sizeof qwen_logits, 1, file) == 1;
#else
    model = data;
    const float *embedding = take_floats(WIDTH);
    ok = forward(embedding, 0) == 0 && model == data + LAYER_BYTES;
    free(data);
    if (!ok)
        return 1;
    file = fopen(argv[2], "wb");
    if (!file)
        return 1;
    ok = fwrite(qwen_layer_outputs, sizeof qwen_layer_outputs, 1, file) == 1 &&
         fwrite(qwen_qk_outputs, sizeof qwen_qk_outputs, 1, file) == 1;
#endif
    return fclose(file) || !ok;
}
#else
int main(void)
{
    model = (const uint8_t *)0x10000000u;
    if (Xil_In32(GPU) != 0x4c475055u) {
        qwen_layers_status = 5;
        Xil_DCacheFlushRange((UINTPTR)&qwen_layers_status, sizeof qwen_layers_status);
        return 5;
    }
    Xil_Out32(GPU + 0x38, A_ROW);
    Xil_Out32(GPU + 0x3c, B_ROW);
    Xil_Out32(GPU + 0x40, C_WORD);
    Xil_Out32(GPU + 0x44, (2u << 16) | (TILE << 8) | 1u);
    Xil_Out32(GPU + 0x34, 6);
#ifdef QWEN_PROMPT
#ifdef QWEN_PADDED_PROMPT
    /* The reserved space ends at the existing five-token vocabulary offset. */
    const uint32_t *prompt = (const uint32_t *)0x1cfe8600u;
#else
    const uint32_t *prompt = (const uint32_t *)0x1d000000u;
#endif
    size_t slots = prompt[0] == PADDED_PROMPT_MAGIC ? CONTEXT : prompt[1];
    size_t bytes = 2 * sizeof(uint32_t) + slots * WIDTH * sizeof(float) +
                   VOCAB * (WIDTH / BLOCK) * Q8_BYTES;
#ifdef QWEN_PADDED_PROMPT
    const volatile uint32_t *expected = (const volatile uint32_t *)0x1cfe85f0u;
    int rc;
    if (expected[0] != PADDED_PROMPT_MAGIC || payload_crc(model, LAYER_BYTES) != expected[1])
        rc = 9;
    else if (prompt[0] != PADDED_PROMPT_MAGIC || payload_crc((const uint8_t *)prompt, bytes) != expected[2])
        rc = 10;
    else
        rc = prefill(model, prompt, bytes);
#ifdef QWEN_GENERATE
    if (!rc)
        rc = generate((const uint8_t *)0x10000000u, prompt);
#endif
#else
    int rc = prefill(model, prompt, bytes);
#endif
    Xil_DCacheFlushRange((UINTPTR)qwen_logits, sizeof qwen_logits);
    Xil_DCacheFlushRange((UINTPTR)&qwen_greedy, sizeof qwen_greedy);
    if (!rc)
        xil_printf("Qwen greedy token %d\r\n", (int)qwen_greedy);
#else
    const float *embedding = take_floats(WIDTH);
    int rc = forward(embedding, 0);
#endif
    Xil_DCacheFlushRange((UINTPTR)qwen_layer_outputs, sizeof qwen_layer_outputs);
    Xil_DCacheFlushRange((UINTPTR)qwen_qk_outputs, sizeof qwen_qk_outputs);
    Xil_DCacheFlushRange((UINTPTR)qwen_dot_errors, sizeof qwen_dot_errors);
    qwen_layers_status = rc ? (uint32_t)rc : 0x5157414cu;
    Xil_DCacheFlushRange((UINTPTR)&qwen_layers_status, sizeof qwen_layers_status);
    xil_printf("Qwen 24-layer forward %s rc=%d\r\n", rc ? "FAIL" : "COMPLETE", rc);
    return rc;
}
#endif
