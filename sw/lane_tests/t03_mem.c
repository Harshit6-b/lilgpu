int main(void) {
    volatile unsigned char *p = (volatile unsigned char *)0x3100;
    volatile unsigned *out = (volatile unsigned *)0x3000;
    p[0] = 0x81;
    p[1] = 0x45;
    out[0] = (unsigned)p[0] + ((unsigned)p[1] << 8);
    return 0;
}
