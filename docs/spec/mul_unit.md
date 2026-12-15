# mul_unit

Four-cycle functional multiplier for MUL, MLA, unsigned/signed long multiply and SMLALBB. The two long multiply uops write low then high halves. The high product is held per warp so writing the low destination cannot change the second uop's product. Low-half accumulation carries into high-half accumulation.

Verification: 100 seeded random cases in `tb/units`, plus the compiled multiply program. The shared product now synthesizes to **four DSP48E1 per lane**. That still exceeds the planned 16-lane DSP budget; the one-DSP busy/replay design remains an architecture task.
