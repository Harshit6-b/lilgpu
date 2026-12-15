#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "gpu_transfer.h"
#include "showcase_data.h"

enum { PIXELS = 784, DIGITS = 10, SAMPLES = 20, B = PIXELS * 4, C = B * (1 + DIGITS) };
#define BOARD_TIMER_HZ 333333343u
static uint32_t input[PIXELS] __attribute__((aligned(64)));
static uint32_t weights[PIXELS * DIGITS] __attribute__((aligned(64)));
static uint32_t output[16] __attribute__((aligned(64)));
volatile uint32_t showcase_report[8] __attribute__((aligned(64)));

static uint64_t ticks(void)
{
    uint32_t hi, lo;
    do {
        hi = Xil_In32(0xf8f00204u);
        lo = Xil_In32(0xf8f00200u);
    } while (hi != Xil_In32(0xf8f00204u));
    return ((uint64_t)hi << 32) | lo;
}

static uint32_t ns(uint64_t count)
{
    return count * 1000000000ull / BOARD_TIMER_HZ;
}

static int classify(const int8_t *pixels, int *prediction, float logits[DIGITS], uint32_t *matrix_ticks)
{
    for (int k = 0; k < PIXELS; ++k) input[k] = (uint8_t)pixels[k];
    if (scratch_transfer(0, input, B, 1)) return 1;
    Xil_Out32(GPU + 0x34, 6);
    Xil_Out32(GPU + 0x38, 0);
    Xil_Out32(GPU + 0x3c, B / 64);
    Xil_Out32(GPU + 0x40, C / 4);
    Xil_Out32(GPU + 0x44, (PIXELS / 16 << 16) | (DIGITS << 8) | 1);
    Xil_Out32(GPU + 0x48, 0);
    uint64_t matrix_start = matrix_ticks ? ticks() : 0;
    Xil_Out32(GPU + 0x30, 1);
    uint32_t status = 0;
    for (unsigned i = 0; i < POLL_LIMIT; ++i) {
        status = Xil_In32(GPU + 0x34);
        if (status & 6) break;
    }
    if ((status & 6) != 2) return 2;
    if (matrix_ticks) *matrix_ticks = (uint32_t)(ticks() - matrix_start);
    Xil_Out32(GPU + 0x34, 2);
    if (scratch_transfer(C, output, DIGITS * 4, 0)) return 3;
    int best = 0;
    for (int j = 0; j < DIGITS; ++j) {
        logits[j] = (float)((int32_t)output[j] + qbias[j]) / logit_scale;
        if (logits[j] > logits[best]) best = j;
    }
    *prediction = best;
    return 0;
}

#ifdef MNIST_LIVE
extern char inbyte(void);
extern void outbyte(char);

static void send_word(uint32_t word)
{
    for (unsigned shift = 0; shift < 32; shift += 8)
        outbyte((char)(word >> shift));
}

static void serve_digits(void)
{
    uint32_t sync = 0;
    static int8_t pixels[PIXELS];
    for (;;) {
        while (sync != 0x314d474cu) /* ASCII LGM1 */
            sync = (sync >> 8) | ((uint32_t)(uint8_t)inbyte() << 24);
        sync = 0;
        for (int i = 0; i < PIXELS; ++i)
            pixels[i] = (int8_t)inbyte();
        float logits[DIGITS] = {0};
        int digit = -1;
        uint64_t start = ticks();
        uint32_t matrix_ticks = 0;
        int rc = classify(pixels, &digit, logits, &matrix_ticks);
        uint32_t elapsed = (uint32_t)(ticks() - start);
        send_word(0x3352474cu); /* ASCII LGR3 */
        send_word((uint32_t)rc);
        send_word((uint32_t)digit);
        send_word(elapsed);
        send_word(matrix_ticks);
        send_word(BOARD_TIMER_HZ);
        for (int i = 0; i < DIGITS; ++i) {
            uint32_t bits;
            memcpy(&bits, &logits[i], sizeof(bits));
            send_word(bits);
        }
    }
}
#endif

int main(void)
{
    Xil_Out32(0xf8f00208u, Xil_In32(0xf8f00208u) | 1u);
    for (int j = 0; j < DIGITS; ++j)
        for (int k = 0; k < PIXELS; ++k)
            weights[j * PIXELS + k] = (uint8_t)qweights[k * DIGITS + j];
    uint64_t start = ticks();
    if (scratch_transfer(B, weights, sizeof(weights), 1)) return 1;
    showcase_report[1] = ns(ticks() - start);
#ifdef MNIST_LIVE
    serve_digits();
#endif
    uint64_t total = 0;
    for (int i = 0; i < SAMPLES; ++i) {
        int digit;
        float logits[DIGITS];
        start = ticks();
        int rc = classify(samples + i * PIXELS, &digit, logits, NULL);
        uint64_t elapsed = ticks() - start;
        if (rc) return rc;
        total += elapsed;
        if (!i) showcase_report[2] = ns(elapsed);
        if (i == 6) showcase_report[3] = ns(elapsed);
        showcase_report[5] += digit == labels[i];
        for (int j = 0; j < DIGITS; ++j) {
            uint32_t bits;
            memcpy(&bits, &logits[j], sizeof(bits));
            showcase_report[6] += bits != expected[i * DIGITS + j];
        }
    }
    showcase_report[4] = ns(total) / SAMPLES;
    showcase_report[7] = SAMPLES;
    showcase_report[0] = showcase_report[6] ? 0xbad00001u : 0x4c474f4bu;
    Xil_DCacheFlushRange((UINTPTR)showcase_report, sizeof(showcase_report));
    printf("MNIST showcase: correct=%lu/%d, mismatched logits=%lu, first=%lu ns, sample 6=%lu ns, mean=%lu ns, upload=%lu ns\r\n",
           (unsigned long)showcase_report[5], SAMPLES, (unsigned long)showcase_report[6],
           (unsigned long)showcase_report[2], (unsigned long)showcase_report[3],
           (unsigned long)showcase_report[4], (unsigned long)showcase_report[1]);
    return showcase_report[6] != 0;
}
