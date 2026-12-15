# load_align

Choose a byte or halfword from the 32-bit synchronous memory read using the low address bits, then sign extend only for signed load types. Word loads pass the full word. `tb/mem` checks random byte, halfword and word cases against a little-endian bytearray.
