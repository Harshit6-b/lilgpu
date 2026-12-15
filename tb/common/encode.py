"""Fields -> 32-bit A32 instruction word, and a readable text form.

The SAME Instr object drives the RTL ports (decoded fields) and, through
encode(), unicorn (a real instruction). So the decoder isn't needed yet.

Fixed register use:  Rd = r0, Rn = r1, Rm = r2, Rs = r3.
"""
from dataclasses import dataclass

KIND_DP, KIND_MOVW, KIND_MOVT, KIND_CLZ, KIND_UBFX = range(5)
RD, RN, RM, RS = 0, 1, 2, 3

OP_NAMES = ["and", "eor", "sub", "rsb", "add", "adc", "sbc", "rsc",
            "tst", "teq", "cmp", "cmn", "orr", "mov", "bic", "mvn"]
COND_NAMES = ["eq", "ne", "cs", "cc", "mi", "pl", "vs", "vc",
              "hi", "ls", "ge", "lt", "gt", "le", "", "nv"]
SHIFT_NAMES = ["lsl", "lsr", "asr", "ror"]

OP_MOV, OP_MVN = 0xD, 0xF


def is_compare(opcode):
    """TST/TEQ/CMP/CMN: no Rd, S must be 1."""
    return (opcode >> 2) == 0b10


def ror32(x, n):
    n &= 31
    return ((x >> n) | (x << (32 - n))) & 0xFFFFFFFF if n else x


@dataclass
class Instr:
    kind: int = KIND_DP
    cond: int = 0xE
    # data processing
    opcode: int = OP_MOV
    s: int = 0
    is_imm: int = 0
    imm8: int = 0
    rot4: int = 0
    by_reg: int = 0
    imm5: int = 0
    shift_type: int = 0
    # extras
    imm16: int = 0
    lsb: int = 0
    widthm1: int = 0


def encode(i: Instr) -> int:
    c = (i.cond & 0xF) << 28
    if i.kind == KIND_DP:
        assert not (is_compare(i.opcode) and i.s == 0), "TST/TEQ/CMP/CMN need S=1"
        rn = 0 if i.opcode in (OP_MOV, OP_MVN) else RN     # Rn field is (0) for MOV/MVN
        rd = 0 if is_compare(i.opcode) else RD             # Rd field is (0) for compares
        w = c | (i.opcode << 21) | (i.s << 20) | (rn << 16) | (rd << 12)
        if i.is_imm:
            return w | (1 << 25) | (i.rot4 << 8) | i.imm8
        if i.by_reg:
            return w | (RS << 8) | (i.shift_type << 5) | (1 << 4) | RM
        return w | (i.imm5 << 7) | (i.shift_type << 5) | RM
    if i.kind == KIND_MOVW:
        return c | 0x03000000 | ((i.imm16 >> 12) << 16) | (RD << 12) | (i.imm16 & 0xFFF)
    if i.kind == KIND_MOVT:
        return c | 0x03400000 | ((i.imm16 >> 12) << 16) | (RD << 12) | (i.imm16 & 0xFFF)
    if i.kind == KIND_CLZ:
        return c | 0x016F0F10 | (RD << 12) | RM
    if i.kind == KIND_UBFX:
        assert i.lsb + i.widthm1 <= 31, "UBFX lsb+width > 32 is UNPREDICTABLE"
        return c | 0x07E00050 | (i.widthm1 << 16) | (RD << 12) | (i.lsb << 7) | RN
    raise ValueError(f"bad kind {i.kind}")


def _op2_text(i: Instr) -> str:
    if i.is_imm:
        return f"#{ror32(i.imm8, 2 * i.rot4):#x}  (imm8={i.imm8:#x} rot4={i.rot4})"
    sh = SHIFT_NAMES[i.shift_type]
    if i.by_reg:
        return f"r{RM}, {sh} r{RS}"
    if i.imm5 == 0:
        return [f"r{RM}", f"r{RM}, lsr #32", f"r{RM}, asr #32", f"r{RM}, rrx"][i.shift_type]
    return f"r{RM}, {sh} #{i.imm5}"


def text(i: Instr) -> str:
    cn = COND_NAMES[i.cond]
    if i.kind == KIND_DP:
        name = OP_NAMES[i.opcode]
        if is_compare(i.opcode):
            return f"{name}{cn} r{RN}, {_op2_text(i)}"
        s = "s" if i.s else ""
        if i.opcode in (OP_MOV, OP_MVN):
            return f"{name}{s}{cn} r{RD}, {_op2_text(i)}"
        return f"{name}{s}{cn} r{RD}, r{RN}, {_op2_text(i)}"
    if i.kind == KIND_MOVW:
        return f"movw{cn} r{RD}, #{i.imm16:#x}"
    if i.kind == KIND_MOVT:
        return f"movt{cn} r{RD}, #{i.imm16:#x}"
    if i.kind == KIND_CLZ:
        return f"clz{cn} r{RD}, r{RM}"
    return f"ubfx{cn} r{RD}, r{RN}, #{i.lsb}, #{i.widthm1 + 1}"
