import cocotb
import math
import struct
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer


async def tick(dut):
    await RisingEdge(dut.s_axi_aclk)
    await Timer(1, unit="ns")


async def write(dut, addr, value, expected=0, strobe=15):
    dut.s_axi_awaddr.value = addr
    dut.s_axi_wdata.value = value
    dut.s_axi_wstrb.value = strobe
    dut.s_axi_awvalid.value = 1
    dut.s_axi_wvalid.value = 1
    for _ in range(5):
        ready_aw = int(dut.s_axi_awready.value)
        ready_w = int(dut.s_axi_wready.value)
        await tick(dut)
        if ready_aw and ready_w:
            break
    else:
        assert False, "AXI write was not accepted"
    dut.s_axi_awvalid.value = 0
    dut.s_axi_wvalid.value = 0
    for _ in range(6):
        await tick(dut)
        if int(dut.s_axi_bvalid.value):
            assert int(dut.s_axi_bresp.value) == expected
            dut.s_axi_bready.value = 1
            await tick(dut)
            dut.s_axi_bready.value = 0
            return
    assert False, "AXI write response missing"


async def read(dut, addr, expected_resp=0):
    dut.s_axi_araddr.value = addr
    dut.s_axi_arvalid.value = 1
    for _ in range(5):
        ready = int(dut.s_axi_arready.value)
        await tick(dut)
        if ready:
            break
    else:
        assert False, "AXI read was not accepted"
    dut.s_axi_arvalid.value = 0
    for _ in range(6):
        await tick(dut)
        if int(dut.s_axi_rvalid.value):
            assert int(dut.s_axi_rresp.value) == expected_resp
            value = int(dut.s_axi_rdata.value)
            dut.s_axi_rready.value = 1
            await tick(dut)
            dut.s_axi_rready.value = 0
            return value
    assert False, "AXI read response missing"


@cocotb.test()
async def host_load_launch_irq_and_result(dut):
    dut.s_axi_aresetn.value = 0
    dut.s_axi_awaddr.value = 0
    dut.s_axi_awvalid.value = 0
    dut.s_axi_wdata.value = 0
    dut.s_axi_wstrb.value = 0
    dut.s_axi_wvalid.value = 0
    dut.s_axi_bready.value = 0
    dut.s_axi_araddr.value = 0
    dut.s_axi_arvalid.value = 0
    dut.s_axi_rready.value = 0
    cocotb.start_soon(Clock(dut.s_axi_aclk, 10, unit="ns").start())
    await tick(dut)
    dut.s_axi_aresetn.value = 1
    assert await read(dut, 0) == 0x4C475055
    assert await read(dut, 0x18) == 1
    await write(dut, 0x18, 1)
    program = (0xE3A00201, 0xE5901000, 0xE2811001,
               0xE5801004, 0xE7F000F0)
    for index, word in enumerate(program):
        await write(dut, 0x10000 + 4 * index, word)
        assert await read(dut, 0x10000 + 4 * index) == word
    await write(dut, 0x20000, 41)
    assert await read(dut, 0x20000) == 41
    await write(dut, 0x20004, 99, expected=2, strobe=1)
    await write(dut, 0x7FFFC, 0x12345678)
    assert await read(dut, 0x7FFFC) == 0x12345678
    await write(dut, 0, 1)
    await read(dut, 0x20000, expected_resp=2)
    await write(dut, 0x10000, 0, expected=2)
    for _ in range(240):
        await tick(dut)
        if int(dut.irq.value):
            break
    else:
        assert False, "GPU did not signal completion"
    status = await read(dut, 4)
    assert status & 0b110 == 0b110
    assert await read(dut, 0x20004) == 42
    await write(dut, 0x20, 1)
    assert int(dut.irq.value) == 0


@cocotb.test()
async def matrix_tile_uses_wide_scratchpad_port(dut):
    dut.s_axi_aresetn.value = 0
    dut.s_axi_awaddr.value = 0
    dut.s_axi_awvalid.value = 0
    dut.s_axi_wdata.value = 0
    dut.s_axi_wstrb.value = 0
    dut.s_axi_wvalid.value = 0
    dut.s_axi_bready.value = 0
    dut.s_axi_araddr.value = 0
    dut.s_axi_arvalid.value = 0
    dut.s_axi_rready.value = 0
    cocotb.start_soon(Clock(dut.s_axi_aclk, 10, unit="ns").start())
    await tick(dut)
    dut.s_axi_aresetn.value = 1
    a = ([1 + i for i in range(16)], [-1] * 16)
    b = ([2] * 16, [-3] * 16)
    for i in range(2):
        for lane in range(16):
            await write(dut, 0x20000 + 4 * ((100 + i) * 16 + lane), a[i][lane])
            await write(dut, 0x20000 + 4 * ((200 + i) * 16 + lane), b[i][lane])
    await write(dut, 0x38, 100)
    await write(dut, 0x3C, 200)
    await write(dut, 0x40, 10000)
    await write(dut, 0x44, (1 << 16) | (2 << 8) | 2)
    await write(dut, 0x30, 1)
    assert await read(dut, 0x34) & 1
    await read(dut, 0x20000, expected_resp=2)
    for _ in range(120):
        status = await read(dut, 0x34)
        if status & 2:
            break
    else:
        assert False, "matrix completion missing"
    assert int(dut.irq.value)
    for i in range(2):
        for j in range(2):
            want = sum(a[i][lane] * b[j][lane] for lane in range(16))
            got = await read(dut, 0x20000 + 4 * (10000 + i * 2 + j))
            assert got == want & 0xFFFFFFFF
    await write(dut, 0x34, 2)
    assert not int(dut.irq.value)
    for lane in range(16):
        raw = struct.unpack("<I", struct.pack("<f", float(lane + 1)))[0]
        await write(dut, 0x20000 + 4 * (300 * 16 + lane), raw)
        await write(dut, 0x20000 + 4 * (400 * 16 + lane), 0x3F000000)
    await write(dut, 0x38, 300)
    await write(dut, 0x3C, 400)
    await write(dut, 0x40, 11000)
    await write(dut, 0x44, (1 << 16) | (1 << 8) | 1)
    await write(dut, 0x48, 1)
    await write(dut, 0x30, 1)
    for _ in range(80):
        status = await read(dut, 0x34)
        if status & 2:
            break
    else:
        assert False, "FP32 matrix completion missing"
    assert await read(dut, 0x20000 + 4 * 11000) == 0x42880000
    await write(dut, 0x34, 2)


@cocotb.test()
async def host_launches_fp32_special_functions(dut):
    dut.s_axi_aresetn.value = 0
    dut.s_axi_awaddr.value = 0
    dut.s_axi_awvalid.value = 0
    dut.s_axi_wdata.value = 0
    dut.s_axi_wstrb.value = 0
    dut.s_axi_wvalid.value = 0
    dut.s_axi_bready.value = 0
    dut.s_axi_araddr.value = 0
    dut.s_axi_arvalid.value = 0
    dut.s_axi_rready.value = 0
    cocotb.start_soon(Clock(dut.s_axi_aclk, 10, unit="ns").start())
    await tick(dut)
    dut.s_axi_aresetn.value = 1
    for op, x, want in ((0, 1.0, math.e), (1, 2.0, 0.5),
                        (2, 4.0, 0.5), (3, -2.0, 0.0)):
        raw = struct.unpack("<I", struct.pack("<f", x))[0]
        await write(dut, 0x58, raw)
        await write(dut, 0x5C, op)
        await write(dut, 0x50, 1)
        for _ in range(30):
            status = await read(dut, 0x54)
            if status & 2:
                break
        else:
            assert False, "SFU completion missing"
        got = struct.unpack("<f", struct.pack("<I", await read(dut, 0x60)))[0]
        assert math.isclose(got, want, rel_tol=1e-6)
        assert int(dut.irq.value)
        await write(dut, 0x54, 2)
        assert not int(dut.irq.value)


@cocotb.test()
async def fp32_rms_normalization_uses_matrix_sfu_and_lanes(dut):
    dut.s_axi_aresetn.value = 0
    dut.s_axi_awaddr.value = 0
    dut.s_axi_awvalid.value = 0
    dut.s_axi_wdata.value = 0
    dut.s_axi_wstrb.value = 0
    dut.s_axi_wvalid.value = 0
    dut.s_axi_bready.value = 0
    dut.s_axi_araddr.value = 0
    dut.s_axi_arvalid.value = 0
    dut.s_axi_rready.value = 0
    cocotb.start_soon(Clock(dut.s_axi_aclk, 10, unit="ns").start())
    await tick(dut)
    dut.s_axi_aresetn.value = 1

    def raw(number):
        return struct.unpack("<I", struct.pack("<f", number))[0]

    values = [float(i + 1) for i in range(8)]
    for lane in range(16):
        x = values[lane] if lane < 8 else 0.0
        await write(dut, 0x20000 + 4 * (100 * 16 + lane), raw(x))
        await write(dut, 0x20000 + 4 * (200 * 16 + lane), raw(x / 8.0))
    await write(dut, 0x38, 100)
    await write(dut, 0x3C, 200)
    await write(dut, 0x40, 10000)
    await write(dut, 0x44, (1 << 16) | (1 << 8) | 1)
    await write(dut, 0x48, 1)
    await write(dut, 0x30, 1)
    for _ in range(80):
        status = await read(dut, 0x34)
        if status & 2:
            break
    else:
        assert False, "mean-square matrix did not finish"
    mean_square = await read(dut, 0x20000 + 4 * 10000)
    assert mean_square == raw(25.5)
    await write(dut, 0x34, 2)

    await write(dut, 0x58, mean_square)
    await write(dut, 0x5C, 2)
    await write(dut, 0x50, 1)
    for _ in range(30):
        status = await read(dut, 0x54)
        if status & 2:
            break
    else:
        assert False, "rsqrt did not finish"
    scale_bits = await read(dut, 0x60)
    scale = struct.unpack("<f", struct.pack("<I", scale_bits))[0]
    assert math.isclose(scale, 1 / math.sqrt(25.5), rel_tol=1e-6)
    await write(dut, 0x54, 2)

    for lane, x in enumerate(values):
        await write(dut, 0x20000 + 4 * lane, raw(x))
        await write(dut, 0x20000 + 64 + 4 * lane, 0)
    await write(dut, 0x20000 + 0x100, scale_bits)
    await write(dut, 0x20000 + 0x104, 0)
    program = (0xEE102010, 0xE3A00201, 0xE0800102, 0xE3A01201,
               0xE2811C01, 0xED900A00, 0xEDD10A00, 0xED911A01,
               0xEEA01A20, 0xED801A10, 0xE7F000F0)
    for i, word in enumerate(program):
        await write(dut, 0x10000 + 4 * i, word)
    await write(dut, 0, 1)
    for _ in range(1000):
        status = await read(dut, 4)
        if (status & 6) == 6:
            break
    else:
        assert False, "normalization GPU kernel did not finish"
    for lane, x in enumerate(values):
        got_bits = await read(dut, 0x20000 + 64 + 4 * lane)
        got = struct.unpack("<f", struct.pack("<I", got_bits))[0]
        assert math.isclose(got, x * scale, rel_tol=1e-6)
