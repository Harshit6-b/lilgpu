import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer


def pack(values):
    return sum((v & 0xFFFFFFFF) << (32 * i) for i, v in enumerate(values))


def lowest(pcs, done, warp):
    live = [i for i in range(8) if not done[warp][i]]
    if not live:
        return 0, 0
    minimum = min(pcs[warp][i] for i in live)
    mask = sum(1 << i for i in live if pcs[warp][i] == minimum)
    return minimum, mask


@cocotb.test()
async def lowest_pc_first_with_divergence(dut):
    rng = random.Random(1148)
    dut.rst.value = 1
    dut.start.value = 0
    dut.start_pc.value = 0
    dut.nwarps.value = 0
    dut.rwarp.value = 0
    for name in ("d_we", "b_we", "w_we", "hold_set", "release_hold"):
        getattr(dut, name).value = 0
    for name in ("d_warp", "b_warp", "w_warp", "exit_warp", "hold_warp", "release_warp"):
        getattr(dut, name).value = 0
    for name in ("d_mask", "b_mask", "w_mask", "exit_mask", "d_pc4", "b_target", "w_pc"):
        getattr(dut, name).value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    dut.rst.value = 0
    dut.start.value = 1
    dut.start_pc.value = 0x100
    dut.nwarps.value = 3
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    dut.start.value = 0
    pcs = [[0x100] * 8 for _ in range(8)]
    done = [[w >= 3] * 8 for w in range(8)]
    ready = [1] * 8
    # Stage B exposes the previous stage A snapshot.
    snap_pc, snap_mask, snap_warp = 0, 0, 0
    mid_pc, mid_mask, mid_warp = 0, 0, 0
    pending_pc, pending_mask, pending_warp = lowest(pcs, done, 0)[0], 255, 0

    for _ in range(10000):
        warp = rng.randrange(8)
        dut.rwarp.value = warp
        await Timer(1, unit="ns")
        # Outputs still describe the warp sampled at the previous edge.
        assert int(dut.pc.value) == snap_pc
        assert int(dut.active.value) == snap_mask
        assert int(dut.pc_warp.value) == snap_warp
        assert int(dut.warp_live.value) == sum(
            (any(not d for d in done[w])) << w for w in range(8)
        )
        assert int(dut.pc_ready.value) == sum(v << w for w, v in enumerate(ready))

        # Exercise three writers, with overlap to check W > branch > D priority.
        # Three pipeline stages target distinct warps in a legal cycle.
        dw, bw, ww = rng.sample(range(8), 3)
        dm, bm, wm = (rng.randrange(256) for _ in range(3))
        de, be, we = (rng.randrange(2) for _ in range(3))
        dpc = rng.randrange(0, 0x4000, 4)
        bt = [rng.randrange(0, 0x4000, 4) for _ in range(8)]
        wt = [rng.randrange(0, 0x4000, 4) for _ in range(8)]
        ew = rng.randrange(3)
        em = rng.randrange(256) if rng.randrange(15) == 0 else 0
        hs, hr = rng.randrange(60) == 0, rng.randrange(60) == 0
        hw, rw = rng.randrange(8), rng.randrange(8)
        dut.d_we.value, dut.d_warp.value, dut.d_mask.value, dut.d_pc4.value = de, dw, dm, dpc
        dut.b_we.value, dut.b_warp.value, dut.b_mask.value, dut.b_target.value = be, bw, bm, pack(bt)
        dut.w_we.value, dut.w_warp.value, dut.w_mask.value, dut.w_pc.value = we, ww, wm, pack(wt)
        dut.exit_warp.value, dut.exit_mask.value = ew, em
        dut.hold_set.value, dut.hold_warp.value = hs, hw
        dut.release_hold.value, dut.release_warp.value = hr, rw
        # Stage C commits the prior stage B result; stage A captures the
        # current PC state before this edge's writes take effect.
        next_pc, next_mask = lowest(pcs, done, warp)
        await RisingEdge(dut.clk)
        await Timer(1, unit="ns")
        snap_pc, snap_mask, snap_warp = mid_pc, mid_mask, mid_warp
        mid_pc, mid_mask, mid_warp = pending_pc, pending_mask, pending_warp
        pending_pc, pending_mask, pending_warp = next_pc, next_mask, warp
        if hr:
            ready[rw] = 1
        if hs:
            ready[hw] = 0
        for w in range(8):
            for lane in range(8):
                bit = 1 << lane
                if w == ew and em & bit:
                    done[w][lane] = True
                if we and w == ww and wm & bit:
                    pcs[w][lane] = wt[lane]
                elif be and w == bw and bm & bit:
                    pcs[w][lane] = bt[lane]
                elif de and w == dw and dm & bit:
                    pcs[w][lane] = dpc
