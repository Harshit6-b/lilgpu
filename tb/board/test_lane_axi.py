"""Board-facing AXI Lite loader smoke test, with a real compiled ARM program."""
from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge, Timer

from arm_program import run_program

ROOT = Path(__file__).parents[2]


async def tick(dut):
    await RisingEdge(dut.s_axi_aclk)
    await Timer(1, unit="ns")


async def write(dut, addr, value):
    dut.s_axi_awaddr.value = addr
    dut.s_axi_wdata.value = value
    dut.s_axi_wstrb.value = 15
    dut.s_axi_awvalid.value = 1
    dut.s_axi_wvalid.value = 1
    aw_done = w_done = False
    for _ in range(20):
        await FallingEdge(dut.s_axi_aclk)
        await Timer(1, unit="ns")
        aw_take = not aw_done and int(dut.s_axi_awready.value)
        w_take = not w_done and int(dut.s_axi_wready.value)
        await tick(dut)
        if aw_take:
            dut.s_axi_awvalid.value = 0
            aw_done = True
        if w_take:
            dut.s_axi_wvalid.value = 0
            w_done = True
        if aw_done and w_done:
            break
    assert aw_done and w_done, "AXI write address/data handshake timed out"
    for _ in range(20):
        await FallingEdge(dut.s_axi_aclk)
        await Timer(1, unit="ns")
        if int(dut.s_axi_bvalid.value):
            resp = int(dut.s_axi_bresp.value)
            await tick(dut)
            assert resp == 0, f"AXI write {addr:#x} returned {resp}"
            return
    raise AssertionError("AXI write response timed out")


async def read(dut, addr):
    dut.s_axi_araddr.value = addr
    dut.s_axi_arvalid.value = 1
    for _ in range(20):
        await FallingEdge(dut.s_axi_aclk)
        await Timer(1, unit="ns")
        take = int(dut.s_axi_arready.value)
        await tick(dut)
        if take:
            dut.s_axi_arvalid.value = 0
            break
    else:
        raise AssertionError("AXI read address handshake timed out")
    for _ in range(20):
        await FallingEdge(dut.s_axi_aclk)
        await Timer(1, unit="ns")
        if int(dut.s_axi_rvalid.value):
            data = int(dut.s_axi_rdata.value)
            resp = int(dut.s_axi_rresp.value)
            await tick(dut)
            assert resp == 0, f"AXI read {addr:#x} returned {resp}"
            return data
    raise AssertionError("AXI read response timed out")


@cocotb.test()
async def host_loads_and_runs_t01(dut):
    dut.s_axi_aresetn.value = 0
    dut.s_axi_awvalid.value = 0
    dut.s_axi_wvalid.value = 0
    dut.s_axi_bready.value = 1
    dut.s_axi_arvalid.value = 0
    dut.s_axi_rready.value = 1
    dut.s_axi_awaddr.value = 0
    dut.s_axi_wdata.value = 0
    dut.s_axi_wstrb.value = 15
    dut.s_axi_araddr.value = 0
    cocotb.start_soon(Clock(dut.s_axi_aclk, 10, unit="ns").start())
    for _ in range(4):
        await tick(dut)
    dut.s_axi_aresetn.value = 1
    assert await read(dut, 0) == 0x4C475055

    program = (ROOT / "sw/lane_tests/t01_add.bin").read_bytes()
    program += bytes((-len(program)) % 4)
    for offset in range(0, len(program), 4):
        await write(dut, 0x10000 + offset,
                    int.from_bytes(program[offset:offset + 4], "little"))
    assert await read(dut, 0x10000) == int.from_bytes(program[:4], "little")

    await write(dut, 0, 1)  # GO
    for _ in range(1000):
        status = await read(dut, 4)
        if status & 2:
            break
    else:
        raise AssertionError("compiled program did not halt")
    assert not status & 4, "lane trapped"
    reference = run_program(ROOT / "sw/lane_tests/t01_add.bin")
    assert await read(dut, 0x10000 + 0x3000) == reference["result"]

    # The same bitstream must accept assembly and C FP32 programs at runtime.
    for name in ("t07_fp", "t09_fp_c"):
        await write(dut, 0, 2)  # STOP/reset before rewriting program RAM
        program = (ROOT / f"sw/lane_tests/{name}.bin").read_bytes()
        program += bytes((-len(program)) % 4)
        for offset in range(0, len(program), 4):
            await write(dut, 0x10000 + offset,
                        int.from_bytes(program[offset:offset + 4], "little"))
        await write(dut, 0x10000 + 0x3000, 0)
        await write(dut, 0, 1)
        for _ in range(1000):
            status = await read(dut, 4)
            if status & 2:
                break
        else:
            raise AssertionError(f"{name} did not halt")
        assert not status & 4, f"{name} trapped"
        reference = run_program(ROOT / f"sw/lane_tests/{name}.bin", enable_vfp=True)
        assert await read(dut, 0x10000 + 0x3000) == reference["result"] == 0x40500000
