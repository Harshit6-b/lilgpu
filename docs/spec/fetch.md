# warp_sched and pc_table

`warp_sched` issues 0 through 7 cyclically, even if a warp is idle. `pc_table` stores eight PCs. D writes PC+4 after the last uop, X3 overrides it with a taken branch target, and W has highest priority for a write to r15. A hold suppresses fetching until W releases it, including when the condition fails.

Verification: order, PC update priority and hold/release are checked in `tb/fetch`. The fixed spacing is part of the register dependency contract.
