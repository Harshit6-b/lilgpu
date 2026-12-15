import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer


@cocotb.test()
async def scheduler_and_pc_priorities(dut):
    for name in ("d_we", "b_we", "b_release", "w_we", "hold_set", "w_release"):
        getattr(dut, name).value = 0
    for name in ("d_warp", "b_warp", "w_warp", "hold_warp", "d_pc4", "b_target", "w_pc"):
        getattr(dut, name).value = 0
    dut.active.value = 0xff
    dut.rst.value = 1
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    dut.rst.value = 0
    for expected in range(8):
        assert int(dut.warp.value) == expected
        assert int(dut.valid.value) == 1
        assert int(dut.pc.value) == 0
        await RisingEdge(dut.clk)
        await Timer(1, unit="ns")
    assert int(dut.warp.value) == 0
    dut.d_we.value, dut.d_warp.value, dut.d_pc4.value = 1, 0, 4
    dut.hold_set.value, dut.hold_warp.value = 1, 0
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    dut.d_we.value = dut.hold_set.value = 0
    assert int(dut.pc_ready.value) & 1 == 0
    dut.b_we.value, dut.b_warp.value, dut.b_target.value = 1, 0, 0x100
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    dut.b_we.value = 0
    dut.w_we.value, dut.w_warp.value, dut.w_pc.value, dut.w_release.value = 1, 0, 0x200, 1
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    dut.w_we.value = dut.w_release.value = 0
    assert int(dut.pc_ready.value) & 1
    for _ in range(5):
        await RisingEdge(dut.clk)
        await Timer(1, unit="ns")
    assert int(dut.warp.value) == 0
    assert int(dut.pc.value) == 0x200
