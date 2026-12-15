"""Independent A32 instruction-family classifier used by decoder checks.

This deliberately checks the instruction shape only. The directed table in
tb/decoder/test_decoder.py is the oracle for per-uop output fields.
"""


def classify(word: int) -> str:
    b = lambda hi, lo: (word >> lo) & ((1 << (hi - lo + 1)) - 1)
    if b(31, 28) == 15:
        return "UNDEF"
    if b(27, 24) == 0 and b(7, 4) == 9:
        return "MUL"
    if b(27, 20) == 0x14 and b(7, 7) and not b(4, 4):
        return "SMLALXY"
    if b(27, 25) == 0 and b(7, 7) and b(4, 4) and b(6, 5):
        return "XLS"
    if b(27, 4) == 0x12FFF1:
        return "BX"
    if b(27, 16) == 0x16F and b(11, 4) == 0xF1:
        return "CLZ"
    if b(27, 20) == 0x30:
        return "MOVW"
    if b(27, 20) == 0x34:
        return "MOVT"
    if b(27, 26) == 0:
        misc = (b(24, 23) == 2 and not b(20, 20)) or (
            not b(25, 25) and b(7, 7) and b(4, 4)
        )
        return "UNDEF" if misc else "DP"
    if b(27, 21) == 0b0111111 and b(6, 4) == 0b101:
        return "UBFX"
    if b(27, 25) == 0b011 and b(4, 4):
        return "UNDEF"
    if b(27, 26) == 1:
        return "LS"
    if b(27, 25) == 0b100:
        return "LDM"
    if b(27, 25) == 0b101:
        return "B"
    return "UNDEF"
