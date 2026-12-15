# shift_prep imm12 extension

`is_imm12` selects a plain zero-extended 12-bit offset for load/store addresses. It sets rotate amount zero, keep mask all ones, fill zero and shifter carry to the incoming C flag. Existing rotated-immediate and shifted-register forms retain their Step 1 behavior. `tb/execute` passes the original tests and a direct imm12 test at offsets 0, 1, 2047 and 4095 for ADD and SUB.
