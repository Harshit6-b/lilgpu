#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include "model_data.h"

typedef struct { const int8_t *q; int k, n; } Mat;
#ifndef MNIST_HOST
#define LILGPU_DECIDE_BOARD
#define LILGPU_PROFILE_PROJECTION
#endif
#ifdef MNIST_HOST
static uint64_t timer(void)
{
    struct timespec t;
    timespec_get(&t, TIME_UTC);
    return (uint64_t)t.tv_sec * 1000000000u + t.tv_nsec;
}
#define TIMER_HZ 1000000000u
#else
#include "gpu_transfer.h"
#define GT_LO 0xf8f00200u
#define GT_HI 0xf8f00204u
#define GT_CONTROL 0xf8f00208u
static uint64_t timer(void)
{
    uint32_t hi, lo;
    do {
        hi = Xil_In32(GT_HI);
        lo = Xil_In32(GT_LO);
    } while (hi != Xil_In32(GT_HI));
    return ((uint64_t)hi << 32) | lo;
}
#define TIMER_HZ 333333343u
#endif
#include "decide_projection.h"

static int8_t w1[N_INPUT * N_HIDDEN], w2[N_HIDDEN * N_OUTPUT];
static volatile struct {
    uint32_t result, correct, total, first_us, gpu_us, cpu_us, dma_us, matrix_us, tiles;
} mnist_report __attribute__((used, aligned(64)));

static void cpu_layer(const int8_t *w, const int16_t *x, const Mat *shape, int64_t *out)
{
    for (int row = 0; row < shape->n; ++row) {
        int64_t sum = 0;
        for (int k = 0; k < shape->k; ++k)
            sum += (int64_t)w[row * shape->k + k] * x[k];
        out[row] = sum;
    }
}

static void transpose(const int8_t *src, int8_t *dst, const Mat *shape)
{
    for (int row = 0; row < shape->n; ++row)
        for (int k = 0; k < shape->k; ++k)
            dst[k * shape->n + row] = src[row * shape->k + k];
}

static int infer(const int16_t *x, const Mat *layer1, const Mat *layer2,
                 int64_t *out, int use_gpu)
{
    int64_t raw[N_HIDDEN];
    int16_t hidden[N_HIDDEN];
    if (use_gpu) project(x, 1, layer1, raw);
    else cpu_layer(W1, x, layer1, raw);
    for (int i = 0; i < N_HIDDEN; ++i) {
        int64_t biased = raw[i] + B1[i];
        if (biased < 0) biased = 0;
        biased >>= RESCALE_SHIFT;
        if (biased > INT16_MAX) return -1;
        hidden[i] = (int16_t)biased;
    }
    if (use_gpu) project(hidden, 1, layer2, out);
    else cpu_layer(W2, hidden, layer2, out);
    int best = 0;
    for (int i = 0; i < N_OUTPUT; ++i) {
        out[i] += B2[i];
        if (out[i] > out[best]) best = i;
    }
    return best;
}

static uint32_t average_us(uint64_t ticks, unsigned runs)
{
    return (uint32_t)(ticks * 1000000u / ((uint64_t)TIMER_HZ * runs));
}

int main(void)
{
#ifndef MNIST_HOST
    if (Xil_In32(GPU) != 0x4c475055u) return 1;
    Xil_Out32(GT_CONTROL, Xil_In32(GT_CONTROL) | 1u);
#endif
    const Mat layer1 = {w1, N_INPUT, N_HIDDEN}, layer2 = {w2, N_HIDDEN, N_OUTPUT};
    transpose(W1, w1, &layer1);
    transpose(W2, w2, &layer2);
    uint64_t gpu_ticks = 0, cpu_ticks = 0;
    unsigned mismatch = 0, correct = 0;
    for (unsigned image = 0; image < N_TEST; ++image) {
        int16_t x[N_INPUT];
        int64_t gpu[N_OUTPUT], cpu[N_OUTPUT];
        for (int i = 0; i < N_INPUT; ++i) x[i] = TEST_X[image * N_INPUT + i];
        uint64_t start = timer();
        int actual = infer(x, &layer1, &layer2, gpu, 1);
        uint64_t elapsed = timer() - start;
        if (!image) mnist_report.first_us = average_us(elapsed, 1);
        gpu_ticks += elapsed;
        start = timer();
        int expected = infer(x, &layer1, &layer2, cpu, 0);
        cpu_ticks += timer() - start;
        if (actual < 0 || expected < 0) return 2;
        unsigned differs = actual != expected || actual != PY_PRED[image];
        for (int j = 0; j < N_OUTPUT; ++j) differs |= gpu[j] != cpu[j];
        mismatch += differs;
        correct += actual == TEST_Y[image];
    }
    mnist_report.correct = correct;
    mnist_report.total = N_TEST;
    mnist_report.gpu_us = average_us(gpu_ticks, N_TEST);
    mnist_report.cpu_us = average_us(cpu_ticks, N_TEST);
    mnist_report.result = mismatch ? 0xbad00001u : 0x4c474f4bu;
    printf("MNIST accuracy %u/%u, CPU score or Python prediction mismatches %u\r\n",
           correct, (unsigned)N_TEST, mismatch);
#ifndef MNIST_HOST
    mnist_report.dma_us = average_us(projection_dma_ticks, N_TEST);
    mnist_report.matrix_us = average_us(projection_matrix_ticks, N_TEST);
    mnist_report.tiles = gpu_launches;
    printf("MNIST first %lu us; mean LiLGPU %lu us, ARM %lu us, DMA %lu us, matrix dispatch and wait %lu us\r\n",
           (unsigned long)mnist_report.first_us, (unsigned long)mnist_report.gpu_us,
           (unsigned long)mnist_report.cpu_us, (unsigned long)mnist_report.dma_us,
           (unsigned long)mnist_report.matrix_us);
    Xil_DCacheFlushRange((UINTPTR)&mnist_report, sizeof(mnist_report));
#endif
    return mismatch != 0;
}
