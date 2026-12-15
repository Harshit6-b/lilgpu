#include <stdint.h>
#include "xil_printf.h"
#include "gpu_transfer.h"
#include "qwen_full_projection_data.h"

enum {
    ROWS = 896, GROUPS = 28, VALUES = 32, TILE = 16,
    A_ROW = 0, B_ROW = 2, C_WORD = 1024,
    MATRIX_CMD = 0x30, MATRIX_STATUS = 0x34,
    MATRIX_A = 0x38, MATRIX_B = 0x3c, MATRIX_C = 0x40,
    MATRIX_DIMS = 0x44, MATRIX_DONE = 2, MATRIX_FAULT = 4
};

static uint32_t activation_dma[VALUES] __attribute__((aligned(64)));
static uint32_t weight_dma[TILE * VALUES] __attribute__((aligned(64)));
static uint32_t output_dma[TILE] __attribute__((aligned(64)));
float qwen_projection_output[ROWS] __attribute__((aligned(64)));
volatile uint32_t qwen_projection_result __attribute__((aligned(64)));

static int run_projection(void)
{
    if (Xil_In32(GPU) != 0x4c475055u)
        return 1;

    Xil_Out32(GPU + MATRIX_A, A_ROW);
    Xil_Out32(GPU + MATRIX_B, B_ROW);
    Xil_Out32(GPU + MATRIX_C, C_WORD);
    Xil_Out32(GPU + MATRIX_DIMS, (2u << 16) | (TILE << 8) | 1u);
    Xil_Out32(GPU + MATRIX_STATUS, MATRIX_DONE | MATRIX_FAULT);

    for (unsigned group = 0; group < GROUPS; ++group) {
        for (unsigned i = 0; i < VALUES; ++i)
            activation_dma[i] = (uint8_t)activation[group][i];
        if (scratch_transfer(A_ROW * 64, activation_dma, sizeof activation_dma, 1))
            return 2;

        for (unsigned base = 0; base < ROWS; base += TILE) {
            for (unsigned row = 0; row < TILE; ++row) {
                for (unsigned i = 0; i < VALUES / 2; ++i) {
                    uint8_t packed = weights[base + row][group][i];
                    weight_dma[row * VALUES + i] = (uint8_t)((packed & 15) - 8);
                    weight_dma[row * VALUES + i + VALUES / 2] =
                        (uint8_t)((packed >> 4) - 8);
                }
            }
            if (scratch_transfer(B_ROW * 64, weight_dma, sizeof weight_dma, 1))
                return 3;

            Xil_Out32(GPU + MATRIX_CMD, 1);
            uint32_t status = 0;
            for (unsigned poll = 0; poll < POLL_LIMIT; ++poll) {
                status = Xil_In32(GPU + MATRIX_STATUS);
                if (status & (MATRIX_DONE | MATRIX_FAULT))
                    break;
            }
            if ((status & (MATRIX_DONE | MATRIX_FAULT)) != MATRIX_DONE) {
                xil_printf("Qwen matrix status %08x at group %d row %d\r\n",
                           (unsigned)status, (int)group, (int)base);
                return 4;
            }
            Xil_Out32(GPU + MATRIX_STATUS, MATRIX_DONE);
            if (scratch_transfer(C_WORD * 4, output_dma, sizeof output_dma, 0))
                return 5;

            for (unsigned row = 0; row < TILE; ++row) {
                unsigned index = base + row;
                int32_t dot = (int32_t)output_dma[row];
                if (dot != expected_dot[index][group]) {
                    xil_printf("Qwen dot mismatch group %d row %d: got %d expected %d\r\n",
                               (int)group, (int)index, (int)dot,
                               (int)expected_dot[index][group]);
                    return 6;
                }
                qwen_projection_output[index] +=
                    ((float)dot * weight_scale[index][group]) * activation_scale[group];
            }
        }
    }

    for (unsigned row = 0; row < ROWS; ++row) {
        float result = qwen_projection_output[row] + bias[row];
        float reference = expected_projection[row];
        float magnitude = reference < 0.0f ? -reference : reference;
        float tolerance = 1e-5f + 1e-5f * magnitude;
        float diff = result - reference;
        if (!(diff >= -tolerance && diff <= tolerance)) {
            xil_printf("Qwen scaled projection mismatch at row %d\r\n", (int)row);
            return 7;
        }
        qwen_projection_output[row] = result;
    }
    return 0;
}

int main(void)
{
    xil_printf("Qwen full Q projection: token %d\r\n", FIXTURE_TOKEN);
    int result = run_projection();
    if (result)
        xil_printf("Qwen full Q projection FAIL rc=%d\r\n", result);
    else
        xil_printf("Qwen full Q projection PASS: 25088 INT32 sums, 896 outputs with bias\r\n");
    Xil_DCacheFlushRange((UINTPTR)qwen_projection_output, sizeof qwen_projection_output);
    qwen_projection_result = result ? (uint32_t)result : 0x51504153u;
    Xil_DCacheFlushRange((UINTPTR)&qwen_projection_result, sizeof qwen_projection_result);
    return result;
}
