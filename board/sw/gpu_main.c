#include "xil_io.h"
#include "xil_cache.h"
#include "xil_printf.h"
#include <stdint.h>

#define GPU_BASE 0x43C00000u
#define GPU_CODE 0x00010000u
#define GPU_SP   0x00020000u
#define GPU_ID   0x4c475055u
#define CDMA_BASE 0x40400000u
#define CDMA_SR   0x04u
#define CDMA_SRC  0x18u
#define CDMA_DST  0x20u
#define CDMA_BTT  0x28u
#define DMA_WORDS 256u

static uint32_t input[DMA_WORDS] __attribute__((aligned(64)));
static uint32_t output[DMA_WORDS] __attribute__((aligned(64)));

static int dma_copy(uint32_t src, uint32_t dst, uint32_t bytes) {
    uint32_t status = 0;
    for (unsigned i = 0; i < 1000000u; ++i) {
        status = Xil_In32(CDMA_BASE + CDMA_SR);
        if (status & 0x770u) return -1;
        if (status & 2u) break;
    }
    if (!(status & 2u)) return -2;
    Xil_Out32(CDMA_BASE + CDMA_SRC, src);
    Xil_Out32(CDMA_BASE + CDMA_DST, dst);
    Xil_Out32(CDMA_BASE + CDMA_BTT, bytes);
    for (unsigned i = 0; i < 1000000u; ++i) {
        status = Xil_In32(CDMA_BASE + CDMA_SR);
        if (status & 0x770u) return -3;
        if (status & 2u) return 0;
    }
    return -4;
}

static const unsigned program[] = {
    0xe3a00201u, // MOV r0, #0x10000000
    0xe5901000u, // LDR r1, [r0]
    0xe2811001u, // ADD r1, r1, #1
    0xe5801004u, // STR r1, [r0, #4]
    0xe7f000f0u  // halt
};

int main(void) {
    if (Xil_In32(GPU_BASE) != GPU_ID) {
        xil_printf("LiLGPU GPU ID mismatch\r\n");
        return 1;
    }
    Xil_Out32(GPU_BASE + 0x18u, 1u);
    for (unsigned i = 0; i < sizeof(program) / sizeof(program[0]); ++i)
        Xil_Out32(GPU_BASE + GPU_CODE + 4u * i, program[i]);
    for (unsigned i = 0; i < DMA_WORDS; ++i) {
        input[i] = 0x10000000u + i;
        output[i] = 0;
    }
    input[0] = 41u;
    Xil_DCacheFlushRange((UINTPTR)input, sizeof(input));
    Xil_DCacheFlushRange((UINTPTR)output, sizeof(output));
    int dma_rc = dma_copy((uint32_t)(UINTPTR)input, GPU_BASE + GPU_SP,
                          sizeof(input));
    if (dma_rc) {
        xil_printf("LiLGPU DMA load FAIL rc=%d sr=%08x\r\n", dma_rc,
                   Xil_In32(CDMA_BASE + CDMA_SR));
        return 2;
    }
    Xil_Out32(GPU_BASE, 1u);

    unsigned status = 0;
    for (unsigned i = 0; i < 1000000u; ++i) {
        status = Xil_In32(GPU_BASE + 4u);
        if (status & 2u) break;
    }
    if ((status & 6u) != 6u) {
        xil_printf("LiLGPU GPU completion/IRQ FAIL status=%08x\r\n", status);
        xil_printf("LiLGPU memory counts commit/done/start/issue=%08x state=%08x\r\n",
                   Xil_In32(GPU_BASE + 0x28u), Xil_In32(GPU_BASE + 0x2cu));
        xil_printf("LiLGPU front counts retire/write/decode/fetch=%08x state=%08x pc0=%08x\r\n",
                   Xil_In32(GPU_BASE + 0x64u), Xil_In32(GPU_BASE + 0x68u),
                   Xil_In32(GPU_BASE + 0x6cu));
        return 3;
    }
    dma_rc = dma_copy(GPU_BASE + GPU_SP, (uint32_t)(UINTPTR)output,
                      sizeof(output));
    if (dma_rc) {
        xil_printf("LiLGPU DMA unload FAIL rc=%d sr=%08x\r\n", dma_rc,
                   Xil_In32(CDMA_BASE + CDMA_SR));
        return 4;
    }
    Xil_DCacheInvalidateRange((UINTPTR)output, sizeof(output));
    for (unsigned i = 0; i < DMA_WORDS; ++i) {
        uint32_t want = i == 1 ? 42u : input[i];
        if (output[i] != want) {
            xil_printf("LiLGPU result FAIL word=%d got=%08x want=%08x\r\n",
                       i, output[i], want);
            return 5;
        }
    }
    Xil_Out32(GPU_BASE + 0x20u, 1u);
    Xil_Out32(GPU_BASE, 2u);

    static const uint32_t fp_program[] = {
        0xe3a00201u, 0xed900a00u, 0xedd00a01u, 0xed901a02u,
        0xeea00a81u, 0xed800a03u, 0xe7f000f0u
    };
    for (unsigned i = 0; i < sizeof(fp_program) / sizeof(fp_program[0]); ++i)
        Xil_Out32(GPU_BASE + GPU_CODE + 4u * i, fp_program[i]);
    Xil_Out32(GPU_BASE + GPU_SP + 0u, 0x3f800000u);
    Xil_Out32(GPU_BASE + GPU_SP + 4u, 0x40000000u);
    Xil_Out32(GPU_BASE + GPU_SP + 8u, 0x40400000u);
    Xil_Out32(GPU_BASE + GPU_SP + 12u, 0u);
    Xil_Out32(GPU_BASE, 1u);
    unsigned fp_status = 0;
    for (unsigned i = 0; i < 1000000u; ++i) {
        fp_status = Xil_In32(GPU_BASE + 4u);
        if ((fp_status & 6u) == 6u) break;
    }
    uint32_t fp_got = Xil_In32(GPU_BASE + GPU_SP + 12u);
    if ((fp_status & 6u) != 6u || fp_got != 0x40e00000u) {
        xil_printf("LiLGPU FP32 FMA FAIL status=%08x got=%08x\r\n",
                   fp_status, fp_got);
        return 6;
    }
    Xil_Out32(GPU_BASE + 0x20u, 1u);
    Xil_Out32(GPU_BASE, 2u);

    for (unsigned lane = 0; lane < 16u; ++lane) {
        Xil_Out32(GPU_BASE + GPU_SP + 4u * (100u * 16u + lane), lane + 1u);
        Xil_Out32(GPU_BASE + GPU_SP + 4u * (101u * 16u + lane), (uint32_t)-1);
        Xil_Out32(GPU_BASE + GPU_SP + 4u * (200u * 16u + lane), 2u);
        Xil_Out32(GPU_BASE + GPU_SP + 4u * (201u * 16u + lane), (uint32_t)-3);
    }
    Xil_Out32(GPU_BASE + 0x38u, 100u);
    Xil_Out32(GPU_BASE + 0x3cu, 200u);
    Xil_Out32(GPU_BASE + 0x40u, 10000u);
    Xil_Out32(GPU_BASE + 0x44u, (1u << 16) | (2u << 8) | 2u);
    Xil_Out32(GPU_BASE + 0x30u, 1u);
    unsigned matrix_status = 0;
    for (unsigned i = 0; i < 1000000u; ++i) {
        matrix_status = Xil_In32(GPU_BASE + 0x34u);
        if (matrix_status & 6u) break;
    }
    static const uint32_t matrix_expected[] = {272u, (uint32_t)-408,
                                               (uint32_t)-32, 48u};
    if (!(matrix_status & 2u)) {
        xil_printf("LiLGPU matrix FAIL status=%08x\r\n", matrix_status);
        return 7;
    }
    for (unsigned i = 0; i < 4u; ++i) {
        uint32_t got = Xil_In32(GPU_BASE + GPU_SP + 4u * (10000u + i));
        if (got != matrix_expected[i]) {
            xil_printf("LiLGPU matrix FAIL word=%d got=%08x want=%08x\r\n",
                       i, got, matrix_expected[i]);
            return 8;
        }
    }
    Xil_Out32(GPU_BASE + 0x34u, 2u);

    for (unsigned lane = 0; lane < 16u; ++lane) {
        float number = (float)(lane + 1u);
        uint32_t raw;
        __builtin_memcpy(&raw, &number, sizeof(raw));
        Xil_Out32(GPU_BASE + GPU_SP + 4u * (300u * 16u + lane), raw);
        Xil_Out32(GPU_BASE + GPU_SP + 4u * (400u * 16u + lane), 0x3f000000u);
    }
    Xil_Out32(GPU_BASE + 0x38u, 300u);
    Xil_Out32(GPU_BASE + 0x3cu, 400u);
    Xil_Out32(GPU_BASE + 0x40u, 11000u);
    Xil_Out32(GPU_BASE + 0x44u, (1u << 16) | (1u << 8) | 1u);
    Xil_Out32(GPU_BASE + 0x48u, 1u);
    Xil_Out32(GPU_BASE + 0x30u, 1u);
    matrix_status = 0;
    for (unsigned i = 0; i < 1000000u; ++i) {
        matrix_status = Xil_In32(GPU_BASE + 0x34u);
        if (matrix_status & 6u) break;
    }
    uint32_t fp_matrix_got = Xil_In32(GPU_BASE + GPU_SP + 4u * 11000u);
    if (!(matrix_status & 2u) || fp_matrix_got != 0x42880000u) {
        xil_printf("LiLGPU FP matrix FAIL status=%08x got=%08x\r\n",
                   matrix_status, fp_matrix_got);
        return 9;
    }
    Xil_Out32(GPU_BASE + 0x34u, 2u);

    static const uint32_t sfu_input[] = {0x3f800000u, 0x40000000u,
                                         0x40800000u, 0xc0000000u};
    for (unsigned op = 0; op < 4u; ++op) {
        Xil_Out32(GPU_BASE + 0x58u, sfu_input[op]);
        Xil_Out32(GPU_BASE + 0x5cu, op);
        Xil_Out32(GPU_BASE + 0x50u, 1u);
        unsigned sfu_status = 0;
        for (unsigned i = 0; i < 1000000u; ++i) {
            sfu_status = Xil_In32(GPU_BASE + 0x54u);
            if (sfu_status & 6u) break;
        }
        uint32_t got = Xil_In32(GPU_BASE + 0x60u);
        int match = op == 0u ? (got >= 0x402df800u && got <= 0x402df900u)
                  : op == 3u ? got == 0u : got == 0x3f000000u;
        if (!(sfu_status & 2u) || !match) {
            xil_printf("LiLGPU SFU FAIL op=%d status=%08x got=%08x\r\n",
                       op, sfu_status, got);
            return 10;
        }
        Xil_Out32(GPU_BASE + 0x54u, 2u);
    }
    for (unsigned lane = 0; lane < 16u; ++lane) {
        float x = lane < 8u ? (float)(lane + 1u) : 0.0f;
        float x_div_8 = x * 0.125f;
        uint32_t x_bits, div_bits;
        __builtin_memcpy(&x_bits, &x, sizeof(x_bits));
        __builtin_memcpy(&div_bits, &x_div_8, sizeof(div_bits));
        Xil_Out32(GPU_BASE + GPU_SP + 4u * (500u * 16u + lane), x_bits);
        Xil_Out32(GPU_BASE + GPU_SP + 4u * (600u * 16u + lane), div_bits);
        if (lane < 8u) {
            Xil_Out32(GPU_BASE + GPU_SP + 4u * lane, x_bits);
            Xil_Out32(GPU_BASE + GPU_SP + 64u + 4u * lane, 0u);
        }
    }
    Xil_Out32(GPU_BASE + 0x38u, 500u);
    Xil_Out32(GPU_BASE + 0x3cu, 600u);
    Xil_Out32(GPU_BASE + 0x40u, 12000u);
    Xil_Out32(GPU_BASE + 0x44u, (1u << 16) | (1u << 8) | 1u);
    Xil_Out32(GPU_BASE + 0x30u, 1u);
    matrix_status = 0;
    for (unsigned i = 0; i < 1000000u; ++i) {
        matrix_status = Xil_In32(GPU_BASE + 0x34u);
        if (matrix_status & 6u) break;
    }
    uint32_t mean_square = Xil_In32(GPU_BASE + GPU_SP + 4u * 12000u);
    if (!(matrix_status & 2u) || mean_square != 0x41cc0000u) {
        xil_printf("LiLGPU RMS mean FAIL status=%08x value=%08x\r\n",
                   matrix_status, mean_square);
        return 11;
    }
    Xil_Out32(GPU_BASE + 0x34u, 2u);
    Xil_Out32(GPU_BASE + 0x58u, mean_square);
    Xil_Out32(GPU_BASE + 0x5cu, 2u);
    Xil_Out32(GPU_BASE + 0x50u, 1u);
    unsigned norm_sfu_status = 0;
    for (unsigned i = 0; i < 1000000u; ++i) {
        norm_sfu_status = Xil_In32(GPU_BASE + 0x54u);
        if (norm_sfu_status & 6u) break;
    }
    uint32_t inv_rms_bits = Xil_In32(GPU_BASE + 0x60u);
    if (!(norm_sfu_status & 2u)) return 12;
    Xil_Out32(GPU_BASE + 0x54u, 2u);
    Xil_Out32(GPU_BASE + GPU_SP + 0x100u, inv_rms_bits);
    Xil_Out32(GPU_BASE + GPU_SP + 0x104u, 0u);
    static const uint32_t norm_program[] = {
        0xee102010u, 0xe3a00201u, 0xe0800102u, 0xe3a01201u,
        0xe2811c01u, 0xed900a00u, 0xedd10a00u, 0xed911a01u,
        0xeea01a20u, 0xed801a10u, 0xe7f000f0u
    };
    for (unsigned i = 0; i < sizeof(norm_program) / sizeof(norm_program[0]); ++i)
        Xil_Out32(GPU_BASE + GPU_CODE + 4u * i, norm_program[i]);
    Xil_Out32(GPU_BASE, 1u);
    unsigned norm_status = 0;
    for (unsigned i = 0; i < 1000000u; ++i) {
        norm_status = Xil_In32(GPU_BASE + 4u);
        if ((norm_status & 6u) == 6u) break;
    }
    float inv_rms;
    __builtin_memcpy(&inv_rms, &inv_rms_bits, sizeof(inv_rms));
    if ((norm_status & 6u) != 6u) return 13;
    for (unsigned lane = 0; lane < 8u; ++lane) {
        float expected = (float)(lane + 1u) * inv_rms;
        uint32_t expected_bits;
        __builtin_memcpy(&expected_bits, &expected, sizeof(expected_bits));
        uint32_t got = Xil_In32(GPU_BASE + GPU_SP + 64u + 4u * lane);
        if (got != expected_bits) {
            xil_printf("LiLGPU RMS output FAIL lane=%d got=%08x want=%08x\r\n",
                       lane, got, expected_bits);
            return 14;
        }
    }
    Xil_Out32(GPU_BASE + 0x20u, 1u);
    Xil_Out32(GPU_BASE, 2u);
    xil_printf("LiLGPU GPU DMA, matrix, SFU, and RMS norm PASS\r\n");
    return 0;
}
