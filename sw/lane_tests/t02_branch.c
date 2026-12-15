int main(void) {
    volatile unsigned *out = (volatile unsigned *)0x3000;
    volatile unsigned limit = 9;
    unsigned a = 0;
    for (unsigned i = 0; i < limit; ++i) a += i;
    out[0] = a;
    return 0;
}
