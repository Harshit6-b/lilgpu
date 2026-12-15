import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer


def pack(values):
    return sum((v & 255) << (8 * i) for i, v in enumerate(values))


@cocotb.test()
async def signed_dot_and_accumulate(dut):
    dut.rst.value = 1
    dut.in_valid.value = 0
    dut.acc_clear.value = 0
    dut.in_a.value = 0
    dut.in_b.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    dut.rst.value = 0
    rng = random.Random(1234)
    expected = []
    running = 0
    samples = [([-128] * 16, [-128] * 16, True),
               ([127] * 16, [-128] * 16, False)]
    for n in range(120):
        a = [rng.randrange(-128, 128) for _ in range(16)]
        b = [rng.randrange(-128, 128) for _ in range(16)]
        samples.append((a, b, n % 17 == 0))
    for a, b, clear in samples:
        dut.in_a.value = pack(a)
        dut.in_b.value = pack(b)
        dut.acc_clear.value = int(clear)
        dut.in_valid.value = 1
        if clear:
            running = 0
        running = (running + sum(x * y for x, y in zip(a, b))) & 0xFFFFFFFF
        expected.append(running)
        await RisingEdge(dut.clk)
        await Timer(1, unit="ns")
        if int(dut.out_valid.value):
            assert int(dut.out_sum.value) == expected.pop(0)
    dut.in_valid.value = 0
    for _ in range(3):
        await RisingEdge(dut.clk)
        await Timer(1, unit="ns")
        if int(dut.out_valid.value):
            assert int(dut.out_sum.value) == expected.pop(0)
    assert not expected
