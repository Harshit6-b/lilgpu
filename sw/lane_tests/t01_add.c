int main(void) {
    volatile unsigned *out = (volatile unsigned *)0x3000;
    out[0] = 17u + 25u;
    return 0;
}
