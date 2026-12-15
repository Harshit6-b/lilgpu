import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer


@cocotb.test()
async def branch_targets_and_conditions(dut):
    dut.rst.value = 1
    dut.valid.value = 0
    dut.is_b.value = dut.is_bl.value = dut.is_bx.value = 0
    dut.cond.value = 14
    dut.nzcv.value = 0
    dut.pc.value = dut.imm24.value = dut.rm.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    dut.rst.value = 0
    cases = [
        (1, 0, 0, 14, 0x100, 2, 0, 1, 0x110, 0),
        (1, 1, 0, 14, 0x200, 0xfffffe, 0, 1, 0x200, 0x204),
        (1, 1, 0, 0, 0x300, 0, 0, 0, 0, 0),
        (0, 0, 1, 14, 0x400, 0, 0x1234, 1, 0x1234, 0),
    ]
    for is_b, is_bl, is_bx, cond, pc, imm, rm, taken, target, link in cases:
        dut.valid.value = 1
        dut.is_b.value, dut.is_bl.value, dut.is_bx.value = is_b, is_bl, is_bx
        dut.cond.value, dut.pc.value, dut.imm24.value, dut.rm.value = cond, pc, imm, rm
        for _ in range(4):
            await RisingEdge(dut.clk)
            await Timer(1, unit="ns")
        assert int(dut.taken.value) == taken
        if taken:
            assert int(dut.target.value) == target
        assert int(dut.link_we.value) == (1 if link else 0)
        if link:
            assert int(dut.link.value) == link
