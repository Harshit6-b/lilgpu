# writeback

Selects ALU, loaded, multiply or branch-link result. Register writes, flag writes and PC writes are gated by valid and condition pass. A write to r15 goes to `pc_table`, never `regfile`. A slot marked `writes_pc` releases its hold at W even when its condition fails.

Verification: integrated C programs and a direct conditional PC-write test pass. The direct test checks that a failed conditional load into r15 releases the hold without changing the PC.
