import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer


def pack(values, width):
    return sum(v << (i*width) for i, v in enumerate(values))


async def tick(dut):
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")


@cocotb.test()
async def one_add_eight_different_lanes(dut):
    dut.rst.value = 1
    dut.valid.value = 0
    dut.ins.value = 0
    dut.pc.value = 0
    dut.warp.value = 0
    dut.active.value = 0
    dut.rn.value = 0
    dut.rm.value = 0
    dut.rs.value = 0
    dut.rd_old.value = 0
    dut.nzcv.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await tick(dut)
    dut.rst.value = 0
    dut.valid.value = 1
    dut.ins.value = 0xE0802001  # add r2, r0, r1
    dut.pc.value = 0x100
    dut.warp.value = 3
    dut.active.value = 0xAB
    left = [10*i+1 for i in range(8)]
    right = [3*i+2 for i in range(8)]
    dut.rn.value = pack(left, 32)
    dut.rm.value = pack(right, 32)
    await tick(dut)
    dut.valid.value = 0
    for _ in range(4):
        await tick(dut)
    assert int(dut.valid_out.value) == 1
    assert int(dut.active_out.value) == 0xAB
    assert int(dut.write_rd.value) == 0xAB
    assert int(dut.write_flags.value) == 0
    assert int(dut.wa_out.value) == 2
    assert int(dut.warp_out.value) == 3
    assert int(dut.pc_out.value) == 0x100
    result = int(dut.result.value)
    for i in range(8):
        assert (result >> (32*i)) & 0xffffffff == left[i] + right[i]
