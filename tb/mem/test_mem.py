import random
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer


@cocotb.test()
async def random_byte_half_word(dut):
    rng = random.Random(987)
    ref = bytearray(0x1000)
    dut.a_addr.value = 0
    dut.b_addr.value = 0
    dut.b_we.value = 0
    dut.b_wdata.value = 0
    dut.size.value = 2
    dut.signed_ld.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    for _ in range(500):
        size = rng.choice((1, 2, 4))
        addr = rng.randrange(0x100, 0x800 - size) & ~(size - 1)
        word_addr = addr & ~3
        dut.b_addr.value = addr
        dut.size.value = {1: 0, 2: 1, 4: 2}[size]
        dut.signed_ld.value = rng.randrange(2)
        old_word = int.from_bytes(ref[word_addr:word_addr + 4], "little")
        if rng.randrange(2):
            dut.a_addr.value = 0  # avoid undefined cross-port read/write collision
            value = rng.getrandbits(size * 8)
            dut.b_we.value = ((1 << size) - 1) << (addr & 3)
            dut.b_wdata.value = sum(((value >> (8 * i)) & 255) << (8 * ((addr & 3) + i)) for i in range(size))
            ref[addr:addr + size] = value.to_bytes(size, "little")
        else:
            dut.a_addr.value = word_addr
            dut.b_we.value = 0
        await RisingEdge(dut.clk)
        await Timer(1, unit="ns")
        assert int(dut.a_rdata.value) == (0 if int(dut.b_we.value) else old_word)
        # The B port is read-first on writes, so check alignment on load turns.
        if int(dut.b_we.value) == 0:
            raw = int.from_bytes(ref[addr:addr + size], "little")
            if int(dut.signed_ld.value) and size < 4 and raw & (1 << (size * 8 - 1)):
                raw -= 1 << (size * 8)
            assert int(dut.value.value) == raw & 0xffffffff
