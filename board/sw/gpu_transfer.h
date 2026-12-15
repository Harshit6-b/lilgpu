#ifndef LILGPU_GPU_TRANSFER_H
#define LILGPU_GPU_TRANSFER_H

#include <stdint.h>
#include "xil_cache.h"
#include "xil_io.h"

#define GPU 0x43c00000u
#define GPU_SP (GPU + 0x20000u)
#define SP_BYTES 0x60000u
#define CDMA 0x40400000u
#define CDMA_SR (CDMA + 0x04u)
#define DMA_ERRORS 0x770u
#define POLL_LIMIT 1000000u

static inline int cdma_wait(void)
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
static inline int scratch_transfer(unsigned offset, uint32_t *buffer,
                                   unsigned bytes, int to_gpu)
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

#endif
