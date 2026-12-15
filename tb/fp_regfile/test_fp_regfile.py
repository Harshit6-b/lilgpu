import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer


@cocotb.test()
async def all_warps_and_ports(dut):
    rng = random.Random(3242)
    expected = {}
    dut.we.value = 0
    dut.rwarp.value = 0
    dut.ra_a.value = 0
    dut.ra_b.value = 0
    dut.ra_c.value = 0
    dut.wwarp.value = 0
    dut.wa.value = 0
    dut.wd.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())

    # Initialize the full address space through the hardware write port.
    for warp in range(8):
        for reg in range(32):
            value = rng.getrandbits(32)
            dut.we.value = 1
            dut.wwarp.value = warp
            dut.wa.value = reg
            dut.wd.value = value
            await RisingEdge(dut.clk)
            await Timer(1, unit="ns")
            expected[warp, reg] = value
    dut.we.value = 0

    # Random simultaneous reads, interleaved with writes to other warps.
    for _ in range(1000):
        warp = rng.randrange(8)
        regs = [rng.randrange(32) for _ in range(3)]
        dut.rwarp.value = warp
        dut.ra_a.value, dut.ra_b.value, dut.ra_c.value = regs
        await Timer(1, unit="ns")
        for name, reg in zip(("rd_a", "rd_b", "rd_c"), regs):
            assert int(getattr(dut, name).value) == expected[warp, reg]
        wwarp, wa, wd = rng.randrange(8), rng.randrange(32), rng.getrandbits(32)
        dut.we.value, dut.wwarp.value, dut.wa.value, dut.wd.value = 1, wwarp, wa, wd
        await RisingEdge(dut.clk)
        await Timer(1, unit="ns")
        expected[wwarp, wa] = wd
    dut.we.value = 0
