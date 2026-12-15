#ifndef LILGPU_DECIDE_PROJECTION_H
#define LILGPU_DECIDE_PROJECTION_H

/* The low byte is centered so both operands fit signed INT8.
 * x = 256 * high + centered_low + 128. */
static inline int decide_low(int16_t x)
{
    return (int)((uint16_t)x & 255u) - 128;
}

static inline int decide_high(int16_t x)
{
    return (x - decide_low(x) - 128) / 256;
}

#ifdef LILGPU_DECIDE_BOARD
#include "gpu_transfer.h"
#include "xil_printf.h"
#ifdef LILGPU_PROFILE_PROJECTION
static uint64_t projection_dma_ticks, projection_matrix_ticks;
static int projection_transfer(unsigned offset, uint32_t *data, unsigned bytes, int to_gpu)
{
    uint64_t begin = timer();
    int rc = scratch_transfer(offset, data, bytes, to_gpu);
    projection_dma_ticks += timer() - begin;
    return rc;
}
#else
#define projection_transfer scratch_transfer
#endif
#endif

enum { TILE_M = 8, TILE_N = 16, TILE_K = 768 };
static uint32_t gpu_a[2 * TILE_M * TILE_K] __attribute__((aligned(64)));
static uint32_t gpu_b[TILE_N * TILE_K] __attribute__((aligned(64)));
static uint32_t gpu_c[2 * TILE_M * TILE_N] __attribute__((aligned(64)));
#ifdef LILGPU_DECIDE_BOARD
static unsigned gpu_launches;
static void projection_fail(const char *stage)
{
#ifdef LILGPU_DECIDE_STATUS_ADDR
    volatile uint32_t *control = (volatile uint32_t *)LILGPU_DECIDE_STATUS_ADDR;
    control[0] = 0xbad00003u;
    Xil_DCacheFlushRange((UINTPTR)control, 64);
#endif
    xil_printf("Decide FPGA FAIL %s dma=%08x matrix=%08x\r\n", stage,
               Xil_In32(CDMA_SR), Xil_In32(GPU + 0x34u));
    exit(3);
}
#else
static void projection_fail(const char *stage)
{
    fprintf(stderr, "Decide tile emulation FAIL %s\n", stage);
    exit(3);
}
#endif

static void project(const int16_t *x, int rows, const Mat *w, int64_t *acc)
{
    unsigned blocks = (w->k + 15u) / 16u;
    unsigned stride = blocks * 16u;
#ifdef LILGPU_DECIDE_BOARD
    unsigned b_offset = sizeof(gpu_a);
    unsigned c_offset = b_offset + sizeof(gpu_b);
#endif
    if (stride > TILE_K)
        projection_fail("projection dimensions");

    for (int n = 0; n < w->n; n += TILE_N) {
        unsigned cols = w->n - n < TILE_N ? w->n - n : TILE_N;
        int sums[TILE_N] = {0};
        for (unsigned j = 0; j < cols; ++j) {
            for (unsigned k = 0; k < stride; ++k) {
                int weight = k < (unsigned)w->k ? w->q[k * w->n + n + j] : 0;
                gpu_b[j * stride + k] = (uint8_t)weight;
                sums[j] += weight;
            }
        }
#ifdef LILGPU_DECIDE_BOARD
        if (projection_transfer(b_offset, gpu_b, cols * stride * 4u, 1))
            projection_fail("weights DMA");
#endif
        for (int m = 0; m < rows; m += TILE_M) {
            unsigned count = rows - m < TILE_M ? rows - m : TILE_M;
            for (unsigned i = 0; i < count; ++i) {
                for (unsigned k = 0; k < stride; ++k) {
                    int16_t value = k < (unsigned)w->k ? x[(m + i) * w->k + k] : 0;
                    gpu_a[(2 * i) * stride + k] = (uint8_t)decide_high(value);
                    gpu_a[(2 * i + 1) * stride + k] = (uint8_t)decide_low(value);
                }
            }
#ifdef LILGPU_DECIDE_BOARD
            if (projection_transfer(0, gpu_a, 2u * count * stride * 4u, 1))
                projection_fail("activations DMA");

#ifdef LILGPU_PROFILE_PROJECTION
            uint64_t begin = timer();
#endif
            Xil_Out32(GPU + 0x34u, 6u);
            Xil_Out32(GPU + 0x38u, 0);
            Xil_Out32(GPU + 0x3cu, b_offset / 64u);
            Xil_Out32(GPU + 0x40u, c_offset / 4u);
            Xil_Out32(GPU + 0x44u, (blocks << 16) | (cols << 8) | (2u * count));
            Xil_Out32(GPU + 0x48u, 0);
            Xil_Out32(GPU + 0x30u, 1);
            uint32_t status = 0;
            for (unsigned poll = 0; poll < POLL_LIMIT; ++poll) {
                status = Xil_In32(GPU + 0x34u);
                if (status & 6u)
                    break;
            }
            if ((status & 6u) != 2u)
                projection_fail("matrix completion");
            Xil_Out32(GPU + 0x34u, 2u);
#ifdef LILGPU_PROFILE_PROJECTION
            projection_matrix_ticks += timer() - begin;
#endif
            if (projection_transfer(c_offset, gpu_c, 2u * count * cols * 4u, 0))
                projection_fail("result DMA");
            ++gpu_launches;
#else
            for (unsigned i = 0; i < 2u * count; ++i)
                for (unsigned j = 0; j < cols; ++j) {
                    int32_t sum = 0;
                    for (unsigned k = 0; k < stride; ++k)
                        sum += (int8_t)gpu_a[i * stride + k] * (int8_t)gpu_b[j * stride + k];
                    gpu_c[i * cols + j] = (uint32_t)sum;
                }
#endif
            for (unsigned i = 0; i < count; ++i)
                for (unsigned j = 0; j < cols; ++j)
                    acc[(m + i) * w->n + n + j] =
                        256 * (int64_t)(int32_t)gpu_c[(2 * i) * cols + j] +
                        (int32_t)gpu_c[(2 * i + 1) * cols + j] + 128 * sums[j];
        }
    }
}
#endif
