# warp_sched

At each edge, advance the three-bit warp index modulo eight. `valid` is `active[warp] & pc_ready[warp]`. Idle or held warps still consume their turn so the eight-cycle dependency spacing remains fixed. Tested with `tb/fetch`.
