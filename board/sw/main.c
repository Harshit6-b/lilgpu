#include "xil_io.h"
#include "xil_printf.h"
#include "t01_image.h"
#include "t07_image.h"
#include "t09_image.h"

#define GPU_BASE 0x43C00000u
#define GPU_ID 0x4c475055u
#define GPU_RAM 0x00010000u
#define GPU_RESULT 0x00003000u

static int run_image(const unsigned *words, unsigned count, unsigned expected) {
    Xil_Out32(GPU_BASE, 2u); // stop and reset the lane
    for (unsigned i = 0; i < count; ++i)
        Xil_Out32(GPU_BASE + GPU_RAM + 4u * i, words[i]);
    Xil_Out32(GPU_BASE + GPU_RAM + GPU_RESULT, 0u);
    Xil_Out32(GPU_BASE, 1u); // GO
    unsigned status = 0;
    for (unsigned i = 0; i < 1000000u; ++i) {
        status = Xil_In32(GPU_BASE + 4u);
        if (status & 2u) break;
    }
    unsigned result = Xil_In32(GPU_BASE + GPU_RAM + GPU_RESULT);
    if ((status & 2u) && !(status & 4u) && result == expected) return 0;
    xil_printf("LiLGPU lane FAIL: status=%08x result=%08x expected=%08x\r\n",
               status, result, expected);
    return 1;
}

int main(void) {
    unsigned id = Xil_In32(GPU_BASE);
    if (id != GPU_ID) {
        xil_printf("LiLGPU ID mismatch: %08x\r\n", id);
        return 1;
    }
    if (run_image(t01_words, T01_WORD_COUNT, 42u)) return 2;
    xil_printf("LiLGPU integer PASS: 17 + 25 = 42\r\n");
    if (run_image(t07_words, T07_WORD_COUNT, 0x40500000u)) return 3;
    xil_printf("LiLGPU FP32 PASS: 1.5 * 2.0 + 0.25 = 3.25\r\n");
    if (run_image(t09_words, T09_WORD_COUNT, 0x40500000u)) return 4;
    xil_printf("LiLGPU C FP32 PASS: same result from C source\r\n");
    return 0;
}
