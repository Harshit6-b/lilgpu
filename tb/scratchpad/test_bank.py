import random
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer


@cocotb.test()
async def random_dual_port_bytes(dut):
    rng = random.Random(4104)
    model = bytearray(6144 * 4)
    touched = set()
    dut.a_we.value = dut.b_we.value = 0
    dut.a_row.value = dut.b_row.value = 0
    dut.a_wdata.value = dut.b_wdata.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    for step in range(3000):
        a = rng.randrange(6144)
        b = rng.randrange(6144)
        while b == a:
            b = rng.randrange(6144)
        aw = rng.randrange(16)
        bw = rng.randrange(16)
        ad = rng.getrandbits(32)
        bd = rng.getrandbits(32)
        dut.a_row.value, dut.b_row.value = a, b
        dut.a_we.value, dut.b_we.value = aw, bw
        dut.a_wdata.value, dut.b_wdata.value = ad, bd
        await RisingEdge(dut.clk)
        await Timer(1, unit="ns")
        # Read-during-write values are unspecified; check only untouched reads.
        if aw == 0 and a in touched:
            assert int(dut.a_rdata.value) == int.from_bytes(model[4*a:4*a+4], "little")
        if bw == 0 and b in touched:
            assert int(dut.b_rdata.value) == int.from_bytes(model[4*b:4*b+4], "little")
        for row, we, data in ((a, aw, ad), (b, bw, bd)):
            if we:
                touched.add(row)
                for lane in range(4):
                    if we & (1 << lane):
                        model[4*row+lane] = (data >> (8*lane)) & 255
    # Read every written row back through both ports.
    dut.a_we.value = dut.b_we.value = 0
    for row in touched:
        dut.a_row.value = dut.b_row.value = row
        await RisingEdge(dut.clk)
        await Timer(1, unit="ns")
        expected = int.from_bytes(model[4*row:4*row+4], "little")
        assert int(dut.a_rdata.value) == expected
        assert int(dut.b_rdata.value) == expected
