import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer

BASE = 0x10000000


async def tick(dut):
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")


def pack(values, width):
    return sum(int(value) << (width * lane) for lane, value in enumerate(values))


async def transaction(dut, mask, addresses, sizes, stores, values, signed=0):
    assert not int(dut.busy.value)
    dut.lane_mask.value = mask
    dut.addr.value = pack(addresses, 32)
    dut.size.value = pack(sizes, 2)
    dut.store.value = stores
    dut.wdata.value = pack(values, 32)
    dut.signed_load.value = signed
    dut.start.value = 1
    await tick(dut)
    dut.start.value = 0
    grants = [0] * 16
    for cycles in range(120):
        if int(dut.busy.value) and int(dut.wait_cycles.value) == 0:
            served = int(dut.u_scratchpad.served.value)
            for lane in range(16):
                grants[lane] += (served >> lane) & 1
        await tick(dut)
        if int(dut.done.value):
            assert all(count == 1 for lane, count in enumerate(grants)
                       if mask & (1 << lane) and not int(dut.fault_mask.value) & (1 << lane))
            assert all(count == 0 for lane, count in enumerate(grants)
                       if not mask & (1 << lane) or int(dut.fault_mask.value) & (1 << lane))
            return cycles + 1
    assert False, "memory transaction did not complete"


@cocotb.test()
async def bank_conflicts_replay_each_lane_once(dut):
    dut.rst.value = 1
    dut.start.value = 0
    dut.lane_mask.value = 0
    dut.addr.value = 0
    dut.size.value = 0
    dut.signed_load.value = 0
    dut.store.value = 0
    dut.wdata.value = 0
    dut.b_row.value = 0
    dut.b_we.value = 0
    dut.b_wdata.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await tick(dut)
    dut.rst.value = 0

    # Every address maps to bank zero, so sixteen arbitration turns are needed.
    addresses = [BASE + 64 * lane for lane in range(16)]
    values = [0xA5000000 | lane for lane in range(16)]
    cycles = await transaction(dut, 0xFFFF, addresses, [2] * 16, 0xFFFF, values)
    assert cycles >= 16 * 4
    assert int(dut.served_mask.value) == 0xFFFF
    assert int(dut.fault_mask.value) == 0

    await transaction(dut, 0xFFFF, addresses, [2] * 16, 0, [0] * 16)
    assert int(dut.served_mask.value) == 0xFFFF
    assert int(dut.fault_mask.value) == 0
    assert int(dut.rdata.value) == pack(values, 32)

    # A signed byte and a signed halfword use different banks in one turn.
    addresses = [BASE + 1, BASE + 6] + [0] * 14
    sizes = [0, 1] + [2] * 14
    values = [0x80, 0x8001] + [0] * 14
    await transaction(dut, 3, addresses, sizes, 3, values)
    await transaction(dut, 3, addresses, sizes, 0, [0] * 16, signed=3)
    result = int(dut.rdata.value)
    assert result & 0xFFFFFFFF == 0xFFFFFF80
    assert (result >> 32) & 0xFFFFFFFF == 0xFFFF8001

    # A misaligned halfword faults without blocking a legal lane.
    addresses = [BASE + 3, BASE + 8] + [0] * 14
    await transaction(dut, 3, addresses, [1, 2] + [2] * 14, 0, [0] * 16)
    assert int(dut.fault_mask.value) == 1
    assert int(dut.served_mask.value) == 2

    # Same-word stores must commit in lane priority order, once per lane.
    addresses = [BASE + 0x400] * 4 + [0] * 12
    await transaction(dut, 15, addresses, [2] * 16, 15,
                      [0x12340000 + lane for lane in range(4)] + [0] * 12)
    await transaction(dut, 1, addresses, [2] * 16, 0, [0] * 16)
    assert int(dut.rdata.value) & 0xFFFFFFFF == 0x12340003
