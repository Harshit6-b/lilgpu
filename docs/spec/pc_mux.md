# pc_mux

For each register read, return `pc + 8` when the selected register number is 15; otherwise return the register-file value. The PC comes from the current instruction slot, not the warp's next PC. `tb/regfile` checks r15 on all three read ports and ordinary register values; compiled call/return programs exercise the integrated path.
