# lane_mem and load_align

One 16 KB dual-port memory holds code, data and literal pools. Port A fetches one word per edge. Port B reads a word and writes selected byte lanes. Addresses are byte addresses; memory indexing drops bits 1:0. `load_align` selects a byte, halfword or word and optionally sign extends it.

Verification: 500 random aligned byte, halfword and word transfers against a Python bytearray in `tb/mem`. Vivado must infer four RAMB36 for the memory.
