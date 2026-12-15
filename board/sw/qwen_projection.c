#include <stdint.h>
#include "xil_printf.h"
#include "gpu_transfer.h"

enum {
    INPUT_COUNT = 32, OUTPUT_COUNT = 4, K_BLOCKS = 2,
    A_ROW = 100, B_ROW = 200, C_WORD = 10000,
    ROW_BYTES = 64, CACHE_LINE_WORDS = 16,
    MATRIX_CMD = 0x30, MATRIX_STATUS = 0x34,
    MATRIX_A = 0x38, MATRIX_B = 0x3c, MATRIX_C = 0x40,
    MATRIX_DIMS = 0x44, MATRIX_DONE = 2, MATRIX_FAULT = 4
};

/* Input group 0 and output rows 0–3 from sw/qwen/projection_fixture.json. */
static const int8_t input[INPUT_COUNT] = {
        -116, -79, -42, -5, 32, 69, 106, -112, -75, -38, -1, 36, 73, 110, -108, -71,
        -34, 3, 40, 77, 114, -104, -67, -30, 7, 44, 81, 118, -100, -63, -26, 11,
};

static const int8_t weights[OUTPUT_COUNT][INPUT_COUNT] = {
    {
        0, 1, -2, -3, -1, 1, -1, 0, -4, 1, 2, -5, -2, 0, 3, 0,
        1, -3, 4, -4, 4, 0, 0, 1, 0, 2, -8, 1, -2, 2, 1, 2,
    },
    {
        -1, 0, -4, -3, 0, -5, 2, 2, -3, -2, 0, -6, -1, -2, 2, 0,
        3, -1, 7, -2, 3, -2, 1, 2, -2, 2, -8, 1, -1, 4, 1, 3,
    },
    {
        2, 3, -4, -5, 1, -3, -1, 3, -7, -1, 0, -8, -3, 1, 3, 2,
        2, -4, 7, -6, 2, 2, -1, 2, 2, 3, -3, -1, -1, 1, 3, 1,
    },
    {
        -1, 2, -3, 1, 6, -3, 2, 0, -5, -5, -3, -6, 2, -2, 1, 1,
        7, -2, -1, -8, 3, 2, -3, 2, -2, 6, -8, -1, 0, 7, 2, 6,
    },
};

static const int32_t expected[OUTPUT_COUNT] = {-576, -639, -1673, -1193};

static uint32_t input_dma[INPUT_COUNT] __attribute__((aligned(64)));
static uint32_t weight_dma[OUTPUT_COUNT][INPUT_COUNT] __attribute__((aligned(64)));
static uint32_t output_dma[CACHE_LINE_WORDS] __attribute__((aligned(64)));

int main(void)
{
    uint32_t id = Xil_In32(GPU);
    if (id != 0x4c475055u) {
        xil_printf("Qwen projection FAIL: GPU ID %08x\r\n", (unsigned)id);
        return 1;
    }

    for (unsigned i = 0; i < INPUT_COUNT; ++i)
        input_dma[i] = (uint8_t)input[i];
    for (unsigned row = 0; row < OUTPUT_COUNT; ++row)
        for (unsigned i = 0; i < INPUT_COUNT; ++i)
            weight_dma[row][i] = (uint8_t)weights[row][i];

    int rc = scratch_transfer(A_ROW * ROW_BYTES, input_dma, sizeof input_dma, 1);
    if (!rc)
        rc = scratch_transfer(B_ROW * ROW_BYTES, weight_dma[0], sizeof weight_dma, 1);
    if (rc) {
        xil_printf("Qwen projection FAIL: DMA upload rc=%d\r\n", rc);
        return 2;
    }

    Xil_Out32(GPU + MATRIX_STATUS, MATRIX_DONE | MATRIX_FAULT);
    Xil_Out32(GPU + MATRIX_A, A_ROW);
    Xil_Out32(GPU + MATRIX_B, B_ROW);
    Xil_Out32(GPU + MATRIX_C, C_WORD);
    Xil_Out32(GPU + MATRIX_DIMS, (K_BLOCKS << 16) | (OUTPUT_COUNT << 8) | 1);
    Xil_Out32(GPU + MATRIX_CMD, 1);

    uint32_t status = 0;
    for (unsigned i = 0; i < POLL_LIMIT; ++i) {
        status = Xil_In32(GPU + MATRIX_STATUS);
        if (status & (MATRIX_DONE | MATRIX_FAULT))
            break;
    }
    if ((status & (MATRIX_DONE | MATRIX_FAULT)) != MATRIX_DONE) {
        xil_printf("Qwen projection FAIL: matrix status=%08x\r\n", (unsigned)status);
        return 3;
    }
    Xil_Out32(GPU + MATRIX_STATUS, MATRIX_DONE);

    rc = scratch_transfer(C_WORD * sizeof(uint32_t), output_dma,
                          OUTPUT_COUNT * sizeof(uint32_t), 0);
    if (rc) {
        xil_printf("Qwen projection FAIL: DMA readback rc=%d\r\n", rc);
        return 4;
    }

    int failed = 0;
    for (unsigned row = 0; row < OUTPUT_COUNT; ++row) {
        int32_t result = (int32_t)output_dma[row];
        xil_printf("Qwen projection row %d: got %d expected %d\r\n",
                   (int)row, (int)result, (int)expected[row]);
        failed |= result != expected[row];
    }
    xil_printf("Qwen projection %s\r\n", failed ? "FAIL" : "PASS");
    return failed;
}
