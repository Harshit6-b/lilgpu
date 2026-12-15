# lane_defs

Shared localparams for execution type, writeback kind, decoder class, ARM opcode, shift, memory size and multiply operation. Include inside each module that uses the names, after its port list. Keep values stable across decoder, execute, multiplier and writeback. Verified by elaborating all RTL together with Verilator.
