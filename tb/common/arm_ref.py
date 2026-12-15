"""Golden reference: run ONE ARM (A32) instruction on unicorn (QEMU's ARM model).

Usage:
    ref = ArmRef()
    regs_after, nzcv_after = ref.run(insn_word, [r0, r1, r2, r3], nzcv)

nzcv is a 4-bit int: bit3 = N, bit2 = Z, bit1 = C, bit0 = V (same order as the RTL).
"""
from unicorn import Uc, UcError, UC_ARCH_ARM, UC_MODE_ARM
from unicorn import arm_const as A

_REGS = [A.UC_ARM_REG_R0, A.UC_ARM_REG_R1, A.UC_ARM_REG_R2, A.UC_ARM_REG_R3,
         A.UC_ARM_REG_R4, A.UC_ARM_REG_R5, A.UC_ARM_REG_R6, A.UC_ARM_REG_R7]


class ArmRef:
    BASE = 0x10000  # where the single instruction is placed

    def __init__(self):
        self.uc = Uc(UC_ARCH_ARM, UC_MODE_ARM)
        # Same core as the ZC702's host CPU. Must be set before memory is mapped.
        self.uc.ctl_set_cpu_model(A.UC_CPU_ARM_CORTEX_A9)
        self.uc.mem_map(self.BASE, 0x1000)

    def run(self, insn, regs, nzcv):
        uc = self.uc
        uc.mem_write(self.BASE, (insn & 0xFFFFFFFF).to_bytes(4, "little"))
        # Same address gets a new instruction every call: drop QEMU's cached translation.
        uc.ctl_remove_cache(self.BASE, self.BASE + 4)
        for r, v in zip(_REGS, regs):
            uc.reg_write(r, v & 0xFFFFFFFF)
        cpsr = uc.reg_read(A.UC_ARM_REG_CPSR)
        uc.reg_write(A.UC_ARM_REG_CPSR, (cpsr & 0x0FFFFFFF) | ((nzcv & 0xF) << 28))
        try:
            uc.emu_start(self.BASE, self.BASE + 4)
        except UcError as e:
            raise RuntimeError(f"unicorn rejected instruction {insn:#010x}: {e}") from e
        out = [uc.reg_read(r) for r in _REGS[:len(regs)]]
        return out, uc.reg_read(A.UC_ARM_REG_CPSR) >> 28


if __name__ == "__main__":
    # Self-check against values worked out by hand.
    ref = ArmRef()
    # adds r0, r1, r2 : 0xFFFFFFFF + 1 = 0, Z=1 C=1
    regs, f = ref.run(0xE0910002, [0, 0xFFFFFFFF, 1, 0], 0)
    assert regs[0] == 0 and f == 0b0110, (hex(regs[0]), bin(f))
    # cmp r1, r2 : 0x80000000 - 1 -> C=1 V=1
    regs, f = ref.run(0xE1510002, [0, 0x80000000, 1, 0], 0)
    assert f == 0b0011, bin(f)
    # moveq r0, #1 with Z=0 : not executed
    regs, f = ref.run(0x03A00001, [7, 0, 0, 0], 0)
    assert regs[0] == 7
    print("arm_ref self-check OK")
