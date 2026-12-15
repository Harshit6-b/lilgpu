/*
 * Decide's network in integer C: the reference LiLGPU's results are checked against.
 *
 * It must match int_model.py bit for bit. Every value between steps is an int32
 * "Q16" (real value x 65536); products and sums inside a step are int64. There is
 * no floating point anywhere in this file.
 *
 *   build:  cc -O2 -std=c99 -Wall -o decide_int decide_int.c
 *   run:    ./decide_int decide_int.bin inputs.bin outputs.bin
 *
 * inputs.bin : int32 N, then per request: int32 T, int32 ids[T], int32 tab_q16[71]
 * outputs.bin: per request: int32 route[5], int32 approve_net, int32 grounded_net (all Q16)
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef int64_t i64;
typedef int32_t i32;
typedef int16_t i16;
typedef int8_t i8;

enum { D = 256, H = 4, HD = 64, FF = 384, WINDOW = 64, TMAX = 192, TAB = 71, VOCAB = 50368, NL = 7 };
#define LOG2E_Q16 94548
#define EPS_Q32 42950

/* ------------------------------------------------------------------ range checks */
static i64 max_acc_linear, max_acc_attn, max_q16;

static i32 to32(i64 v) {
    if (v > INT32_MAX || v < INT32_MIN) { fprintf(stderr, "int32 overflow: %lld\n", (long long)v); exit(2); }
    i64 a = v < 0 ? -v : v;
    if (a > max_q16) max_q16 = a;
    return (i32)v;
}

/* ------------------------------------------------------------------ helpers (same rules as int_model.py) */
static inline i64 rsh(i64 x, i64 s) {
    if (s > 0) return (x + ((i64)1 << (s - 1))) >> s;      /* round half up */
    if (s < 0) return x * ((i64)1 << (-s));
    return x;
}
static inline i64 bitlen(i64 x) {
    if (x < 0) x = -x;
    return x ? 64 - __builtin_clzll((unsigned long long)x) : 0;
}
static inline i64 div_round(i64 a, i64 b) {               /* b > 0, half away from zero */
    return a >= 0 ? (a + b / 2) / b : -((-a + b / 2) / b);
}
static inline i64 clampi(i64 v, i64 lo, i64 hi) { return v < lo ? lo : v > hi ? hi : v; }

/* ------------------------------------------------------------------ weights */
typedef struct { const i8 *q; const i32 *m; const i32 *b; int k, n; } Mat;
typedef struct { const i32 *g, *b; } Norm;
static struct {
    const i32 *glob;
    const i8 *emb_q; const i32 *emb_m;
    const i16 *cos, *sin;
    const i32 *rsqrt_t, *recip_t, *exp2_t, *gelu_t;
    Norm emb_norm, attn_norm[NL], mlp_norm[NL], final_norm;
    Mat wqkv[NL], wo[NL], wi[NL], wo2[NL];
    Mat route, a0, a3, g0, g3;
} W;

static const uint8_t *blob, *cur, *end;
static const void *take(size_t bytes) {
    size_t padded = (bytes + 3) & ~(size_t)3;
    if (padded > (size_t)(end - cur)) { fprintf(stderr, "truncated weights\n"); exit(1); }
    const void *p = cur;
    cur += padded;
    return p;
}
static Norm take_norm(void) { Norm n; n.g = take(D * 4); n.b = take(D * 4); return n; }
static Mat take_mat(int k, int n, int bias) {
    Mat m; m.k = k; m.n = n;
    m.q = take((size_t)k * n); m.m = take((size_t)n * 4); m.b = bias ? take((size_t)n * 4) : NULL;
    return m;
}
static void parse_weights(const uint8_t *buf, size_t size) {
    if (size < 4 || memcmp(buf, "DCD1", 4)) { fprintf(stderr, "bad magic\n"); exit(1); }
    blob = buf; cur = buf + 4; end = buf + size;
    W.glob = take(NL * 4);
    W.emb_q = take((size_t)VOCAB * D); W.emb_m = take(VOCAB * 4);
    W.cos = take(TMAX * HD * 2); W.sin = take(TMAX * HD * 2);
    W.rsqrt_t = take(256 * 4); W.recip_t = take(256 * 4); W.exp2_t = take(257 * 4); W.gelu_t = take(1025 * 4);
    W.emb_norm = take_norm();
    for (int l = 1; l < NL; l++) W.attn_norm[l] = take_norm();
    for (int l = 0; l < NL; l++) W.mlp_norm[l] = take_norm();
    W.final_norm = take_norm();
    for (int l = 0; l < NL; l++) {
        W.wqkv[l] = take_mat(D, 3 * D, 0); W.wo[l] = take_mat(D, D, 0);
        W.wi[l] = take_mat(D, 2 * FF, 0); W.wo2[l] = take_mat(FF, D, 0);
    }
    W.route = take_mat(D, 5, 1);
    W.a0 = take_mat(D + TAB, 256, 1); W.a3 = take_mat(256, 1, 1);
    W.g0 = take_mat(D + TAB, 256, 1); W.g3 = take_mat(256, 1, 1);
    if (cur != end) { fprintf(stderr, "size mismatch: read %ld of %lu\n", (long)(cur - blob), (unsigned long)size); exit(1); }
}

/* ------------------------------------------------------------------ SFU (integer algorithms) */
static long n_rsqrt, n_recip, n_exp2, n_gelu;

static void sfu_rsqrt(i64 v, i64 *m, i64 *e) {
    n_rsqrt++;
    i64 sh = bitlen(v) - 32;
    sh += sh & 1;
    i64 vn = sh < 0 ? v << -sh : v >> sh;
    i64 idx = clampi(vn >> 24, 64, 255);
    i64 y = (i64)W.rsqrt_t[idx] << 10, x = vn >> 8;
    i64 y2 = (y * y) >> 24, xy2 = (y2 * x) >> 24;
    y = (y * (((i64)3 << 24) - xy2)) >> 25;
    *m = rsh(y, 9); *e = 31 + sh / 2;
}
static void sfu_recip(i64 v, i64 *m, i64 *e) {
    n_recip++;
    i64 sh = bitlen(v) - 32;
    i64 vn = sh < 0 ? v << -sh : v >> sh;
    i64 idx = (vn >> 23) & 0xFF;
    i64 y = (i64)W.recip_t[idx] << 10, x = vn >> 8;
    y = (y * (((i64)2 << 24) - ((x * y) >> 24))) >> 24;
    *m = rsh(y, 9); *e = 47 + sh;
}
static i64 sfu_exp2(i64 t) {                              /* t Q16 <= 0 -> Q15 */
    n_exp2++;
    i64 ip = t >> 16, fp = t & 0xFFFF, k = fp >> 8, fr = fp & 0xFF;
    i64 v = W.exp2_t[k] + (((W.exp2_t[k + 1] - W.exp2_t[k]) * fr + 128) >> 8);
    i64 n = -ip;
    return n > 30 ? 0 : rsh(v, n);
}
static i64 sfu_gelu(i64 x) {                              /* Q16 -> Q16 */
    n_gelu++;
    i64 u = x + ((i64)8 << 16);
    if (u < 0) return 0;
    if (u >= ((i64)16 << 16)) return x;
    i64 i = u >> 10, fr = u & 1023;
    return W.gelu_t[i] + (((W.gelu_t[i + 1] - W.gelu_t[i]) * fr + 512) >> 10);
}

/* ------------------------------------------------------------------ building blocks */
static long mac_linear, mac_attn;

#if defined(LILGPU_DECIDE_BOARD) || defined(LILGPU_VERIFY_INT8_SPLIT)
#define LILGPU_DECIDE_STATUS_ADDR 0x12200000u
#include "decide_projection.h"
#endif

static i64 quantize_row(const i32 *x, int k_count, i16 *qx) {
    i64 mx = 0;
    for (int k = 0; k < k_count; k++) {
        i64 a = x[k] < 0 ? -(i64)x[k] : x[k];
        if (a > mx) mx = a;
    }
    i64 s = bitlen(mx) - 15;
    if (s < 0) s = 0;
    for (int k = 0; k < k_count; k++)
        qx[k] = (i16)clampi(rsh(x[k], s), -32767, 32767);
    return s;
}

/* y[T][N] = x[T][K] (Q16) times an int8 matrix; activations become int16 with one shift per row */
static void linear(const i32 *x, int T, const Mat *w, i32 *y) {
#if defined(LILGPU_DECIDE_BOARD) || defined(LILGPU_VERIFY_INT8_SPLIT)
    static i16 qx[TMAX * (2 * FF)];
    static i64 tile_results[TMAX * (3 * D)];
    i64 shifts[TMAX];
    for (int t = 0; t < T; t++)
        shifts[t] = quantize_row(x + (size_t)t * w->k, w->k, qx + (size_t)t * w->k);
    project(qx, T, w, tile_results);
#else
    i16 qx[2 * FF];
    static i64 acc[3 * D];
#endif
    for (int t = 0; t < T; t++) {
#if defined(LILGPU_DECIDE_BOARD) || defined(LILGPU_VERIFY_INT8_SPLIT)
        i64 s = shifts[t];
        const i64 *acc = tile_results + (size_t)t * w->n;
#else
        i64 s = quantize_row(x + (size_t)t * w->k, w->k, qx);
        memset(acc, 0, sizeof(i64) * w->n);
        for (int k = 0; k < w->k; k++) {
            const i8 *wr = w->q + (size_t)k * w->n;
            i64 xv = qx[k];
            for (int n = 0; n < w->n; n++) acc[n] += xv * wr[n];
        }
#endif
        mac_linear += (long)w->k * w->n;
        for (int n = 0; n < w->n; n++) {
            i64 a = acc[n] < 0 ? -acc[n] : acc[n];
            if (a > max_acc_linear) max_acc_linear = a;
            i64 v = rsh(acc[n] * w->m[n], 24 - s);
            if (w->b) v += w->b[n];
            y[(size_t)t * w->n + n] = to32(v);
        }
    }
}

static void layernorm(const i32 *x, int T, const Norm *nm, i32 *y) {
    for (int t = 0; t < T; t++) {
        const i32 *xr = x + (size_t)t * D;
        i64 sum = 0;
        for (int k = 0; k < D; k++) sum += xr[k];
        i64 mean = rsh(sum, 8), ss = 0;                     /* / 256 as a shift, no divide */
        for (int k = 0; k < D; k++) { i64 d = xr[k] - mean; ss += d * d; }
        i64 var = rsh(ss, 8) + EPS_Q32, m, e;
        sfu_rsqrt(var, &m, &e);
        for (int k = 0; k < D; k++) {
            i64 z = rsh((xr[k] - mean) * m, e - 16);
            y[(size_t)t * D + k] = to32(rsh(z * nm->g[k], 16) + nm->b[k]);
        }
    }
}

/* x[t][d] for one head (stride 3*D in the qkv buffer), rotated in place into out[t][d] */
static void rope(const i32 *qkv, int which, int h, int T, i32 *out) {
    for (int t = 0; t < T; t++) {
        const i32 *xr = qkv + (size_t)t * 3 * D + which * D + h * HD;
        for (int d = 0; d < HD; d++) {
            i64 rot = d < HD / 2 ? -(i64)xr[d + HD / 2] : xr[d - HD / 2];
            out[t * HD + d] = to32(rsh((i64)xr[d] * W.cos[t * HD + d] + rot * W.sin[t * HD + d], 14));
        }
    }
}

static void quant_rows8(const i32 *x, int T, i8 *q, i64 *s) {
    for (int t = 0; t < T; t++) {
        i64 mx = 0;
        for (int d = 0; d < HD; d++) { i64 a = x[t * HD + d] < 0 ? -(i64)x[t * HD + d] : x[t * HD + d]; if (a > mx) mx = a; }
        s[t] = bitlen(mx) - 7; if (s[t] < 0) s[t] = 0;
        for (int d = 0; d < HD; d++) q[t * HD + d] = (i8)clampi(rsh(x[t * HD + d], s[t]), -127, 127);
    }
}

static void attention(const i32 *xn, int T, int l, i32 *y) {
    static i32 qkv[TMAX * 3 * D], Q[TMAX * HD], K[TMAX * HD], V[TMAX * HD], o[TMAX * D];
    static i8 qq[TMAX * HD], qk[TMAX * HD], qv[TMAX * HD];
    static i64 sq[TMAX], sk[TMAX], sv[HD], sc[TMAX], e[TMAX];
    static uint8_t p[TMAX];
    linear(xn, T, &W.wqkv[l], qkv);
    int glob = W.glob[l];
    for (int h = 0; h < H; h++) {
        rope(qkv, 0, h, T, Q);
        rope(qkv, 1, h, T, K);
        for (int t = 0; t < T; t++) for (int d = 0; d < HD; d++) V[t * HD + d] = qkv[(size_t)t * 3 * D + 2 * D + h * HD + d];
        quant_rows8(Q, T, qq, sq);
        quant_rows8(K, T, qk, sk);
        for (int d = 0; d < HD; d++) {                    /* V: one shift per column, over all tokens */
            i64 mx = 0;
            for (int t = 0; t < T; t++) { i64 a = V[t * HD + d] < 0 ? -(i64)V[t * HD + d] : V[t * HD + d]; if (a > mx) mx = a; }
            sv[d] = bitlen(mx) - 7; if (sv[d] < 0) sv[d] = 0;
            for (int t = 0; t < T; t++) qv[t * HD + d] = (i8)clampi(rsh(V[t * HD + d], sv[d]), -127, 127);
        }
        for (int i = 0; i < T; i++) {
            int lo = glob ? 0 : (i - WINDOW < 0 ? 0 : i - WINDOW);
            int hi = glob ? T - 1 : (i + WINDOW > T - 1 ? T - 1 : i + WINDOW);
            i64 mx = INT64_MIN;
            for (int j = lo; j <= hi; j++) {
                i64 acc = 0;
                for (int d = 0; d < HD; d++) acc += (i64)qq[i * HD + d] * qk[j * HD + d];
                i64 a = acc < 0 ? -acc : acc;
                if (a > max_acc_attn) max_acc_attn = a;
                sc[j] = rsh(acc, 19 - sq[i] - sk[j]);
                if (sc[j] > mx) mx = sc[j];
            }
            mac_attn += (long)T * HD;                      /* counted like the numpy model (full rows) */
            i64 tot = 0;
            for (int j = lo; j <= hi; j++) { e[j] = sfu_exp2(rsh((sc[j] - mx) * LOG2E_Q16, 16)); tot += e[j]; }
            i64 m, ex;
            sfu_recip(tot, &m, &ex);
            memset(p, 0, T);
            for (int j = lo; j <= hi; j++) { i64 v = rsh(e[j] * m, ex - 8); p[j] = (uint8_t)(v > 255 ? 255 : v); }
            for (int d = 0; d < HD; d++) {
                i64 acc = 0;
                for (int j = lo; j <= hi; j++) acc += (i64)p[j] * qv[j * HD + d];
                i64 a = acc < 0 ? -acc : acc;
                if (a > max_acc_attn) max_acc_attn = a;
                o[(size_t)i * D + h * HD + d] = to32(rsh(acc, 8 - sv[d]));
            }
            mac_attn += (long)T * HD;
        }
    }
    linear(o, T, &W.wo[l], y);
}

/* ids[T], tab[71] (Q16) -> route[5], approve_net, grounded_net (Q16) */
static void forward(const i32 *ids, int T, const i32 *tab, i32 *out) {
    static i32 x[TMAX * D], xn[TMAX * D], tmp[TMAX * D], hm[TMAX * 2 * FF], gg[TMAX * FF];
    static i32 hv[D + TAB], a0[256], r5[5], one[1];
    for (int t = 0; t < T; t++)
        for (int k = 0; k < D; k++)
            x[t * D + k] = to32(rsh((i64)W.emb_q[(size_t)ids[t] * D + k] * W.emb_m[ids[t]], 8));
    layernorm(x, T, &W.emb_norm, xn);
    memcpy(x, xn, sizeof(i32) * T * D);
    for (int l = 0; l < NL; l++) {
        if (l == 0) memcpy(xn, x, sizeof(i32) * T * D);
        else layernorm(x, T, &W.attn_norm[l], xn);
        attention(xn, T, l, tmp);
        for (int i = 0; i < T * D; i++) x[i] = to32((i64)x[i] + tmp[i]);
        layernorm(x, T, &W.mlp_norm[l], xn);
        linear(xn, T, &W.wi[l], hm);
        for (int t = 0; t < T; t++)
            for (int k = 0; k < FF; k++)
                gg[t * FF + k] = to32(rsh(sfu_gelu(hm[t * 2 * FF + k]) * hm[t * 2 * FF + FF + k], 16));
        linear(gg, T, &W.wo2[l], tmp);
        for (int i = 0; i < T * D; i++) x[i] = to32((i64)x[i] + tmp[i]);
    }
    layernorm(x, T, &W.final_norm, xn);
    for (int k = 0; k < D; k++) {
        i64 s = 0;
        for (int t = 0; t < T; t++) s += xn[t * D + k];
        hv[k] = to32(div_round(s, T));
    }
    for (int k = 0; k < TAB; k++) hv[D + k] = tab[k];
    linear(hv, 1, &W.route, r5);
    for (int k = 0; k < 5; k++) out[k] = r5[k];
    const Mat *heads[2][2] = {{&W.a0, &W.a3}, {&W.g0, &W.g3}};
    for (int hd = 0; hd < 2; hd++) {
        linear(hv, 1, heads[hd][0], a0);
        for (int k = 0; k < 256; k++) a0[k] = to32(sfu_gelu(a0[k]));
        linear(a0, 1, heads[hd][1], one);
        out[5 + hd] = one[0];
    }
}

#ifdef LILGPU_DECIDE_BOARD
/* The launcher stages files in DDR above the application and its heap. */
#define DECIDE_WEIGHTS_ADDR 0x10000000u
#define DECIDE_INPUT_ADDR   0x12000000u
#define DECIDE_OUTPUT_ADDR  0x12100000u
#define DECIDE_CONTROL_ADDR LILGPU_DECIDE_STATUS_ADDR

int main(void) {
    volatile uint32_t *control = (volatile uint32_t *)DECIDE_CONTROL_ADDR;
    const i32 *input = (const i32 *)DECIDE_INPUT_ADDR;
    const i32 *limit = input + control[2] / sizeof(*input);
    i32 *outputs = (i32 *)DECIDE_OUTPUT_ADDR;
    unsigned count = control[3];
    if (Xil_In32(GPU) != 0x4c475055u || control[1] > 0x02000000u ||
        control[2] < 4 || control[2] > 0x00100000u || control[2] % 4 ||
        *input < 1 || count == 0 || count > (unsigned)*input || count > 4096u) {
        control[0] = 0xbad00001u;
        Xil_DCacheFlushRange((UINTPTR)control, 64);
        return 1;
    }
    parse_weights((const uint8_t *)DECIDE_WEIGHTS_ADDR, control[1]);
    ++input;
    for (unsigned r = 0; r < count; r++) {
        if (input == limit || *input < 1 || *input > TMAX || limit - input < 1 + *input + TAB) {
            control[0] = 0xbad00002u;
            Xil_DCacheFlushRange((UINTPTR)control, 64);
            return 2;
        }
        int tokens = *input++;
        for (int t = 0; t < tokens; ++t) {
            if ((unsigned)input[t] >= VOCAB) {
                control[0] = 0xbad00002u;
                Xil_DCacheFlushRange((UINTPTR)control, 64);
                return 2;
            }
        }
        forward(input, tokens, input + tokens, outputs + r * 7u);
        input += tokens + TAB;
        Xil_DCacheFlushRange((UINTPTR)(outputs + r * 7u), 7u * sizeof(*outputs));
        control[4] = r + 1u;
        control[5] = gpu_launches;
        Xil_DCacheFlushRange((UINTPTR)control, 64);
    }
    xil_printf("Decide evaluation complete requests=%d FPGA tiles=%d\r\n", count, gpu_launches);
    control[0] = 0x4c474f4bu;
    Xil_DCacheFlushRange((UINTPTR)control, 64);
    return 0;
}
#else
static void load_weights(const char *path) {
    FILE *f = fopen(path, "rb");
    if (!f) { perror(path); exit(1); }
    if (fseek(f, 0, SEEK_END) != 0) { perror(path); exit(1); }
    long sz = ftell(f);
    if (sz < 4 || fseek(f, 0, SEEK_SET) != 0) { fprintf(stderr, "invalid weights size\n"); exit(1); }
    uint8_t *buf = malloc((size_t)sz);
    if (!buf || fread(buf, 1, (size_t)sz, f) != (size_t)sz) { perror(path); exit(1); }
    fclose(f);
    parse_weights(buf, (size_t)sz);
}

/* A small slice of the first quantized QKV projection for the board loader. */
static int export_qkv_tile(const char *path) {
    enum { INPUTS = 19, OUTPUTS = 3 };
    uint8_t tile[6 + INPUTS * OUTPUTS] = {'L', 'G', 'D', '1', INPUTS, OUTPUTS};
    const Mat *qkv = &W.wqkv[0];
    for (int out = 0; out < OUTPUTS; out++)
        for (int in = 0; in < INPUTS; in++)
            tile[6 + out * INPUTS + in] = (uint8_t)qkv->q[in * qkv->n + out];
    FILE *f = fopen(path, "wb");
    if (!f) { perror(path); return 1; }
    size_t written = fwrite(tile, 1, sizeof(tile), f);
    int closed = fclose(f);
    if (written != sizeof(tile) || closed != 0) { perror(path); return 1; }
    return 0;
}

int main(int argc, char **argv) {
    if (argc == 4 && strcmp(argv[1], "--export-qkv-tile") == 0) {
        load_weights(argv[2]);
        return export_qkv_tile(argv[3]);
    }
    if (argc != 4) { fprintf(stderr, "usage: %s decide_int.bin inputs.bin outputs.bin\n", argv[0]); return 1; }
    load_weights(argv[1]);
    FILE *fi = fopen(argv[2], "rb"), *fo = fopen(argv[3], "wb");
    if (!fi || !fo) { perror("open"); return 1; }
    i32 n, T, ids[TMAX], tab[TAB], out[7];
    if (fread(&n, 4, 1, fi) != 1) return 1;
    for (int r = 0; r < n; r++) {
        if (fread(&T, 4, 1, fi) != 1 || T < 1 || T > TMAX) { fprintf(stderr, "bad T\n"); return 1; }
        if (fread(ids, 4, T, fi) != (size_t)T || fread(tab, 4, TAB, fi) != TAB) { fprintf(stderr, "short read\n"); return 1; }
        forward(ids, T, tab, out);
        fwrite(out, 4, 7, fo);
    }
    fclose(fo);
    fprintf(stderr, "requests %d | MACs: linear %ld, attention %ld | SFU calls: rsqrt %ld, recip %ld, exp2 %ld, gelu %ld\n",
            (int)n, mac_linear, mac_attn, n_rsqrt, n_recip, n_exp2, n_gelu);
    fprintf(stderr, "largest |sum|: linear %lld, attention %lld | largest |Q16 value| %lld\n",
            (long long)max_acc_linear, (long long)max_acc_attn, (long long)max_q16);
    return 0;
}
#endif
