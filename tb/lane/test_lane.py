"""Whole-lane smoke test against Unicorn on a compiled C program."""
import os
from pathlib import Path
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer
from arm_program import run_program


@cocotb.test()
async def compiled_program(dut):
    name = os.environ.get("PROGRAM", "t01_add")
    reference = run_program(
        Path(__file__).parents[2] / "sw/lane_tests" / f"{name}.bin",
        enable_vfp=name.startswith(("t07_fp", "t08_fp", "t09_fp")),
    )
    dut.rst.value = 1
    dut.active.value = 1
    dut.host_mem_en.value = 0
    dut.host_mem_we.value = 0
    dut.host_mem_addr.value = 0
    dut.host_mem_wdata.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    for _ in range(3):
        await RisingEdge(dut.clk)
    dut.rst.value = 0
    retired = []
    for cycle in range(3000):
        await RisingEdge(dut.clk)
        await Timer(1, unit="ns")
        if int(dut.retire_valid.value):
            retired.append(int(dut.retire_pc.value))
        if int(dut.halted.value) & 1:
            for _ in range(12):
                await RisingEdge(dut.clk)
            break
    else:
        raise AssertionError("lane did not halt in 3000 cycles")
    assert int(dut.trap.value) == 0, f"lane trapped at 0x{int(dut.trap_pc.value):08x}"
    got = int(dut.u_mem.mem[0x3000 // 4].value)
    assert got == reference["result"], (
        f"{name}: result {got:#x}, Unicorn {reference['result']:#x}; "
        f"retired PCs: {retired[-20:]}"
    )
    assert retired, "no instruction retired"
    for addr in range(0, 0x4000, 4):
        expected = int.from_bytes(reference["memory"][addr:addr + 4], "little")
        actual = int(dut.u_mem.mem[addr // 4].value)
        assert actual == expected, f"{name}: memory[{addr:#x}]={actual:#x}, Unicorn={expected:#x}"
    for index, expected in enumerate(reference["registers"]):
        actual = int(dut.u_regs.mem[index].value)
        assert actual == expected, f"{name}: r{index}={actual:#x}, Unicorn={expected:#x}"
    assert int(dut.u_regs.flags[0].value) == reference["nzcv"]
    assert int(dut.u_pcs.pcs[0].value) == reference["pc"]
    if name.startswith(("t07_fp", "t08_fp", "t09_fp")):
        regs = {"t07_fp": (1, 2, 3), "t08_fp_mem": (14,), "t09_fp_c": (0, 2, 4)}[name]
        for index in regs:
            actual = int(dut.u_fp_regs.mem[index].value)
            expected = reference["fp_registers"][index]
            assert actual == expected, f"s{index}={actual:#x}, Unicorn={expected:#x}"


@cocotb.test()
async def host_loads_program_memory(dut):
    """The stopped lane lends fetch port A to a runtime program loader."""
    dut.rst.value = 1
    dut.active.value = 0
    dut.host_mem_en.value = 1
    dut.host_mem_we.value = 1
    dut.host_mem_addr.value = 0x100
    dut.host_mem_wdata.value = 0xE3A0002A  # mov r0, #42
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    dut.host_mem_we.value = 0
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    assert int(dut.host_mem_rdata.value) == 0xE3A0002A
    assert int(dut.u_mem.mem[0x100 // 4].value) == 0xE3A0002A
