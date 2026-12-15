import random
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer


@cocotb.test()
async def all_warps_random_ports(dut):
    rng = random.Random(321)
    regs, flags = {}, {}
    dut.we.value = 0
    dut.fwe.value = 0
    dut.rwarp.value = 0
    dut.pc8.value = 0x1008
    dut.ra_a.value = dut.ra_b.value = dut.ra_c.value = 0
    dut.wwarp.value = dut.fwarp.value = 0
    dut.wa.value = dut.wd.value = dut.fnzcv.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    for warp in range(8):
        for reg in range(15):
            value = rng.getrandbits(32)
            dut.we.value, dut.wwarp.value, dut.wa.value, dut.wd.value = 1, warp, reg, value
            await RisingEdge(dut.clk)
            await Timer(1, unit="ns")
            regs[warp, reg] = value
        dut.we.value = 0
        dut.fwe.value, dut.fwarp.value, dut.fnzcv.value = 1, warp, warp
        await RisingEdge(dut.clk)
        await Timer(1, unit="ns")
        flags[warp] = warp
    dut.fwe.value = 0
    for _ in range(500):
        warp = rng.randrange(8)
        a, b, c = (rng.randrange(15) for _ in range(3))
        dut.rwarp.value, dut.ra_a.value, dut.ra_b.value, dut.ra_c.value = warp, a, b, c
        await Timer(1, unit="ns")
        assert int(dut.rd_a.value) == regs[warp, a]
        assert int(dut.rd_b.value) == regs[warp, b]
        assert int(dut.rd_c.value) == regs[warp, c]
        assert int(dut.val_a.value) == regs[warp, a]
        assert int(dut.val_b.value) == regs[warp, b]
        assert int(dut.val_c.value) == regs[warp, c]
        assert int(dut.nzcv.value) == flags[warp]
    for port in ("a", "b", "c"):
        getattr(dut, "ra_" + port).value = 15
        dut.pc8.value = 0x2348
        await Timer(1, unit="ns")
        assert int(getattr(dut, "val_" + port).value) == 0x2348
        getattr(dut, "ra_" + port).value = 0
