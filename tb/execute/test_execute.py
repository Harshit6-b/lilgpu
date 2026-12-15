"""Step 1 tests: lane_execute vs a real ARM (unicorn, Cortex-A9 model).

Each vector = one Instr (encode.py) + r0..r3 + NZCV.
  * unicorn runs the encoded instruction -> expected r0 and NZCV after it
  * the RTL gets the same fields on its ports -> its result is turned into
    "r0 and NZCV after" (written only when out_write_rd / out_write_flags)
Both must match exactly.

Tests (run one with: make <name>):
  cond     all 15 conditions x all 16 NZCV values             (240)
  shifter  every operand-2 control combination x 8 rm values  (~27k)
  alu      16 opcodes x corner values x C x S                 (~2k)
  extras   MOVW, MOVT, CLZ, UBFX incl. every UBFX lsb/width   (~1.7k)
  random   N fully random instructions (default 100000)

Environment: SEED=<int> repeats a run, N=<int> sets the random count.
"""
import logging
import os
import random
from collections import deque

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge

from arm_ref import ArmRef
from encode import (Instr, encode, text, is_compare, ror32,
                    KIND_DP, KIND_MOVW, KIND_MOVT, KIND_CLZ, KIND_UBFX,
                    OP_MOV)

CORNERS = [0x00000000, 0x00000001, 0x7FFFFFFF, 0x80000000, 0xFFFFFFFF,
           0x12345678, 0x0000_00F0, 0xF0F0_000F]
MAX_REPORTS = 10
LATENCY = 4          # lane_execute: X0 -> X1 -> X2 -> X3 -> out_* register

log = logging.getLogger("test")
log.setLevel(logging.INFO)

_ref = None


def ref():
    global _ref
    if _ref is None:
        _ref = ArmRef()
    return _ref


def get_seed():
    s = os.environ.get("SEED")
    return int(s) if s else random.SystemRandom().randrange(1 << 31)


def u(sig):
    return int(sig.value)


def nzcv_str(f):
    return "".join(ch if (f >> b) & 1 else "-" for ch, b in zip("NZCV", (3, 2, 1, 0)))


# ---------------------------------------------------------------- DUT driving
def drive(dut, ins, regs, nzcv, rng):
    """Put one instruction's decoded fields on the ports.
    Ports the instruction doesn't use get random junk: if the RTL leaks one
    of them into the answer, the test catches it."""
    j = rng.getrandbits
    dp = ins.kind == KIND_DP
    dut.cond.value = ins.cond
    dut.set_flags.value = ins.s if dp else j(1)
    dut.nzcv_in.value = nzcv
    dut.op_type.value = ins.kind
    dut.is_imm12.value = 0
    dut.imm12.value = 0
    dut.opcode.value = ins.opcode if dp else j(4)
    dut.rd_old.value = regs[0]
    dut.rn.value = regs[1]
    dut.rm.value = regs[2]
    dut.rs.value = regs[3] & 0xFF          # the lane only wires Rs[7:0]

    if dp:
        dut.is_imm.value = ins.is_imm
        dut.imm8.value = ins.imm8 if ins.is_imm else j(8)
        dut.rot4.value = ins.rot4 if ins.is_imm else j(4)
        dut.by_reg.value = ins.by_reg if not ins.is_imm else j(1)
        dut.shift_type.value = ins.shift_type if not ins.is_imm else j(2)
        dut.imm5.value = ins.imm5 if not (ins.is_imm or ins.by_reg) else j(5)
    elif ins.kind == KIND_CLZ:
        # decoder sends Rm through the shifter as "LSL #0"
        dut.is_imm.value, dut.by_reg.value = 0, 0
        dut.shift_type.value, dut.imm5.value = 0, 0
        dut.imm8.value, dut.rot4.value = j(8), j(4)
    else:
        dut.is_imm.value, dut.by_reg.value = j(1), j(1)
        dut.shift_type.value, dut.imm5.value = j(2), j(5)
        dut.imm8.value, dut.rot4.value = j(8), j(4)

    mw = ins.kind in (KIND_MOVW, KIND_MOVT)
    dut.imm16.value = ins.imm16 if mw else j(16)
    dut.lsb.value = ins.lsb if ins.kind == KIND_UBFX else j(5)
    dut.widthm1.value = ins.widthm1 if ins.kind == KIND_UBFX else j(5)


async def setup(dut):
    cocotb.start_soon(Clock(dut.clk, 4, unit="ns").start())   # 250 MHz
    dut.rst.value = 1
    drive(dut, Instr(), [0, 0, 0, 0], 0, random.Random(0))
    for _ in range(2):
        await RisingEdge(dut.clk)
    await FallingEdge(dut.clk)
    assert u(dut.out_write_rd) == 0 and u(dut.out_write_flags) == 0, \
        "after reset out_write_rd / out_write_flags must be 0"
    dut.rst.value = 0


async def run_vectors(dut, name, vectors, seed):
    """vectors: iterable of (Instr, [r0,r1,r2,r3], nzcv).
    Pipelined: one new instruction is driven at every falling edge. lane_execute
    takes LATENCY cycles (X0, X1, X2, X3), so the outputs seen at a falling edge
    belong to the instruction driven LATENCY falling edges earlier."""
    rng = random.Random(seed ^ 0x5EED)
    await setup(dut)
    count, bad = 0, 0
    in_flight = deque()

    def check(p):
        nonlocal bad
        ins, regs, nzcv, exp_r0, exp_f = p
        wr, wf = u(dut.out_write_rd), u(dut.out_write_flags)
        res, fl = u(dut.out_result), u(dut.out_nzcv)
        got_r0 = res if wr else regs[0]
        got_f = fl if wf else nzcv
        if got_r0 == exp_r0 and got_f == exp_f:
            return
        bad += 1
        if bad <= MAX_REPORTS:
            lines = [
                f"MISMATCH #{bad}  {text(ins)}   (word {encode(ins):#010x})",
                f"  in : r0(old Rd)={regs[0]:#010x} r1(Rn)={regs[1]:#010x} "
                f"r2(Rm)={regs[2]:#010x} r3(Rs)={regs[3]:#010x}  NZCV={nzcv_str(nzcv)}",
                f"  ARM: r0={exp_r0:#010x}  NZCV={nzcv_str(exp_f)}",
                f"  RTL: r0={got_r0:#010x}  NZCV={nzcv_str(got_f)}   "
                f"(out_result={res:#010x} out_nzcv={nzcv_str(fl)} write_rd={wr} write_flags={wf})",
            ]
            if got_r0 != exp_r0:
                lines.append(f"  r0 differs in bits {got_r0 ^ exp_r0:#010x}")
            if got_f != exp_f:
                lines.append(f"  flags differ: {nzcv_str(got_f ^ exp_f).replace('-', '.')}")
            log.error("\n".join(lines))

    edge = 0                              # falling edges since the first vector

    async def next_edge():
        """Advance one cycle, then check every instruction now LATENCY edges old."""
        nonlocal edge
        await FallingEdge(dut.clk)
        edge += 1
        while in_flight and edge - in_flight[0][0] == LATENCY:
            check(in_flight.popleft()[1:])

    for ins, regs, nzcv in vectors:
        exp_regs, exp_f = ref().run(encode(ins), regs, nzcv)
        if exp_regs[1:] != regs[1:]:
            raise RuntimeError(f"encoder bug: {text(ins)} changed r1..r3 in unicorn")
        await next_edge()
        drive(dut, ins, regs, nzcv, rng)
        in_flight.append((edge, ins, regs, nzcv, exp_regs[0], exp_f))
        count += 1
    while in_flight:                      # drain the pipeline
        await next_edge()

    log.info(f"{name}: {count} instructions, {bad} mismatches, SEED={seed}")
    assert bad == 0, f"{name}: {bad} of {count} mismatched (SEED={seed}); first {MAX_REPORTS} logged above"


# ---------------------------------------------------------------- generators
def r32(rng):
    """Random 32-bit value, 1 in 4 times a corner value."""
    return rng.choice(CORNERS) if rng.random() < 0.25 else rng.getrandbits(32)


def gen_cond(rng):
    # MOV<cond> r0, #1 with r0 = 0: r0 ends as 1 only if the condition passed
    for cond in range(15):
        for nzcv in range(16):
            yield (Instr(cond=cond, opcode=OP_MOV, is_imm=1, imm8=1),
                   [0, r32(rng), r32(rng), r32(rng)], nzcv)


def gen_shifter(rng):
    # MOVS r0, <operand2>: r0 = shifter value, C = shifter carry
    def flags(c):  # random N Z V, chosen C
        return (rng.getrandbits(4) & 0b1101) | (c << 1)
    for imm8 in range(256):
        for rot4 in range(16):
            for c in (0, 1):
                yield (Instr(opcode=OP_MOV, s=1, is_imm=1, imm8=imm8, rot4=rot4),
                       [r32(rng), r32(rng), r32(rng), r32(rng)], flags(c))
    for st in range(4):
        for imm5 in range(32):
            for c in (0, 1):
                for rm in CORNERS:
                    yield (Instr(opcode=OP_MOV, s=1, shift_type=st, imm5=imm5),
                           [r32(rng), r32(rng), rm, r32(rng)], flags(c))
    for st in range(4):
        for amt in range(256):
            for c in (0, 1):
                for rm in CORNERS:
                    rs = (rng.getrandbits(24) << 8) | amt   # junk above bit 7
                    yield (Instr(opcode=OP_MOV, s=1, shift_type=st, by_reg=1),
                           [r32(rng), r32(rng), rm, rs], flags(c))


def gen_alu(rng):
    # every opcode on corner values; op2 = Rm with LSL #0 (no shift)
    for op in range(16):
        for s in ((1,) if is_compare(op) else (0, 1)):
            for a in CORNERS:
                for b in CORNERS:
                    for c in (0, 1):
                        nzcv = (rng.getrandbits(4) & 0b1101) | (c << 1)
                        yield (Instr(opcode=op, s=s), [r32(rng), a, b, r32(rng)], nzcv)


def gen_extras(rng):
    def cond():  # mostly AL, sometimes a random condition
        return 0xE if rng.random() < 0.7 else rng.randrange(15)
    for _ in range(200):
        yield (Instr(kind=KIND_MOVW, cond=cond(), imm16=rng.getrandbits(16)),
               [r32(rng), r32(rng), r32(rng), r32(rng)], rng.getrandbits(4))
        yield (Instr(kind=KIND_MOVT, cond=cond(), imm16=rng.getrandbits(16)),
               [r32(rng), r32(rng), r32(rng), r32(rng)], rng.getrandbits(4))
    clz_vals = [0] + [1 << k for k in range(32)] + \
               [(1 << k) | rng.getrandbits(k) for k in range(1, 32)] + CORNERS
    for v in clz_vals * 2:
        yield (Instr(kind=KIND_CLZ, cond=cond()),
               [r32(rng), r32(rng), v, r32(rng)], rng.getrandbits(4))
    for lsb in range(32):
        for wm1 in range(32 - lsb):
            yield (Instr(kind=KIND_UBFX, cond=cond(), lsb=lsb, widthm1=wm1),
                   [r32(rng), r32(rng), r32(rng), r32(rng)], rng.getrandbits(4))


def random_instr(rng):
    cond = rng.randrange(15)
    k = rng.random()
    if k < 0.04:
        return Instr(kind=KIND_MOVW, cond=cond, imm16=rng.getrandbits(16))
    if k < 0.08:
        return Instr(kind=KIND_MOVT, cond=cond, imm16=rng.getrandbits(16))
    if k < 0.12:
        return Instr(kind=KIND_CLZ, cond=cond)
    if k < 0.16:
        lsb = rng.randrange(32)
        return Instr(kind=KIND_UBFX, cond=cond, lsb=lsb, widthm1=rng.randrange(32 - lsb))
    op = rng.randrange(16)
    s = 1 if is_compare(op) else rng.getrandbits(1)
    form = rng.randrange(3)
    if form == 0:
        return Instr(cond=cond, opcode=op, s=s, is_imm=1,
                     imm8=rng.getrandbits(8), rot4=rng.getrandbits(4))
    if form == 1:
        return Instr(cond=cond, opcode=op, s=s,
                     shift_type=rng.getrandbits(2), imm5=rng.getrandbits(5))
    return Instr(cond=cond, opcode=op, s=s, by_reg=1, shift_type=rng.getrandbits(2))


def gen_random(rng, n):
    for _ in range(n):
        ins = random_instr(rng)
        # Rs: half the time a small shift (0..40) so 0/32/>32 come up often
        amt = rng.randrange(41) if rng.random() < 0.5 else rng.getrandbits(8)
        rs = (rng.getrandbits(24) << 8) | amt
        yield ins, [r32(rng), r32(rng), r32(rng), rs], rng.getrandbits(4)


# ---------------------------------------------------------------- tests
@cocotb.test()
async def test_cond(dut):
    seed = get_seed()
    await run_vectors(dut, "cond", gen_cond(random.Random(seed)), seed)


@cocotb.test()
async def test_shifter(dut):
    seed = get_seed()
    await run_vectors(dut, "shifter", gen_shifter(random.Random(seed)), seed)


@cocotb.test()
async def test_alu(dut):
    seed = get_seed()
    await run_vectors(dut, "alu", gen_alu(random.Random(seed)), seed)


@cocotb.test()
async def test_extras(dut):
    seed = get_seed()
    await run_vectors(dut, "extras", gen_extras(random.Random(seed)), seed)


@cocotb.test()
async def test_random(dut):
    seed = get_seed()
    n = int(os.environ.get("N") or "100000")
    await run_vectors(dut, "random", gen_random(random.Random(seed), n), seed)


@cocotb.test()
async def test_imm12(dut):
    """Plain 12-bit load/store offsets reuse the execute-stage ADD/SUB path."""
    await setup(dut)
    rng = random.Random(1200)
    for opcode in (2, 4):  # SUB, ADD
        for base in (0, 1, 0x12345000, 0xffffffff):
            for offset in (0, 1, 2047, 4095):
                await FallingEdge(dut.clk)
                drive(dut, Instr(cond=14, opcode=opcode, s=0),
                      [0, base, 0xdeadbeef, 0], 0, rng)
                dut.is_imm12.value = 1
                dut.imm12.value = offset
                for _ in range(4):
                    await RisingEdge(dut.clk)
                await FallingEdge(dut.clk)
                expected = (base + offset if opcode == 4 else base - offset) & 0xffffffff
                assert u(dut.out_result) == expected
                assert u(dut.out_write_rd) == 1
                assert u(dut.out_write_flags) == 0
