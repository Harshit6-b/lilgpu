// A native FP32 computation written in C; no explicit VFP assembly.
int main(void) {
    volatile unsigned *input_bits = (volatile unsigned *)0x2ff0;
    input_bits[0] = 0x3fc00000; // 1.5f
    input_bits[1] = 0x40000000; // 2.0f
    input_bits[2] = 0x3e800000; // 0.25f
    volatile float *input = (volatile float *)0x2ff0;
    float acc = input[2];
    acc += input[0] * input[1];
    *(volatile float *)0x3000 = acc;
    return 0;
}
