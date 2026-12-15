// Check single-register VLDMIA/VSTMIA and their integer base writeback.
int main(void) {
    volatile unsigned *src = (volatile unsigned *)0x2ff0;
    volatile unsigned *dst = (volatile unsigned *)0x3000;
    src[0] = 0x3fc00000;  // FP32 1.5
    __asm__ volatile (
        "vldmia %0!, {s14}\n"
        "vstmia %1!, {s14}\n"
        : "+r"(src), "+r"(dst) : : "memory"
    );
    dst[0] = (unsigned)src;
    dst[1] = (unsigned)dst;
    return 0;
}
