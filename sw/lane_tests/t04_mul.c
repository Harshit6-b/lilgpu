int main(void) {
    volatile unsigned *out = (volatile unsigned *)0x3000;
    volatile unsigned a = 12345, b = 6789;
    out[0] = a * b;
    return 0;
}
