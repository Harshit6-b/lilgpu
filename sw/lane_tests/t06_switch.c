__attribute__((noinline)) static unsigned choose(unsigned n) {
    switch (n) {
        case 1: return 11;
        case 2: return 22;
        case 3: return 33;
        default: return 44;
    }
}
int main(void) {
    volatile unsigned *out = (volatile unsigned *)0x3000;
    volatile unsigned n = 3;
    out[0] = choose(n);
    return 0;
}
