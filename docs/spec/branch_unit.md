# branch_unit

Four-cycle X path for B, BL and BX. The branch condition is checked against NZCV. B/BL target is `pc + 8 + sign_extend(imm24 << 2)`; BL link is `pc + 4`. BX uses the register value with bit 0 cleared and reports unsupported Thumb targets.

Verification: forward and backward offsets, conditional failure, BL link and BX target in `tb/units` and compiled branch/call programs in `tb/lane`.
