import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge, Timer
from decode_ref import classify

CLASS_ID = dict(UNDEF=0, DP=1, MOVW=2, MOVT=3, CLZ=4, UBFX=5,
                BX=6, B=7, MUL=8, SMLALXY=9, LS=10, XLS=11, LDM=12)

ALU, MUL, LD, ST, BR = 0, 1, 2, 3, 4
SUB, ADD, CMP, MOV = 0b0010, 0b0100, 0b1010, 0b1101
BYTE, HALF, WORD = 0, 1, 2

# (word, warp, [expected outputs per uop]); only the listed outputs are checked
CASES = [
 (0xe0910182, 0, [dict(kind=ALU, ra_a=1, ra_b=2, wa=0, we=1, set_flags=1, opcode=ADD, is_imm=0, by_reg=0, imm5=3, shift_type=0, last_uop=1)]),
 (0xe35100ff, 0, [dict(we=0, set_flags=1, opcode=CMP, is_imm=1, imm8=255, rot4=0, ra_a=1)]),
 (0xe30a3bcd, 0, [dict(op_type=1, imm16=0xabcd, wa=3, we=1)]),
 (0xe3413234, 0, [dict(op_type=2, imm16=0x1234, ra_c=3, wa=3, we=1)]),
 (0xe16f4f15, 0, [dict(op_type=3, ra_b=5, wa=4, we=1, is_imm=0, by_reg=0, imm5=0, shift_type=0)]),
 (0xe7e70251, 0, [dict(op_type=4, ra_a=1, lsb=4, widthm1=7, wa=0, we=1)]),
 (0xeb00003e, 0, [dict(kind=BR, is_b=1, is_bl=1, wa=14, we=1, imm24=0x3e, writes_pc=0)]),
 (0xe12fff1e, 0, [dict(kind=BR, is_bx=1, ra_b=14, we=0)]),
 (0xe0203291, 0, [dict(kind=MUL, mul_op=1, ra_a=3, ra_b=1, ra_c=2, wa=0, we=1, last_uop=1)]),          # mla r0,r1,r2,r3
 (0xe0810392, 0, [dict(kind=MUL, mul_op=2, ra_b=2, ra_c=3, wa=0, mul_hi=0, last_uop=0),                # umull r0,r1,r2,r3
                  dict(kind=MUL, mul_op=2, ra_a=1, wa=1, mul_hi=1, last_uop=1)]),
 (0xe1410382, 0, [dict(mul_op=6, ra_a=0, wa=0, last_uop=0), dict(mul_op=6, ra_a=1, wa=1, mul_hi=1, last_uop=1)]),
 (0xe5b23004, 0, [dict(kind=ALU, opcode=ADD, is_imm12=1, imm12=4, ra_a=2, wa=2, we=1, last_uop=0),     # ldr r3,[r2,#4]!
                  dict(kind=LD, opcode=ADD, is_imm12=1, imm12=0, ra_a=2, wa=3, we=1, mem_size=WORD, last_uop=1)]),
 (0xe49df004, 0, [dict(kind=ALU, opcode=ADD, imm12=4, wa=13, we=1, last_uop=0, writes_pc=0, hold_set=0), # ldr pc,[sp],#4
                  dict(kind=LD, opcode=SUB, imm12=4, ra_a=13, wa=15, we=1, writes_pc=1, hold_set=1, last_uop=1)]),
 (0xe7421103, 0, [dict(kind=ST, opcode=SUB, is_imm12=0, ra_a=2, ra_b=3, imm5=2, shift_type=0, ra_c=1, we=0, mem_size=BYTE, last_uop=1)]),
 (0xe1f430f2, 0, [dict(kind=ALU, opcode=ADD, is_imm12=1, imm12=2, wa=4, last_uop=0),                    # ldrsh r3,[r4,#2]!
                  dict(kind=LD, opcode=ADD, imm12=0, wa=3, mem_size=HALF, mem_signed=1, last_uop=1)]),
 (0xe0c120d8, 0, [dict(kind=ALU, opcode=ADD, imm12=8, wa=1, last_uop=0),                                # ldrd r2,[r1],#8
                  dict(kind=LD, opcode=SUB, imm12=8, ra_c=2, wa=2, we=1, last_uop=0),
                  dict(kind=LD, opcode=SUB, imm12=4, wa=3, we=1, last_uop=1)]),
 (0xe14301f0, 0, [dict(kind=ST, opcode=SUB, imm12=16, ra_a=3, ra_c=0, we=0, last_uop=0),                # strd r0,[r3,#-16]
                  dict(kind=ST, opcode=SUB, imm12=12, ra_c=1, we=0, last_uop=1)]),
 (0xe92d4010, 0, [dict(kind=ALU, opcode=SUB, imm12=8, wa=13, we=1, last_uop=0),                         # push {r4,lr}
                  dict(kind=ST, opcode=ADD, imm12=0, ra_a=13, ra_c=4, we=0, last_uop=0),
                  dict(kind=ST, opcode=ADD, imm12=4, ra_c=14, last_uop=1)]),
 (0xe8bd8010, 0, [dict(kind=ALU, opcode=ADD, imm12=8, wa=13, last_uop=0),                               # pop {r4,pc}
                  dict(kind=LD, opcode=SUB, imm12=8, wa=4, we=1, writes_pc=0, last_uop=0),
                  dict(kind=LD, opcode=SUB, imm12=4, wa=15, writes_pc=1, hold_set=1, last_uop=1)]),
 (0xe893000a, 0, [dict(kind=LD, opcode=ADD, imm12=0, wa=1, last_uop=0, halt=0),                         # ldm r3,{r1,r3}
                  dict(kind=LD, opcode=ADD, imm12=4, wa=3, last_uop=1)]),
 (0xe7f000f0, 0, [dict(halt=1, out_valid=0, d_we=0, hold_set=0)]),                                      # udf #0
 (0xe910000e, 0, [dict(kind=LD, opcode=SUB, imm12=12, wa=1, last_uop=0),                                # ldmdb r0,{r1-r3}
                  dict(kind=LD, opcode=SUB, imm12=8, wa=2, last_uop=0),
                  dict(kind=LD, opcode=SUB, imm12=4, wa=3, last_uop=1)]),
 (0xe9b00006, 0, [dict(kind=ALU, opcode=ADD, imm12=8, wa=0, last_uop=0),                                # ldmib r0!,{r1,r2}
                  dict(kind=LD, opcode=SUB, imm12=4, wa=1, last_uop=0),
                  dict(kind=LD, opcode=ADD, imm12=0, wa=2, last_uop=1)]),
 (0xe8200006, 0, [dict(kind=ALU, opcode=SUB, imm12=8, wa=0, last_uop=0),                                # stmda r0!,{r1,r2}
                  dict(kind=ST, opcode=ADD, imm12=4, ra_c=1, last_uop=0),
                  dict(kind=ST, opcode=ADD, imm12=8, ra_c=2, last_uop=1)]),
 (0xa49df004, 0, [dict(cond=0xA, kind=ALU, imm12=4, wa=13, last_uop=0),                                 # ldrge pc,[sp],#4
                  dict(cond=0xA, kind=LD, opcode=SUB, wa=15, writes_pc=1, hold_set=1, last_uop=1)]),
 (0xe8930018, 0, [dict(halt=1, out_valid=0)]),                                                          # ldm r3,{r3,r4}
 (0xe1b0f00e, 0, [dict(kind=ALU, opcode=MOV, ra_b=14, wa=15, we=1, writes_pc=1, hold_set=1)]),          # movs pc,lr
]

def val(sig):
    return int(sig.value)

async def setup(dut):
    cocotb.start_soon(Clock(dut.clk, 4, unit="ns").start())
    dut.rst.value = 1; dut.valid.value = 0; dut.ins.value = 0; dut.pc.value = 0; dut.warp.value = 0
    await RisingEdge(dut.clk); await RisingEdge(dut.clk)
    await FallingEdge(dut.clk); dut.rst.value = 0

async def step(dut, word, warp, exp, label):
    """Drive one uop, check outputs, then let the clock edge move the uop counter."""
    await FallingEdge(dut.clk)
    dut.valid.value = 1; dut.ins.value = word; dut.warp.value = warp; dut.pc.value = 0x100
    await Timer(1, unit="ns")
    bad = [f"{k}: got {val(getattr(dut, k))} want {v}" for k, v in exp.items() if val(getattr(dut, k)) != v]
    expected_class = CLASS_ID[classify(word)]
    if val(dut.cls) != expected_class:
        bad.append(f"class: got {val(dut.cls)} want {expected_class}")
    if val(dut.d_pc4) != 0x104: bad.append("d_pc4")
    if val(dut.halt) == 0 and val(dut.d_we) != val(dut.last_uop): bad.append("d_we != last_uop")
    return [f"{label}: " + b for b in bad]

@cocotb.test()
async def test_directed(dut):
    await setup(dut)
    errors, n = [], 0
    for word, warp, uops in CASES:
        for u, exp in enumerate(uops):
            errors += await step(dut, word, warp, exp, f"{word:08x} uop{u}")
            n += 1
    for e in errors: dut._log.error(e)
    dut._log.warning(f"directed: {n} uops checked, {len(errors)} wrong")
    assert not errors

@cocotb.test()
async def test_two_warps(dut):
    """umull on warp 0 and push on warp 1 take turns; each warp keeps its own uop counter.
    A bubble (valid=0) in between must not move any counter."""
    await setup(dut)
    seq = [
        (0xe0810392, 0, dict(wa=0, mul_hi=0, last_uop=0)),   # warp 0 umull uop0
        (0xe92d4010, 1, dict(kind=ALU, wa=13, last_uop=0)),  # warp 1 push  uop0
        None,                                                # bubble
        (0xe0810392, 0, dict(wa=1, mul_hi=1, last_uop=1)),   # warp 0 umull uop1
        (0xe92d4010, 1, dict(kind=ST, ra_c=4, last_uop=0)),  # warp 1 push  uop1
        (0xe0910182, 0, dict(kind=ALU, wa=0, last_uop=1)),   # warp 0 next instruction: counter back at 0
        (0xe92d4010, 1, dict(kind=ST, ra_c=14, last_uop=1)), # warp 1 push  uop2
    ]
    errors = []
    for i, s in enumerate(seq):
        if s is None:
            await FallingEdge(dut.clk); dut.valid.value = 0; continue
        errors += await step(dut, *s, f"step{i}")
    for e in errors: dut._log.error(e)
    dut._log.warning(f"two warps: {len(errors)} wrong")
    assert not errors
