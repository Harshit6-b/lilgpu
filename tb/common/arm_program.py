"""Run a small flat A32 image in Unicorn until the startup UDF instruction."""
from pathlib import Path
from unicorn import Uc, UcError, UC_ARCH_ARM, UC_MODE_ARM
from unicorn import arm_const as arm

MEM_SIZE = 0x4000
REGS = [getattr(arm, f"UC_ARM_REG_R{i}") for i in range(13)] + [
    arm.UC_ARM_REG_SP, arm.UC_ARM_REG_LR
]


def run_program(image, limit=10000, enable_vfp=False):
    code = Path(image).read_bytes()
    if len(code) > MEM_SIZE:
        raise ValueError("program exceeds lane memory")
    uc = Uc(UC_ARCH_ARM, UC_MODE_ARM)
    uc.mem_map(0, MEM_SIZE)
    uc.mem_write(0, code)
    uc.reg_write(arm.UC_ARM_REG_CPSR, 0x13)  # ARM state, supervisor, NZCV=0
    if enable_vfp:
        uc.reg_write(arm.UC_ARM_REG_FPEXC, 0x40000000)
    uc.reg_write(arm.UC_ARM_REG_PC, 0)
    for count in range(limit):
        pc = uc.reg_read(arm.UC_ARM_REG_PC)
        word = int.from_bytes(uc.mem_read(pc, 4), "little")
        if (word & 0xfff000f0) == 0xe7f000f0:
            result = {
                "instructions": count,
                "pc": pc,
                "registers": [uc.reg_read(reg) for reg in REGS],
                "nzcv": (uc.reg_read(arm.UC_ARM_REG_CPSR) >> 28) & 15,
                "result": int.from_bytes(uc.mem_read(0x3000, 4), "little"),
                "memory": bytes(uc.mem_read(0, MEM_SIZE)),
            }
            if enable_vfp:
                result["fp_registers"] = [
                    uc.reg_read(getattr(arm, f"UC_ARM_REG_S{i}")) for i in range(32)
                ]
            return result
        try:
            uc.emu_start(pc, MEM_SIZE, count=1)
        except UcError as exc:
            raise RuntimeError(f"Unicorn failed at PC 0x{pc:08x}: {exc}") from exc
    raise TimeoutError(f"program did not halt within {limit} instructions")
