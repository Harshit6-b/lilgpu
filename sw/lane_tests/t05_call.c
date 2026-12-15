__attribute__((noinline)) static unsigned twice(unsigned n) { return n * 2u; }
int main(void) {
    volatile unsigned *out = (volatile unsigned *)0x3000;
    volatile unsigned n = 23;
    out[0] = twice(n) + 1u;
    return 0;
}
