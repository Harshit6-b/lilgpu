# regfile

128 32-bit words indexed by `{warp, register}`, three combinational read ports, one clocked write port, and eight four-bit NZCV sets. Register 15 is handled by `pc_mux` and `pc_table`; the array has no reset. `ram_style="distributed"` requests LUTRAM in Vivado.

Verification: random values at all 120 ordinary register locations across all eight warps, then random simultaneous reads from the three ports. Synthesis must show LUT as Memory, with no BRAM used for this file.
