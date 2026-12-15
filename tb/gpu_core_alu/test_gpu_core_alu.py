import cocotb
import struct
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer


@cocotb.test()
async def shared_mul_and_long_product_per_lane(dut):
    dut.rst.value = 1
    dut.start.value = 0
    dut.nwarps.value = 0
    dut.code_we.value = 0
    dut.code_addr.value = 0
    dut.code_wdata.value = 0
    dut.rf_we.value = 0
    dut.rf_lane.value = 0
    dut.rf_warp.value = 0
    dut.rf_reg.value = 0
    dut.rf_wdata.value = 0
    dut.host_sp_we.value = 0
    dut.host_sp_addr.value = 0
    dut.host_sp_wdata.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    program = (
        0xE0000090 | (5 << 16) | (3 << 8) | 2,  # MUL r5, r2, r3
        0xE0800090 | (7 << 16) | (6 << 12) | (3 << 8) | 2,
        0xE7F000F0,
    )
    for i, word in enumerate(program):
        dut.code_we.value = 1
        dut.code_addr.value = i * 4
        dut.code_wdata.value = word
        await tick(dut)
    dut.code_we.value = 0
    for lane in range(8):
        for reg, value in ((2, 0xFFFFFFF0 + lane), (3, 17 + lane)):
            dut.rf_we.value = 1
            dut.rf_lane.value = lane
            dut.rf_warp.value = 0
            dut.rf_reg.value = reg
            dut.rf_wdata.value = value
            await tick(dut)
    dut.rf_we.value = 0
    dut.rst.value = 0
    dut.start.value = 1
    dut.nwarps.value = 1
    await tick(dut)
    dut.start.value = 0
    seen = []
    for _ in range(180):
        await tick(dut)
        if int(dut.retire_valid.value) and int(dut.retire_mask.value):
            reg = int(dut.retire_reg.value)
            if reg not in (5, 6, 7):
                continue
            seen.append(reg)
            assert int(dut.retire_mask.value) == 255
            data = int(dut.retire_data.value)
            for lane in range(8):
                product = (0xFFFFFFF0 + lane) * (17 + lane)
                want = (product >> 32) if reg == 7 else product
                assert (data >> (32 * lane)) & 0xFFFFFFFF == want & 0xFFFFFFFF
            if len(seen) == 3:
                break
    assert seen == [5, 6, 7]


@cocotb.test()
async def fp32_load_fma_store_through_shared_scratchpad(dut):
    dut.rst.value = 1
    dut.matrix_rst.value = 1
    dut.matrix_start.value = 0
    dut.start.value = 0
    dut.nwarps.value = 0
    dut.code_we.value = 0
    dut.code_addr.value = 0
    dut.code_wdata.value = 0
    dut.rf_we.value = 0
    dut.rf_lane.value = 0
    dut.rf_warp.value = 0
    dut.rf_reg.value = 0
    dut.rf_wdata.value = 0
    dut.host_sp_we.value = 0
    dut.host_sp_addr.value = 0
    dut.host_sp_wdata.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    program = (0xE3A00201, 0xED900A00, 0xEDD00A01, 0xED901A02,
               0xEEA00A81, 0xED800A03, 0xE7F000F0)
    for i, word in enumerate(program):
        dut.code_we.value = 1
        dut.code_addr.value = 4 * i
        dut.code_wdata.value = word
        await tick(dut)
    dut.code_we.value = 0
    for address, value in ((0, 0x3F800000), (4, 0x40000000),
                           (8, 0x40400000), (12, 0)):
        dut.host_sp_we.value = 1
        dut.host_sp_addr.value = address
        dut.host_sp_wdata.value = value
        await tick(dut)
    dut.host_sp_we.value = 0
    dut.rst.value = 0
    dut.matrix_rst.value = 0
    dut.start.value = 1
    dut.nwarps.value = 1
    await tick(dut)
    dut.start.value = 0
    for _ in range(700):
        await tick(dut)
        if int(dut.all_done.value):
            break
    else:
        assert False, "FP kernel did not finish"
    dut.host_sp_addr.value = 12
    await tick(dut)
    assert int(dut.host_sp_rdata.value) == 0x40E00000


@cocotb.test()
async def conditional_warp_reductions_broadcast_to_passing_lanes(dut):
    dut.rst.value = 1
    dut.start.value = 0
    dut.nwarps.value = 0
    dut.code_we.value = 0
    dut.code_addr.value = 0
    dut.code_wdata.value = 0
    dut.rf_we.value = 0
    dut.rf_lane.value = 0
    dut.rf_warp.value = 0
    dut.rf_reg.value = 0
    dut.rf_wdata.value = 0
    dut.host_sp_we.value = 0
    dut.matrix_start.value = 0
    dut.matrix_rst.value = 1
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    program = [0xE3500004, 0xBE145012]
    program += [0xEE100010 | (sel << 16) | (dest << 12) | 2
                for sel, dest in ((5, 6), (6, 7), (7, 8))]
    program.append(0xE7F000F0)
    for i, word in enumerate(program):
        dut.code_we.value = 1
        dut.code_addr.value = i * 4
        dut.code_wdata.value = word
        await tick(dut)
    dut.code_we.value = 0
    for lane in range(8):
        for reg, word in ((0, lane), (2, lane + 1)):
            dut.rf_we.value = 1
            dut.rf_lane.value = lane
            dut.rf_warp.value = 0
            dut.rf_reg.value = reg
            dut.rf_wdata.value = word
            await tick(dut)
    dut.rf_we.value = 0
    dut.rst.value = 0
    dut.matrix_rst.value = 0
    dut.start.value = 1
    dut.nwarps.value = 1
    await tick(dut)
    dut.start.value = 0
    expected = {5: (0x0F, 10), 6: (0xFF, 1),
                7: (0xFF, 8), 8: (0xFF, 0xFF)}
    seen = set()
    for _ in range(200):
        await tick(dut)
        if int(dut.retire_valid.value) and int(dut.retire_mask.value):
            reg = int(dut.retire_reg.value)
            if reg not in expected:
                continue
            mask, word = expected[reg]
            assert int(dut.retire_mask.value) == mask
            data = int(dut.retire_data.value)
            for lane in range(8):
                if mask & (1 << lane):
                    assert (data >> (32 * lane)) & 0xFFFFFFFF == word
            seen.add(reg)
            if len(seen) == 4:
                break
    assert seen == set(expected)


@cocotb.test()
async def fp32_registers_and_memory_are_private_to_each_lane(dut):
    dut.rst.value = 1
    dut.matrix_rst.value = 1
    dut.matrix_start.value = 0
    dut.start.value = 0
    dut.nwarps.value = 0
    dut.code_we.value = 0
    dut.rf_we.value = 0
    dut.host_sp_we.value = 0
    dut.host_sp_addr.value = 0
    dut.host_sp_wdata.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    program = (0xED900A00, 0xEDD00A01, 0xED901A02,
               0xEEA00A81, 0xED800A03, 0xE7F000F0)
    for i, word in enumerate(program):
        dut.code_we.value = 1
        dut.code_addr.value = i * 4
        dut.code_wdata.value = word
        await tick(dut)
    dut.code_we.value = 0
    for lane in range(8):
        dut.rf_we.value = 1
        dut.rf_lane.value = lane
        dut.rf_warp.value = 0
        dut.rf_reg.value = 0
        dut.rf_wdata.value = 0x10000000 + 16 * lane
        await tick(dut)
        for offset, number in ((0, float(lane + 1)), (4, 2.0),
                               (8, 0.5), (12, 0.0)):
            raw = struct.unpack("<I", struct.pack("<f", number))[0]
            dut.host_sp_we.value = 1
            dut.host_sp_addr.value = 16 * lane + offset
            dut.host_sp_wdata.value = raw
            await tick(dut)
            dut.host_sp_we.value = 0
    dut.rf_we.value = 0
    dut.rst.value = 0
    dut.matrix_rst.value = 0
    dut.start.value = 1
    dut.nwarps.value = 1
    await tick(dut)
    dut.start.value = 0
    for _ in range(700):
        await tick(dut)
        if int(dut.all_done.value):
            break
    else:
        assert False, "private FP kernel did not finish"
    for lane in range(8):
        dut.host_sp_addr.value = 16 * lane + 12
        await tick(dut)
        want = struct.unpack("<I", struct.pack("<f", float(lane + 2)))[0]
        assert int(dut.host_sp_rdata.value) == want


@cocotb.test()
async def alu_write_to_pc_diverges_and_rejoins_lanes(dut):
    dut.rst.value = 1
    dut.matrix_rst.value = 1
    dut.matrix_start.value = 0
    dut.start.value = 0
    dut.nwarps.value = 0
    dut.code_we.value = 0
    dut.rf_we.value = 0
    dut.host_sp_we.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    program = (0xE1A0F000, 0xE3A02063, 0xE3A02001,
               0xE2823001, 0xE7F000F0)
    for i, word in enumerate(program):
        dut.code_we.value = 1
        dut.code_addr.value = 4 * i
        dut.code_wdata.value = word
        await tick(dut)
    dut.code_we.value = 0
    for lane in range(8):
        for reg, word in ((0, 8 if lane < 4 else 12), (2, 10)):
            dut.rf_we.value = 1
            dut.rf_lane.value = lane
            dut.rf_warp.value = 0
            dut.rf_reg.value = reg
            dut.rf_wdata.value = word
            await tick(dut)
    dut.rf_we.value = 0
    dut.rst.value = 0
    dut.matrix_rst.value = 0
    dut.start.value = 1
    dut.nwarps.value = 1
    await tick(dut)
    dut.start.value = 0
    saw_eight = saw_twelve = False
    for _ in range(130):
        await tick(dut)
        if int(dut.retire_valid.value) and int(dut.retire_mask.value):
            pc = int(dut.retire_pc.value)
            mask = int(dut.retire_mask.value)
            if pc == 8:
                assert mask == 0x0F
                saw_eight = True
            if pc == 12:
                assert mask == 0xFF
                data = int(dut.retire_data.value)
                for lane in range(8):
                    want = 2 if lane < 4 else 11
                    assert (data >> (32 * lane)) & 0xFFFFFFFF == want
                saw_twelve = True
                break
    assert saw_eight and saw_twelve


@cocotb.test()
async def scratchpad_load_to_pc_diverges_and_rejoins_lanes(dut):
    dut.rst.value = 1
    dut.matrix_rst.value = 1
    dut.matrix_start.value = 0
    dut.start.value = 0
    dut.nwarps.value = 0
    dut.code_we.value = 0
    dut.rf_we.value = 0
    dut.host_sp_we.value = 0
    dut.host_sp_addr.value = 0
    dut.host_sp_wdata.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    program = (0xE590F000, 0xE3A02063, 0xE3A02001,
               0xE2823001, 0xE7F000F0)
    for i, word in enumerate(program):
        dut.code_we.value = 1
        dut.code_addr.value = 4 * i
        dut.code_wdata.value = word
        await tick(dut)
    dut.code_we.value = 0
    for lane in range(8):
        dut.host_sp_we.value = 1
        dut.host_sp_addr.value = 4 * lane
        dut.host_sp_wdata.value = 8 if lane < 4 else 12
        await tick(dut)
        dut.host_sp_we.value = 0
        for reg, word in ((0, 0x10000000 + 4 * lane), (2, 10)):
            dut.rf_we.value = 1
            dut.rf_lane.value = lane
            dut.rf_warp.value = 0
            dut.rf_reg.value = reg
            dut.rf_wdata.value = word
            await tick(dut)
    dut.rf_we.value = 0
    dut.rst.value = 0
    dut.matrix_rst.value = 0
    dut.start.value = 1
    dut.nwarps.value = 1
    await tick(dut)
    dut.start.value = 0
    saw_eight = saw_twelve = False
    for _ in range(260):
        await tick(dut)
        if int(dut.retire_valid.value) and int(dut.retire_mask.value):
            pc = int(dut.retire_pc.value)
            mask = int(dut.retire_mask.value)
            if pc == 8:
                assert mask == 0x0F
                saw_eight = True
            if pc == 12:
                assert mask == 0xFF
                data = int(dut.retire_data.value)
                for lane in range(8):
                    want = 2 if lane < 4 else 11
                    assert (data >> (32 * lane)) & 0xFFFFFFFF == want
                saw_twelve = True
                break
    assert saw_eight and saw_twelve


async def tick(dut):
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")


@cocotb.test()
async def shared_add_with_private_registers(dut):
    dut.rst.value = 1
    dut.start.value = 0
    dut.nwarps.value = 0
    dut.code_we.value = 0
    dut.code_addr.value = 0
    dut.code_wdata.value = 0
    dut.rf_we.value = 0
    dut.rf_lane.value = 0
    dut.rf_warp.value = 0
    dut.rf_reg.value = 0
    dut.rf_wdata.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    for addr, word in ((0, 0xE0802001), (4, 0xE7F000F0)):
        dut.code_we.value = 1
        dut.code_addr.value = addr
        dut.code_wdata.value = word
        await tick(dut)
    dut.code_we.value = 0
    for lane in range(8):
        for reg, value in ((0, 10*lane+1), (1, 3*lane+2)):
            dut.rf_we.value = 1
            dut.rf_lane.value = lane
            dut.rf_warp.value = 0
            dut.rf_reg.value = reg
            dut.rf_wdata.value = value
            await tick(dut)
    dut.rf_we.value = 0
    dut.rst.value = 0
    dut.start.value = 1
    dut.nwarps.value = 1
    await tick(dut)
    dut.start.value = 0
    seen = False
    for _ in range(70):
        await tick(dut)
        if int(dut.retire_valid.value) and int(dut.retire_mask.value):
            assert int(dut.retire_warp.value) == 0
            assert int(dut.retire_reg.value) == 2
            assert int(dut.retire_mask.value) == 255
            data = int(dut.retire_data.value)
            for lane in range(8):
                assert (data >> (32*lane)) & 0xffffffff == 13*lane + 3
            seen = True
            break
    assert seen

@cocotb.test()
async def branch_changes_all_lane_pcs(dut):
    dut.rst.value = 1
    dut.start.value = 0
    dut.nwarps.value = 0
    dut.code_we.value = 0
    dut.code_addr.value = 0
    dut.code_wdata.value = 0
    dut.rf_we.value = 0
    dut.rf_lane.value = 0
    dut.rf_warp.value = 0
    dut.rf_reg.value = 0
    dut.rf_wdata.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    for addr, word in ((0, 0xEA000000), (4, 0xE3A02063),
                       (8, 0xE0802001), (12, 0xE7F000F0)):
        dut.code_we.value = 1
        dut.code_addr.value = addr
        dut.code_wdata.value = word
        await tick(dut)
    dut.code_we.value = 0
    for lane in range(8):
        for reg, value in ((0, lane+1), (1, 2*lane+2)):
            dut.rf_we.value = 1
            dut.rf_lane.value = lane
            dut.rf_warp.value = 0
            dut.rf_reg.value = reg
            dut.rf_wdata.value = value
            await tick(dut)
    dut.rf_we.value = 0
    dut.rst.value = 0
    dut.start.value = 1
    dut.nwarps.value = 1
    await tick(dut)
    dut.start.value = 0
    seen = False
    for _ in range(100):
        await tick(dut)
        if int(dut.retire_valid.value) and int(dut.retire_mask.value):
            assert int(dut.retire_pc.value) == 8
            assert int(dut.retire_reg.value) == 2
            data = int(dut.retire_data.value)
            for lane in range(8):
                assert (data >> (32*lane)) & 0xffffffff == 3*lane+3
            seen = True
            break
    assert seen

@cocotb.test()
async def lanes_diverge_then_rejoin(dut):
    dut.rst.value = 1
    dut.start.value = 0
    dut.nwarps.value = 0
    dut.code_we.value = 0
    dut.code_addr.value = 0
    dut.code_wdata.value = 0
    dut.rf_we.value = 0
    dut.rf_lane.value = 0
    dut.rf_warp.value = 0
    dut.rf_reg.value = 0
    dut.rf_wdata.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    program = (
        0xE3500004,  # cmp r0, #4
        0xBA000000,  # blt PC+8, to address 12
        0xE3A02064,  # mov r2, #100 (only lanes 4..7)
        0xE2823001,  # add r3, r2, #1 (all lanes)
        0xE7F000F0,  # udf
    )
    for i, word in enumerate(program):
        dut.code_we.value = 1
        dut.code_addr.value = 4*i
        dut.code_wdata.value = word
        await tick(dut)
    dut.code_we.value = 0
    for lane in range(8):
        for reg, value in ((0, lane), (2, 10)):
            dut.rf_we.value = 1
            dut.rf_lane.value = lane
            dut.rf_warp.value = 0
            dut.rf_reg.value = reg
            dut.rf_wdata.value = value
            await tick(dut)
    dut.rf_we.value = 0
    dut.rst.value = 0
    dut.start.value = 1
    dut.nwarps.value = 1
    await tick(dut)
    dut.start.value = 0
    saw_mov = saw_join = False
    for _ in range(130):
        await tick(dut)
        if int(dut.retire_valid.value) and int(dut.retire_mask.value):
            pc = int(dut.retire_pc.value)
            mask = int(dut.retire_mask.value)
            if pc == 8:
                assert mask == 0xF0
                saw_mov = True
            elif pc == 12:
                assert mask == 0xFF
                assert int(dut.retire_reg.value) == 3
                data = int(dut.retire_data.value)
                for lane in range(8):
                    expected = 11 if lane < 4 else 101
                    assert (data >> (32*lane)) & 0xffffffff == expected
                saw_join = True
                break
            else:
                assert False, f"unexpected write at PC {pc}"
    assert saw_mov and saw_join

@cocotb.test()
async def branch_with_link_writes_lr(dut):
    dut.rst.value = 1
    dut.start.value = 0
    dut.nwarps.value = 0
    dut.code_we.value = 0
    dut.code_addr.value = 0
    dut.code_wdata.value = 0
    dut.rf_we.value = 0
    dut.rf_lane.value = 0
    dut.rf_warp.value = 0
    dut.rf_reg.value = 0
    dut.rf_wdata.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    for addr, word in ((0, 0xEB000000), (4, 0xE3A02063),
                       (8, 0xE1A0200E), (12, 0xE7F000F0)):
        dut.code_we.value = 1
        dut.code_addr.value = addr
        dut.code_wdata.value = word
        await tick(dut)
    dut.code_we.value = 0
    dut.rst.value = 0
    dut.start.value = 1
    dut.nwarps.value = 1
    await tick(dut)
    dut.start.value = 0
    link_seen = move_seen = False
    for _ in range(100):
        await tick(dut)
        if int(dut.retire_valid.value) and int(dut.retire_mask.value):
            pc = int(dut.retire_pc.value)
            reg = int(dut.retire_reg.value)
            data = int(dut.retire_data.value)
            if pc == 0:
                assert reg == 14
                assert int(dut.retire_mask.value) == 255
                assert all((data >> (32*i)) & 0xffffffff == 4 for i in range(8))
                link_seen = True
            elif pc == 8:
                assert reg == 2
                assert all((data >> (32*i)) & 0xffffffff == 4 for i in range(8))
                move_seen = True
                break
            else:
                assert False, f"unexpected write at PC {pc}"
    assert link_seen and move_seen

@cocotb.test()
async def cp0_thread_id_is_private_per_lane(dut):
    dut.rst.value = 1
    dut.start.value = 0
    dut.nwarps.value = 0
    dut.code_we.value = 0
    dut.code_addr.value = 0
    dut.code_wdata.value = 0
    dut.rf_we.value = 0
    dut.rf_lane.value = 0
    dut.rf_warp.value = 0
    dut.rf_reg.value = 0
    dut.rf_wdata.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    for addr, word in ((0, 0xEE100010), (4, 0xE7F000F0)):
        dut.code_we.value = 1
        dut.code_addr.value = addr
        dut.code_wdata.value = word
        await tick(dut)
    dut.code_we.value = 0
    dut.rst.value = 0
    dut.start.value = 1
    dut.nwarps.value = 1
    await tick(dut)
    dut.start.value = 0
    for _ in range(80):
        await tick(dut)
        if int(dut.retire_valid.value) and int(dut.retire_mask.value):
            assert int(dut.retire_pc.value) == 0
            assert int(dut.retire_reg.value) == 0
            assert int(dut.retire_mask.value) == 255
            data = int(dut.retire_data.value)
            for lane in range(8):
                assert (data >> (32*lane)) & 0xffffffff == lane
            break
    else:
        assert False, "thread ID instruction did not retire"


@cocotb.test()
async def two_warps_store_then_load_through_conflicted_scratchpad(dut):
    dut.rst.value = 1
    dut.start.value = 0
    dut.nwarps.value = 0
    dut.code_we.value = 0
    dut.code_addr.value = 0
    dut.code_wdata.value = 0
    dut.rf_we.value = 0
    dut.rf_lane.value = 0
    dut.rf_warp.value = 0
    dut.rf_reg.value = 0
    dut.rf_wdata.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    for addr, word in ((0, 0xE5801000),   # STR r1, [r0]
                       (4, 0xE5902000),   # LDR r2, [r0]
                       (8, 0xE7F000F0)):
        dut.code_we.value = 1
        dut.code_addr.value = addr
        dut.code_wdata.value = word
        await tick(dut)
    dut.code_we.value = 0
    for warp in range(2):
        for lane in range(8):
            for reg, value in ((0, 0x10000000 + 64 * (8 * warp + lane)),
                               (1, 0x70000000 + 8 * warp + lane)):
                dut.rf_we.value = 1
                dut.rf_lane.value = lane
                dut.rf_warp.value = warp
                dut.rf_reg.value = reg
                dut.rf_wdata.value = value
                await tick(dut)
    dut.rf_we.value = 0
    dut.rst.value = 0
    dut.start.value = 1
    dut.nwarps.value = 2
    await tick(dut)
    dut.start.value = 0
    seen = set()
    for _ in range(500):
        await tick(dut)
        if int(dut.retire_valid.value) and int(dut.retire_mask.value):
            assert int(dut.retire_pc.value) == 4
            assert int(dut.retire_reg.value) == 2
            assert int(dut.retire_mask.value) == 0xFF
            warp = int(dut.retire_warp.value)
            assert warp in (0, 1) and warp not in seen
            data = int(dut.retire_data.value)
            for lane in range(8):
                assert (data >> (32 * lane)) & 0xFFFFFFFF == 0x70000000 + 8 * warp + lane
            seen.add(warp)
            if len(seen) == 2:
                break
    assert seen == {0, 1}


@cocotb.test()
async def conditional_store_only_changes_passing_lanes(dut):
    dut.rst.value = 1
    dut.start.value = 0
    dut.nwarps.value = 0
    dut.code_we.value = 0
    dut.code_addr.value = 0
    dut.code_wdata.value = 0
    dut.rf_we.value = 0
    dut.rf_lane.value = 0
    dut.rf_warp.value = 0
    dut.rf_reg.value = 0
    dut.rf_wdata.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    program = (
        0xE5803000,  # STR r3, [r0] -- initialize every word to zero
        0xE3540000,  # CMP r4, #0
        0x05801000,  # STREQ r1, [r0]
        0xE5902000,  # LDR r2, [r0]
        0xE7F000F0,
    )
    for index, word in enumerate(program):
        dut.code_we.value = 1
        dut.code_addr.value = 4 * index
        dut.code_wdata.value = word
        await tick(dut)
    dut.code_we.value = 0
    for lane in range(8):
        for reg, value in ((0, 0x10001000 + 64 * lane),
                           (1, 0xAB000000 + lane),
                           (3, 0), (4, 0 if lane & 1 else 1)):
            dut.rf_we.value = 1
            dut.rf_lane.value = lane
            dut.rf_warp.value = 0
            dut.rf_reg.value = reg
            dut.rf_wdata.value = value
            await tick(dut)
    dut.rf_we.value = 0
    dut.rst.value = 0
    dut.start.value = 1
    dut.nwarps.value = 1
    await tick(dut)
    dut.start.value = 0
    for _ in range(400):
        await tick(dut)
        if int(dut.retire_valid.value) and int(dut.retire_mask.value):
            if int(dut.retire_pc.value) != 12:
                continue
            assert int(dut.retire_reg.value) == 2
            assert int(dut.retire_mask.value) == 0xFF
            data = int(dut.retire_data.value)
            for lane in range(8):
                expected = 0xAB000000 + lane if lane & 1 else 0
                assert (data >> (32 * lane)) & 0xFFFFFFFF == expected
            break
    else:
        assert False, "conditional memory program did not finish"


@cocotb.test()
async def signed_subword_loads_follow_compiled_arm_encodings(dut):
    dut.rst.value = 1
    dut.start.value = 0
    dut.nwarps.value = 0
    dut.code_we.value = 0
    dut.code_addr.value = 0
    dut.code_wdata.value = 0
    dut.rf_we.value = 0
    dut.rf_lane.value = 0
    dut.rf_warp.value = 0
    dut.rf_reg.value = 0
    dut.rf_wdata.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    program = (0xE5C01001, 0xE1D020D1, 0xE1C010B2,
               0xE1D030F2, 0xE7F000F0)
    for index, word in enumerate(program):
        dut.code_we.value = 1
        dut.code_addr.value = 4 * index
        dut.code_wdata.value = word
        await tick(dut)
    dut.code_we.value = 0
    for lane in range(8):
        for reg, value in ((0, 0x10002000 + 64 * lane),
                           (1, 0x8080 + lane)):
            dut.rf_we.value = 1
            dut.rf_lane.value = lane
            dut.rf_warp.value = 0
            dut.rf_reg.value = reg
            dut.rf_wdata.value = value
            await tick(dut)
    dut.rf_we.value = 0
    dut.rst.value = 0
    dut.start.value = 1
    dut.nwarps.value = 1
    await tick(dut)
    dut.start.value = 0
    seen = set()
    for _ in range(400):
        await tick(dut)
        if not int(dut.retire_valid.value) or not int(dut.retire_mask.value):
            continue
        pc = int(dut.retire_pc.value)
        if pc not in (4, 12):
            continue
        assert pc not in seen
        assert int(dut.retire_mask.value) == 0xFF
        assert int(dut.retire_reg.value) == (2 if pc == 4 else 3)
        data = int(dut.retire_data.value)
        for lane in range(8):
            expected = (0xFFFFFF80 + lane) if pc == 4 else (0xFFFF8080 + lane)
            assert (data >> (32 * lane)) & 0xFFFFFFFF == expected
        seen.add(pc)
        if len(seen) == 2:
            break
    assert seen == {4, 12}


@cocotb.test()
async def memory_fault_halts_warp_before_following_instruction(dut):
    dut.rst.value = 1
    dut.start.value = 0
    dut.nwarps.value = 0
    dut.code_we.value = 0
    dut.code_addr.value = 0
    dut.code_wdata.value = 0
    dut.rf_we.value = 0
    dut.rf_lane.value = 0
    dut.rf_warp.value = 0
    dut.rf_reg.value = 0
    dut.rf_wdata.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    for index, word in enumerate((0xE5902000, 0xE2823001, 0xE7F000F0)):
        dut.code_we.value = 1
        dut.code_addr.value = index * 4
        dut.code_wdata.value = word
        await tick(dut)
    dut.code_we.value = 0
    for lane in range(8):
        dut.rf_we.value = 1
        dut.rf_lane.value = lane
        dut.rf_warp.value = 0
        dut.rf_reg.value = 0
        dut.rf_wdata.value = 0x10000001 if lane == 0 else 0x10003000 + 64 * lane
        await tick(dut)
    dut.rf_we.value = 0
    dut.rst.value = 0
    dut.start.value = 1
    dut.nwarps.value = 1
    await tick(dut)
    dut.start.value = 0
    saw_load = False
    for _ in range(160):
        await tick(dut)
        if int(dut.retire_valid.value) and int(dut.retire_mask.value):
            assert int(dut.retire_pc.value) == 0
            assert int(dut.retire_mask.value) == 0xFE
            saw_load = True
    assert saw_load
    assert int(dut.halted.value) & 1


@cocotb.test()
async def conditional_exit_removes_only_selected_lanes(dut):
    dut.rst.value = 1
    dut.start.value = 0
    dut.nwarps.value = 0
    dut.code_we.value = 0
    dut.code_addr.value = 0
    dut.code_wdata.value = 0
    dut.rf_we.value = 0
    dut.rf_lane.value = 0
    dut.rf_warp.value = 0
    dut.rf_reg.value = 0
    dut.rf_wdata.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    program = (
        0xEE100010,  # MRC p0, thread ID -> r0
        0xE3500004,  # CMP r0, #4
        0xBE010010,  # MCRLT p0, EXIT
        0xE3A0202A,  # MOV r2, #42
        0xE7F000F0,
    )
    for index, word in enumerate(program):
        dut.code_we.value = 1
        dut.code_addr.value = 4 * index
        dut.code_wdata.value = word
        await tick(dut)
    dut.code_we.value = 0
    dut.rst.value = 0
    dut.start.value = 1
    dut.nwarps.value = 1
    await tick(dut)
    dut.start.value = 0
    saw_survivors = False
    for _ in range(160):
        await tick(dut)
        if int(dut.retire_valid.value) and int(dut.retire_pc.value) == 12:
            assert int(dut.retire_reg.value) == 2
            assert int(dut.retire_mask.value) == 0xF0
            saw_survivors = True
        if saw_survivors and int(dut.all_done.value):
            break
    assert saw_survivors
    assert int(dut.all_done.value)


@cocotb.test()
async def barrier_orders_cross_warp_store_and_load(dut):
    dut.rst.value = 1
    dut.start.value = 0
    dut.nwarps.value = 0
    dut.code_we.value = 0
    dut.code_addr.value = 0
    dut.code_wdata.value = 0
    dut.rf_we.value = 0
    dut.rf_lane.value = 0
    dut.rf_warp.value = 0
    dut.rf_reg.value = 0
    dut.rf_wdata.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    program = (
        0xEE124010,  # MRC p0 warp ID -> r4
        0xE3540000,  # CMP r4, #0
        0x05801000,  # STREQ r1, [r0] -- only warp zero
        0xEE020010,  # MCR p0 barrier
        0xE5902000,  # LDR r2, [r0]
        0xE7F000F0,
    )
    for index, word in enumerate(program):
        dut.code_we.value = 1
        dut.code_addr.value = 4 * index
        dut.code_wdata.value = word
        await tick(dut)
    dut.code_we.value = 0
    for warp in range(2):
        for lane in range(8):
            for reg, value in ((0, 0x10004000 + 64 * lane),
                               (1, 0xAA000000 + 8 * warp + lane)):
                dut.rf_we.value = 1
                dut.rf_lane.value = lane
                dut.rf_warp.value = warp
                dut.rf_reg.value = reg
                dut.rf_wdata.value = value
                await tick(dut)
    dut.rf_we.value = 0
    dut.rst.value = 0
    dut.start.value = 1
    dut.nwarps.value = 2
    await tick(dut)
    dut.start.value = 0
    seen = set()
    for _ in range(600):
        await tick(dut)
        if int(dut.retire_valid.value) and int(dut.retire_pc.value) == 16:
            warp = int(dut.retire_warp.value)
            assert warp not in seen
            assert int(dut.retire_mask.value) == 0xFF
            data = int(dut.retire_data.value)
            for lane in range(8):
                assert (data >> (32 * lane)) & 0xFFFFFFFF == 0xAA000000 + lane
            seen.add(warp)
            if len(seen) == 2:
                break
    assert seen == {0, 1}


@cocotb.test()
async def divergent_barrier_traps_the_warp(dut):
    dut.rst.value = 1
    dut.start.value = 0
    dut.nwarps.value = 0
    dut.code_we.value = 0
    dut.code_addr.value = 0
    dut.code_wdata.value = 0
    dut.rf_we.value = 0
    dut.rf_lane.value = 0
    dut.rf_warp.value = 0
    dut.rf_reg.value = 0
    dut.rf_wdata.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    program = (0xEE100010, 0xE3500004, 0xBE020010,
               0xE3A0202A, 0xE7F000F0)
    for index, word in enumerate(program):
        dut.code_we.value = 1
        dut.code_addr.value = 4 * index
        dut.code_wdata.value = word
        await tick(dut)
    dut.code_we.value = 0
    dut.rst.value = 0
    dut.start.value = 1
    dut.nwarps.value = 1
    await tick(dut)
    dut.start.value = 0
    for _ in range(120):
        await tick(dut)
        assert not (int(dut.retire_valid.value) and int(dut.retire_pc.value) == 12)
    assert int(dut.halted.value) & 1
    assert int(dut.all_done.value)


@cocotb.test()
async def conditional_thread_id_read_respects_each_lanes_flags(dut):
    dut.rst.value = 1
    dut.start.value = 0
    dut.nwarps.value = 0
    dut.code_we.value = 0
    dut.code_addr.value = 0
    dut.code_wdata.value = 0
    dut.rf_we.value = 0
    dut.rf_lane.value = 0
    dut.rf_warp.value = 0
    dut.rf_reg.value = 0
    dut.rf_wdata.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    for index, word in enumerate((0xE3500000,  # CMP r0, #0
                                  0x1E102010,  # MRCNE p0, thread ID -> r2
                                  0xE7F000F0)):
        dut.code_we.value = 1
        dut.code_addr.value = index * 4
        dut.code_wdata.value = word
        await tick(dut)
    dut.code_we.value = 0
    for lane in range(8):
        dut.rf_we.value = 1
        dut.rf_lane.value = lane
        dut.rf_warp.value = 0
        dut.rf_reg.value = 0
        dut.rf_wdata.value = lane & 1
        await tick(dut)
    dut.rf_we.value = 0
    dut.rst.value = 0
    dut.start.value = 1
    dut.nwarps.value = 1
    await tick(dut)
    dut.start.value = 0
    for _ in range(100):
        await tick(dut)
        if int(dut.retire_valid.value) and int(dut.retire_pc.value) == 4:
            assert int(dut.retire_mask.value) == 0xAA
            assert int(dut.retire_reg.value) == 2
            data = int(dut.retire_data.value)
            for lane in range(8):
                if lane & 1:
                    assert (data >> (32 * lane)) & 0xFFFFFFFF == lane
            break
    else:
        assert False, "conditional thread ID read did not retire"


@cocotb.test()
async def divergent_loop_rejoins_for_memory_exchange(dut):
    dut.rst.value = 1
    dut.start.value = 0
    dut.nwarps.value = 0
    dut.code_we.value = 0
    dut.code_addr.value = 0
    dut.code_wdata.value = 0
    dut.rf_we.value = 0
    dut.rf_lane.value = 0
    dut.rf_warp.value = 0
    dut.rf_reg.value = 0
    dut.rf_wdata.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    program = (0xEE100010, 0xE3A01000, 0xE2811001, 0xE2522001,
               0x1AFFFFFC, 0xE5831000, 0xE5934000, 0xE7F000F0)
    for index, word in enumerate(program):
        dut.code_we.value = 1
        dut.code_addr.value = 4 * index
        dut.code_wdata.value = word
        await tick(dut)
    dut.code_we.value = 0
    for lane in range(8):
        for reg, value in ((2, lane + 1), (3, 0x10005000 + 64 * lane)):
            dut.rf_we.value = 1
            dut.rf_lane.value = lane
            dut.rf_warp.value = 0
            dut.rf_reg.value = reg
            dut.rf_wdata.value = value
            await tick(dut)
    dut.rf_we.value = 0
    dut.rst.value = 0
    dut.start.value = 1
    dut.nwarps.value = 1
    await tick(dut)
    dut.start.value = 0
    saw_load = False
    for _ in range(500):
        await tick(dut)
        if int(dut.retire_valid.value) and int(dut.retire_pc.value) == 24:
            assert int(dut.retire_reg.value) == 4
            assert int(dut.retire_mask.value) == 0xFF
            data = int(dut.retire_data.value)
            for lane in range(8):
                assert (data >> (32 * lane)) & 0xFFFFFFFF == lane + 1
            saw_load = True
            break
    assert saw_load


@cocotb.test()
async def host_loads_code_and_scratchpad_before_kernel_launch(dut):
    dut.rst.value = 1
    dut.start.value = 0
    dut.nwarps.value = 0
    dut.code_we.value = 0
    dut.code_addr.value = 0
    dut.code_wdata.value = 0
    dut.host_sp_we.value = 0
    dut.host_sp_addr.value = 0
    dut.host_sp_wdata.value = 0
    dut.rf_we.value = 0
    dut.rf_lane.value = 0
    dut.rf_warp.value = 0
    dut.rf_reg.value = 0
    dut.rf_wdata.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    for addr, word in ((0, 0xE5902000), (4, 0xE7F000F0)):
        dut.code_we.value = 1
        dut.code_addr.value = addr
        dut.code_wdata.value = word
        await tick(dut)
    dut.code_we.value = 0
    dut.code_addr.value = 0
    await tick(dut)
    assert int(dut.code_rdata.value) == 0xE5902000
    for lane in range(8):
        offset = 0x6000 + 64 * lane
        value = 0xC0000000 + lane
        dut.host_sp_we.value = 1
        dut.host_sp_addr.value = offset
        dut.host_sp_wdata.value = value
        await tick(dut)
        dut.host_sp_we.value = 0
        dut.host_sp_addr.value = offset
        await tick(dut)
        assert int(dut.host_sp_rdata.value) == value
        dut.rf_we.value = 1
        dut.rf_lane.value = lane
        dut.rf_warp.value = 0
        dut.rf_reg.value = 0
        dut.rf_wdata.value = 0x10000000 + offset
        await tick(dut)
    dut.rf_we.value = 0
    dut.rst.value = 0
    dut.start.value = 1
    dut.nwarps.value = 1
    await tick(dut)
    dut.start.value = 0
    for _ in range(180):
        await tick(dut)
        if int(dut.retire_valid.value) and int(dut.retire_mask.value):
            assert int(dut.retire_pc.value) == 0
            assert int(dut.retire_reg.value) == 2
            assert int(dut.retire_mask.value) == 0xFF
            data = int(dut.retire_data.value)
            for lane in range(8):
                assert (data >> (32 * lane)) & 0xFFFFFFFF == 0xC0000000 + lane
            break
    else:
        assert False, "host-loaded scratchpad data did not reach lanes"
