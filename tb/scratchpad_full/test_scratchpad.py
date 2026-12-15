import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer

BASE = 0x10000000


def pack(xs, n):
    return sum(x << (i*n) for i, x in enumerate(xs))


async def cycle(dut):
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")


async def lane_access(dut):
    for _ in range(4):
        await cycle(dut)


@cocotb.test()
async def banks_conflicts_and_wide_port(dut):
    dut.req.value = 0
    dut.addr.value = 0
    dut.size.value = 0
    dut.we.value = 0
    dut.wdata.value = 0
    dut.b_row.value = 0
    dut.b_we.value = 0
    dut.b_wdata.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    # Sixteen separate banks write in one cycle.
    addresses = [BASE + 4*i for i in range(16)]
    values = [0x12340000 + i for i in range(16)]
    dut.req.value = 0xffff
    dut.addr.value = pack(addresses, 32)
    dut.size.value = pack([2]*16, 2)
    dut.we.value = pack([15]*16, 4)
    dut.wdata.value = pack(values, 32)
    await lane_access(dut)
    assert int(dut.served.value) == 0xffff
    dut.we.value = 0
    await lane_access(dut)
    assert int(dut.rdata.value) == pack(values, 32)
    # Same-bank different-word requests serve only the lowest lane.
    addresses[1] = BASE + 64
    dut.addr.value = pack(addresses, 32)
    await lane_access(dut)
    assert not (int(dut.served.value) & 2)
    # Same-word loads arbitrate; the second lane must replay.
    addresses[1] = addresses[0]
    dut.addr.value = pack(addresses, 32)
    await lane_access(dut)
    assert int(dut.served.value) & 3 == 1
    assert int(dut.rdata.value) & 0xffffffff == values[0]
    assert (int(dut.rdata.value) >> 32) & 0xffffffff == 0
    # Wide port reads the same row across all banks.
    dut.req.value = 0
    dut.b_row.value = 0
    await cycle(dut)
    assert int(dut.b_rdata.value) == pack(values, 32)
    # Range and alignment faults are reported without serving the request.
    addresses[0] = BASE + 1
    addresses[1] = BASE + 0x60000
    dut.req.value = 3
    dut.addr.value = pack(addresses, 32)
    await lane_access(dut)
    assert int(dut.fault.value) & 3 == 3
    assert int(dut.served.value) & 3 == 0

@cocotb.test()
async def random_conflicts_against_bytearray(dut):
    import random
    rng = random.Random(4417)
    mem = bytearray(0x60000)
    known = set()
    dut.req.value = 0
    dut.addr.value = 0
    dut.size.value = 0
    dut.we.value = 0
    dut.wdata.value = 0
    dut.b_row.value = 0
    dut.b_we.value = 0
    dut.b_wdata.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    for _ in range(3000):
        req = rng.getrandbits(16)
        addresses, sizes, enables, data = [], [], [], []
        for lane in range(16):
            size = rng.randrange(3)
            base = rng.randrange(0, 0x60000 - 4, 4)
            lo = rng.randrange(4) if size == 0 else (rng.randrange(2) * 2 if size == 1 else 0)
            address = base + lo
            store = rng.randrange(3) == 0
            value = rng.getrandbits(32)
            mask = ((1 << (1 << size)) - 1) << lo if store else 0
            payload = value if size == 2 else (value & 0xffff) * 0x00010001 if size == 1 else (value & 255) * 0x01010101
            addresses.append(address)
            sizes.append(size)
            enables.append(mask)
            data.append(payload)
        # Force collisions often, while retaining valid alignment.
        if rng.randrange(2):
            bank = rng.randrange(16)
            for lane in range(8):
                addresses[lane] = (rng.randrange(6144) * 64 + bank * 4)
                sizes[lane] = 2
                enables[lane] = 15 if rng.randrange(3) == 0 else 0
        dut.req.value = req
        dut.addr.value = pack([BASE + x for x in addresses], 32)
        dut.size.value = pack(sizes, 2)
        dut.we.value = pack(enables, 4)
        dut.wdata.value = pack(data, 32)
        expected_served = 0
        used = set()
        expected_reads = {}
        for lane in range(16):
            if not req & (1 << lane):
                continue
            bank = (addresses[lane] >> 2) & 15
            if bank in used:
                continue
            used.add(bank)
            expected_served |= 1 << lane
            word = addresses[lane] & ~3
            if enables[lane] == 0 and word in known:
                expected_reads[lane] = int.from_bytes(mem[word:word+4], "little")
            if enables[lane]:
                known.add(word)
                for byte in range(4):
                    if enables[lane] & (1 << byte):
                        mem[word+byte] = (data[lane] >> (8*byte)) & 255
        await lane_access(dut)
        assert int(dut.fault.value) == 0
        assert int(dut.served.value) == expected_served
        got = int(dut.rdata.value)
        for lane, expected in expected_reads.items():
            assert (got >> (32*lane)) & 0xffffffff == expected
