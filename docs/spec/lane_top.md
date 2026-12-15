# lane_top

Step 2 integration of one A32 integer lane with eight fixed warp turns. F, D, R, X0–X3, M and W are connected by valid and metadata registers. `active[7:0]` enables warps; `halted`, `trap` and retire ports expose progress. `program.hex` initializes 16 KB of shared code and data memory in simulation.

Every memory, register, flag and PC write must be gated by a valid slot and its condition. The same warp returns to F only after eight cycles; PC writes in W hold it until the next turn. Verification: `cd tb/lane && make all_programs`; compare all 16 KB, r0–r14, NZCV and PC with Unicorn. Routed timing and resource use are separate acceptance gates.
