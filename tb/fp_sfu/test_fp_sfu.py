import math
import struct

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer


def bits(value):
    return struct.unpack("<I", struct.pack("<f", value))[0]


def value(raw):
    return struct.unpack("<f", struct.pack("<I", raw))[0]


async def tick(dut):
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")


@cocotb.test()
async def exp_recip_rsqrt_and_relu(dut):
    dut.rst.value = 1
    dut.start.value = 0
    dut.op.value = 0
    dut.x.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await tick(dut)
    dut.rst.value = 0
    cases = [(0, -3.0, math.exp(-3.0)), (0, 0.0, 1.0),
             (0, 3.0, math.exp(3.0)), (1, -4.0, -0.25),
             (1, 0.5, 2.0), (2, 0.25, 2.0), (2, 9.0, 1/3)]
    for op, x, want in cases:
        dut.op.value = op
        dut.x.value = bits(x)
        dut.start.value = 1
        await tick(dut)
        dut.start.value = 0
        assert int(dut.busy.value)
        for _ in range(20):
            await tick(dut)
            if int(dut.done.value):
                break
        else:
            assert False, "SFU did not complete"
        got = value(int(dut.result.value))
        assert math.isclose(got, want, rel_tol=1e-6, abs_tol=1e-7)
        assert not int(dut.busy.value)
    dut.op.value = 3
    dut.x.value = bits(-2.0)
    dut.start.value = 1
    await tick(dut)
    assert int(dut.done.value)
    assert int(dut.result.value) == 0
    assert not int(dut.busy.value)
