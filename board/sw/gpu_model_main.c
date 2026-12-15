#include <stddef.h>
#include <stdint.h>
#include <string.h>
#include "xil_cache.h"
#include "xil_io.h"
#include "xil_printf.h"

#define GPU 0x43c00000u
#define GPU_SP (GPU + 0x20000u)
#define SP_BYTES 0x60000u
#define CDMA 0x40400000u
#define CDMA_SR (CDMA + 0x04u)
#define DMA_ERRORS 0x770u
#define POLL_LIMIT 1000000u
#define LANES 16u
#define MAX_INPUTS 64u
#define MAX_OUTPUTS 16u
#define MAX_PADDED_WORDS (MAX_INPUTS * MAX_OUTPUTS)

struct dense_model {
    unsigned inputs;
    unsigned outputs;
    const uint8_t *weights;
};

/* LGD1, input and output counts, then signed INT8 weights by output row. */
static int dense_load(struct dense_model *model, const uint8_t *data, size_t size)
{
    if (size < 6 || memcmp(data, "LGD1", 4) != 0)
        return -1;
    unsigned inputs = data[4], outputs = data[5];
    if (!inputs || inputs > MAX_INPUTS || !outputs || outputs > MAX_OUTPUTS ||
        size != 6u + inputs * outputs)
        return -1;
    *model = (struct dense_model){inputs, outputs, data + 6};
    return 0;
}

static int cdma_wait(void)
{
    for (unsigned i = 0; i < POLL_LIMIT; ++i) {
        uint32_t status = Xil_In32(CDMA_SR);
        if (status & DMA_ERRORS)
            return -1;
        if (status & 2u)
            return 0;
    }
    return -2;
}

/* Buffer is cache-line aligned and owns the full last cache line. */
static int scratch_transfer(unsigned offset, uint32_t *buffer, unsigned bytes,
                            int to_gpu)
{
    UINTPTR ddr = (UINTPTR)buffer;
    if (!bytes || (ddr & 63u) || ((offset | bytes) & 3u) ||
        offset >= SP_BYTES || bytes > SP_BYTES - offset)
        return -3;
    int rc = cdma_wait();
    if (rc)
        return rc;
    uint32_t scratch = GPU_SP + offset;
    if (to_gpu)
        Xil_DCacheFlushRange(ddr, bytes);
    else
        Xil_DCacheInvalidateRange(ddr, bytes);
    Xil_Out32(CDMA + 0x18u, to_gpu ? (uint32_t)ddr : scratch);
    Xil_Out32(CDMA + 0x20u, to_gpu ? scratch : (uint32_t)ddr);
    Xil_Out32(CDMA + 0x28u, bytes);
    rc = cdma_wait();
    if (!to_gpu)
        Xil_DCacheInvalidateRange(ddr, bytes);
    return rc;
}

static uint32_t packed_input[MAX_INPUTS] __attribute__((aligned(64)));
static uint32_t packed_weights[MAX_PADDED_WORDS] __attribute__((aligned(64)));
static uint32_t output[MAX_OUTPUTS] __attribute__((aligned(64)));

static unsigned dense_run(const struct dense_model *model, const int8_t *input)
{
    unsigned blocks = (model->inputs + LANES - 1u) / LANES;
    unsigned stride = blocks * LANES;
    unsigned weights_offset = stride * sizeof(uint32_t);
    unsigned output_offset = weights_offset * (1u + model->outputs);
    for (unsigned k = 0; k < stride; ++k)
        packed_input[k] = k < model->inputs ? (uint8_t)input[k] : 0u;
    for (unsigned row = 0; row < model->outputs; ++row)
        for (unsigned k = 0; k < stride; ++k)
            packed_weights[row * stride + k] = k < model->inputs ?
                model->weights[row * model->inputs + k] : 0u;
    if (scratch_transfer(0, packed_input, weights_offset, 1))
        return 3;
    if (scratch_transfer(weights_offset, packed_weights,
                         weights_offset * model->outputs, 1))
        return 4;

    Xil_Out32(GPU + 0x34u, 6u);
    Xil_Out32(GPU + 0x38u, 0u);
    Xil_Out32(GPU + 0x3cu, blocks);
    Xil_Out32(GPU + 0x40u, output_offset / sizeof(uint32_t));
    Xil_Out32(GPU + 0x44u, (blocks << 16) | (model->outputs << 8) | 1u);
    Xil_Out32(GPU + 0x48u, 0u);
    Xil_Out32(GPU + 0x30u, 1u);
    for (unsigned i = 0; i < POLL_LIMIT; ++i) {
        uint32_t status = Xil_In32(GPU + 0x34u);
        if (status & 4u)
            return 5;
        if (status & 2u) {
            Xil_Out32(GPU + 0x34u, 2u);
            return scratch_transfer(output_offset, output,
                                    model->outputs * sizeof(uint32_t), 0) ? 7u : 0u;
        }
    }
    return 6;
}

static int signed_weight(uint8_t value)
{
    return value < 128u ? value : (int)value - 256;
}

/* CPU and GPU traverse independent layouts. Nineteen inputs exercise padding
 * and accumulation across two hardware blocks. */
static const uint8_t model_blob[] = {
    'L', 'G', 'D', '1', 19, 3,
    2, 1, 3, 0, 255, 254, 5, 2, 1, 2, 3, 4, 1, 0, 250, 2, 11, 9, 253,
    1, 0, 2, 1, 5, 1, 254, 3, 2, 251, 2, 8, 0, 3, 4, 2, 252, 5, 7,
    11, 0, 1, 3, 255, 5, 1, 0, 2, 253, 3, 0, 0, 6, 1, 2, 1, 252, 10,
};
static const int8_t input[] = {
    3, -2, 1, 12, 2, -5, 3, -5, 5, 7, -2, 1, 1, 4, -2, 6, 2, -4, 3,
};

/* XSDB fills this initialized DDR object after downloading the ELF. */
struct model_mailbox {
    volatile uint32_t size;
    uint8_t bytes[6 + MAX_INPUTS * MAX_OUTPUTS];
};
struct model_mailbox lilgpu_model_mailbox = {0, {1}};

/* Read by XSDB when the UART is already owned by an open terminal. */
volatile uint32_t lilgpu_model_result;

int main(void)
{
    struct dense_model model;
    unsigned rc;
    uint32_t external_size = lilgpu_model_mailbox.size;
    const uint8_t *data = external_size ? lilgpu_model_mailbox.bytes : model_blob;
    size_t size = external_size ? external_size : sizeof(model_blob);
    if (Xil_In32(GPU) != 0x4c475055u)
        rc = 1;
    else if (external_size > sizeof(lilgpu_model_mailbox.bytes) ||
             dense_load(&model, data, size) ||
             model.inputs != sizeof(input))
        rc = 2;
    else {
        rc = dense_run(&model, input);
        for (unsigned row = 0; !rc && row < model.outputs; ++row) {
            int32_t expected = 0;
            for (unsigned k = 0; k < model.inputs; ++k)
                expected += input[k] * signed_weight(model.weights[row * model.inputs + k]);
            if (output[row] != (uint32_t)expected) {
                xil_printf("LiLGPU model mismatch row=%d got=%08x expected=%08x\r\n",
                           row, output[row], (uint32_t)expected);
                rc = 8;
            }
        }
    }
    if (rc)
        xil_printf("LiLGPU INT8 dense model FAIL stage=%d dma=%08x matrix=%08x\r\n",
                   rc, Xil_In32(CDMA_SR), Xil_In32(GPU + 0x34u));
    else {
        xil_printf("LiLGPU INT8 dense model PASS source=%s outputs=",
                   external_size ? "external" : "embedded");
        for (unsigned row = 0; row < model.outputs; ++row)
            xil_printf("%s%d", row ? "," : "", (int32_t)output[row]);
        xil_printf("\r\n");
    }
    lilgpu_model_result = rc ? 0xbad00000u | rc : 0x4c474f4bu;
    Xil_DCacheFlushRange((UINTPTR)&lilgpu_model_result, sizeof(lilgpu_model_result));
    return (int)rc;
}
