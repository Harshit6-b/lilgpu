import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer


async def tick(dut):
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")


def pack(values):
    return sum(value << (32 * lane) for lane, value in enumerate(values))


async def issue(dut, instruction, expected_load, expected_mask):
    dut.ins.value = instruction
    dut.valid.value = 1
    await tick(dut)
    dut.valid.value = 0
    for _ in range(8):
        await tick(dut)
        if int(dut.mem_valid.value):
            assert int(dut.mem_load.value) == expected_load
            assert int(dut.mem_mask.value) == expected_mask
            assert int(dut.mem_warp.value) == 2
            assert int(dut.mem_reg.value) == 1
            assert int(dut.mem_pc.value) == 0x40
            assert int(dut.mem_size.value) == 2
            assert int(dut.mem_signed.value) == 0
            addresses = int(dut.mem_addr.value)
            for lane in range(8):
                assert (addresses >> (32 * lane)) & 0xFFFFFFFF == 0x10000004 + lane * 64
            assert int(dut.mem_wdata.value) == pack([0xABCD0000 + i for i in range(8)])
            assert int(dut.write_rd.value) == 0
            return
    assert False, "memory operation did not reach execute output"


@cocotb.test()
async def load_store_address_and_condition_follow_lane_data(dut):
    dut.rst.value = 1
    dut.valid.value = 0
    dut.ins.value = 0
    dut.pc.value = 0x40
    dut.warp.value = 2
    dut.nwarps.value = 4
    dut.active.value = 0xFF
    dut.rn.value = pack([0x10000000 + i * 64 for i in range(8)])
    dut.rm.value = 0
    dut.rs.value = 0
    dut.rd_old.value = pack([0xABCD0000 + i for i in range(8)])
    dut.nzcv.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await tick(dut)
    dut.rst.value = 0
    await issue(dut, 0xE5901004, 1, 0xFF)  # LDR r1, [r0, #4]
    await issue(dut, 0xE5801004, 0, 0xFF)  # STR r1, [r0, #4]
    dut.nzcv.value = sum((4 if lane % 2 else 0) << (4 * lane) for lane in range(8))
    await issue(dut, 0x05901004, 1, 0xAA)  # LDREQ, odd lanes only
