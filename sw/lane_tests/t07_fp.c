// First native FP32 whole-program check: 1.5 * 2.0 + 0.25 = 3.25.
// Keep this instruction stream small while the VFP subset is being integrated.
int main(void) {
    volatile unsigned *result = (volatile unsigned *)0x3000;
    __asm__ volatile (
        "vldr s1, 1f\n"
        "vldr s2, 2f\n"
        "vldr s3, 3f\n"
        "vfma.f32 s1, s2, s3\n"
        "vstr s1, [%0]\n"
        "b 4f\n"
        ".align 2\n"
        "1: .word 0x3e800000\n"
        "2: .word 0x3fc00000\n"
        "3: .word 0x40000000\n"
        "4:\n"
        : : "r"(result) : "memory"
    );
    return 0;
}
