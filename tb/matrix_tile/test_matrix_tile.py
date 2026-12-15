import random
import struct

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer


async def tick(dut):
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")


async def write(dut, word, value):
    dut.host_word_addr.value = word
    dut.host_wdata.value = value & 0xFFFFFFFF
    dut.host_we.value = 1
    await tick(dut)
    dut.host_we.value = 0


async def read(dut, word):
    dut.host_word_addr.value = word
    await tick(dut)
    return int(dut.host_rdata.value)


@cocotb.test()
async def general_signed_tile_and_bad_descriptor(dut):
    dut.rst.value = 1
    dut.start.value = 0
    dut.host_we.value = 0
    dut.host_word_addr.value = 0
    dut.host_wdata.value = 0
    dut.a_base.value = 100
    dut.b_base.value = 200
    dut.c_base.value = 10000
    dut.m_count.value = 2
    dut.n_count.value = 3
    dut.k_blocks.value = 2
    dut.fp_mode.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await tick(dut)
    dut.rst.value = 0
    rng = random.Random(4)
    a = [[[rng.randrange(-128, 128) for _ in range(16)] for _ in range(2)]
         for _ in range(2)]
    b = [[[rng.randrange(-128, 128) for _ in range(16)] for _ in range(2)]
         for _ in range(3)]
    for i in range(2):
        for k in range(2):
            for lane, value in enumerate(a[i][k]):
                await write(dut, (100 + i*2 + k)*16 + lane, value)
    for j in range(3):
        for k in range(2):
            for lane, value in enumerate(b[j][k]):
                await write(dut, (200 + j*2 + k)*16 + lane, value)
    dut.start.value = 1
    await tick(dut)
    dut.start.value = 0
    for _ in range(300):
        await tick(dut)
        if int(dut.done.value):
            break
    else:
        assert False, "matrix tile did not finish"
    assert not int(dut.fault.value)
    for i in range(2):
        for j in range(3):
            expected = sum(a[i][k][lane] * b[j][k][lane]
                           for k in range(2) for lane in range(16))
            assert await read(dut, 10000 + i*3 + j) == expected & 0xFFFFFFFF
    dut.a_base.value = 6143
    dut.start.value = 1
    await tick(dut)
    dut.start.value = 0
    await tick(dut)
    await tick(dut)
    assert int(dut.fault.value)
    assert not int(dut.busy.value)


@cocotb.test()
async def fp32_tile_accumulates_sixteen_products(dut):
    dut.rst.value = 1
    dut.start.value = 0
    dut.host_we.value = 0
    dut.host_word_addr.value = 0
    dut.host_wdata.value = 0
    dut.a_base.value = 300
    dut.b_base.value = 400
    dut.c_base.value = 11000
    dut.m_count.value = 1
    dut.n_count.value = 1
    dut.k_blocks.value = 1
    dut.fp_mode.value = 1
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await tick(dut)
    dut.rst.value = 0
    for lane in range(16):
        a = struct.unpack("<I", struct.pack("<f", float(lane + 1)))[0]
        await write(dut, 300 * 16 + lane, a)
        await write(dut, 400 * 16 + lane, 0x3F000000)
    dut.start.value = 1
    await tick(dut)
    dut.start.value = 0
    for _ in range(180):
        await tick(dut)
        if int(dut.done.value):
            break
    else:
        assert False, "FP32 matrix tile did not finish"
    assert await read(dut, 11000) == 0x42880000


@cocotb.test()
async def fp32_tile_handles_multiple_outputs_and_k_blocks(dut):
    dut.rst.value = 1
    dut.start.value = 0
    dut.host_we.value = 0
    dut.host_word_addr.value = 0
    dut.host_wdata.value = 0
    dut.a_base.value = 500
    dut.b_base.value = 600
    dut.c_base.value = 12000
    dut.m_count.value = 2
    dut.n_count.value = 2
    dut.k_blocks.value = 2
    dut.fp_mode.value = 1
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await tick(dut)
    dut.rst.value = 0
    a = ((1.0, 2.0), (3.0, 4.0))
    b = ((0.5, 1.0), (1.5, 2.0))
    for i in range(2):
        for k in range(2):
            raw = struct.unpack("<I", struct.pack("<f", a[i][k]))[0]
            for lane in range(16):
                await write(dut, (500 + i*2 + k)*16 + lane, raw)
    for j in range(2):
        for k in range(2):
            raw = struct.unpack("<I", struct.pack("<f", b[j][k]))[0]
            for lane in range(16):
                await write(dut, (600 + j*2 + k)*16 + lane, raw)
    dut.start.value = 1
    await tick(dut)
    dut.start.value = 0
    for _ in range(1000):
        await tick(dut)
        if int(dut.done.value):
            break
    else:
        assert False, "multi-output FP32 matrix tile did not finish"
    for i in range(2):
        for j in range(2):
            want = 16.0 * sum(a[i][k] * b[j][k] for k in range(2))
            raw = struct.unpack("<I", struct.pack("<f", want))[0]
            assert await read(dut, 12000 + i*2 + j) == raw
