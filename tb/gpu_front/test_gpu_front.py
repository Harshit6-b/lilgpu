import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer


async def tick(dut):
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")


@cocotb.test()
async def one_shared_fetch_stream(dut):
    dut.rst.value = 1
    dut.start.value = 0
    dut.start_pc.value = 0
    dut.nwarps.value = 0
    dut.warp_enabled.value = 1
    dut.host_we.value = 0
    dut.host_addr.value = 0
    dut.host_wdata.value = 0
    dut.literal_addr.value = 0
    for name in ("d_we", "b_we", "w_we", "hold_set", "release_hold"):
        getattr(dut, name).value = 0
    for name in ("d_warp", "b_warp", "w_warp", "exit_warp", "hold_warp", "release_warp"):
        getattr(dut, name).value = 0
    for name in ("d_mask", "d_pc4", "b_mask", "b_target", "w_mask", "w_pc", "exit_mask"):
        getattr(dut, name).value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    words = [0xE3A00011, 0xE3A00022, 0xE3A00033]
    for i, word in enumerate(words):
        dut.host_addr.value = 4*i
        dut.host_wdata.value = word
        dut.host_we.value = 1
        await tick(dut)
    dut.host_we.value = 0
    dut.rst.value = 0
    dut.start.value = 1
    dut.start_pc.value = 0
    dut.nwarps.value = 1
    await tick(dut)
    dut.start.value = 0
    seen = []
    for _ in range(55):
        dut.d_we.value = 0
        if int(dut.fd_valid.value):
            assert int(dut.fd_warp.value) == 0
            assert int(dut.fd_mask.value) == 255
            pc = int(dut.fd_pc.value)
            assert int(dut.fd_ins.value) == words[pc//4]
            seen.append(pc)
            if len(seen) < 3:
                dut.d_we.value = 1
                dut.d_warp.value = 0
                dut.d_mask.value = 255
                dut.d_pc4.value = pc + 4
            else:
                break
        await tick(dut)
    assert seen == [0, 4, 8]
