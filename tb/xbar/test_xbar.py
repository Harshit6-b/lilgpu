import random
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer


def pack(vals, bits):
    return sum(v << (i * bits) for i, v in enumerate(vals))


@cocotb.test()
async def arbitration_and_return(dut):
    rng = random.Random(4416)
    dut.req.value = 0
    dut.we.value = 0
    dut.addr.value = 0
    dut.wdata.value = 0
    dut.bank_rdata.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    for _ in range(3000):
        requests = rng.getrandbits(16)
        addrs = [rng.randrange(0, 0x60000, 4) for _ in range(16)]
        if rng.randrange(2):
            bank = rng.randrange(16)
            word = rng.randrange(6144)
            for lane in range(8):
                addrs[lane] = word * 64 + bank * 4
        writes = [rng.randrange(16) if rng.randrange(4) == 0 else 0 for _ in range(16)]
        data = [rng.getrandbits(32) for _ in range(16)]
        replies = [rng.getrandbits(32) for _ in range(16)]
        dut.req.value = requests
        dut.addr.value = pack(addrs, 19)
        dut.we.value = pack(writes, 4)
        dut.wdata.value = pack(data, 32)
        dut.bank_rdata.value = pack(replies, 32)
        await Timer(1, unit="ns")
        served = 0
        rows = [0] * 16
        enables = [0] * 16
        payloads = [0] * 16
        for bank in range(16):
            contenders = [i for i in range(16) if requests & (1 << i) and (addrs[i] >> 2) % 16 == bank]
            if contenders:
                first = contenders[0]
                served |= 1 << first
                rows[bank] = addrs[first] >> 6
                enables[bank] = writes[first]
                payloads[bank] = data[first]
        assert int(dut.served.value) == served
        assert int(dut.bank_row.value) == pack(rows, 13)
        assert int(dut.bank_we.value) == pack(enables, 4)
        assert int(dut.bank_wdata.value) == pack(payloads, 32)
        await RisingEdge(dut.clk)
        await Timer(1, unit="ns")
        expected = pack([replies[(addrs[i] >> 2) % 16] if served & (1 << i) else 0 for i in range(16)], 32)
        assert int(dut.rdata.value) == expected
