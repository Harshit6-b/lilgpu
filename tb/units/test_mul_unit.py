import random
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer


@cocotb.test()
async def random_low_and_long_products(dut):
    rng = random.Random(812)
    dut.rst.value = 1
    dut.valid.value = 0
    dut.warp.value = dut.a.value = dut.b.value = dut.acc.value = 0
    dut.op.value = dut.uop.value = dut.carry_in.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    dut.rst.value = 0
    mask = 0xffffffff
    for _ in range(100):
        a, b = rng.getrandbits(32), rng.getrandbits(32)
        acc = rng.getrandbits(32)
        op = rng.choice((0, 1, 2, 3, 4, 5, 6))
        signed = op in (4, 5, 6)
        if op == 6:
            aa = (a & 0xffff) - (1 << 16) if a & 0x8000 else a & 0xffff
            bb = (b & 0xffff) - (1 << 16) if b & 0x8000 else b & 0xffff
        else:
            aa = a - (1 << 32) if signed and a & (1 << 31) else a
            bb = b - (1 << 32) if signed and b & (1 << 31) else b
        prod = (aa * bb) & ((1 << 64) - 1)
        dut.valid.value, dut.warp.value = 1, 3
        dut.a.value, dut.b.value, dut.acc.value = a, b, acc
        dut.op.value, dut.uop.value, dut.carry_in.value = op, 0, 0
        for _ in range(4):
            await RisingEdge(dut.clk)
            await Timer(1, unit="ns")
        total_low = (prod & mask) + (acc if op in (1, 3, 5, 6) else 0)
        assert int(dut.out_valid.value) == 1
        assert int(dut.result.value) == (total_low & mask)
        if op in (2, 3, 4, 5, 6):
            dut.uop.value, dut.acc.value = 1, rng.getrandbits(32)
            dut.carry_in.value = (total_low >> 32) & 1
            for _ in range(4):
                await RisingEdge(dut.clk)
                await Timer(1, unit="ns")
            high = (prod >> 32) + (int(dut.acc.value) if op in (3, 5, 6) else 0) + (((total_low >> 32) & 1) if op in (3, 5, 6) else 0)
            assert int(dut.result.value) == high & mask
