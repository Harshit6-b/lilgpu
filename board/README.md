# ZC702 lane smoke build

This is the first board path for the Step 2 integer lane. The Cortex-A9 loads a compiled ARM test into the lane's 16 KB BRAM through GP0, starts the lane, and checks that it stores `42` at address `0x3000`. It uses a 100 MHz shared PL/AXI clock. The same program image is loaded at runtime, so changing the test does not require changing the RTL bitstream.

From the LiLGPU root:

```sh
make -C sw/lane_tests PROGRAM=t01_add
make -C sw/lane_tests PROGRAM=t07_fp
make -C sw/lane_tests PROGRAM=t09_fp_c
python3 board/make_image.py
make -C tb/board sim
vivado -mode batch -source board/build_hw.tcl -tclargs all
vitis -s board/build_sw.py
xsdb board/run_board.tcl
```

The A9 prints three PASS lines on UART at 115200 baud, one for the integer test and one for each FP32 test. See [the GUI test guide](GUI_TEST.md) for the expected output. The build produces `board/lilgpu_lane.xsa`, the bitstream under `board/vivado/lilgpu_lane.runs/impl_1/`, and `board/vitis/lilgpu_smoke/build/lilgpu_smoke.elf`.

The 13 December 2026 full-board route reports setup slack **+0.266 ns** and hold slack **+0.016 ns** at 100 MHz, with zero failing endpoints. It uses 2,909 LUTs, 4 RAMB36 and 4 DSP48E1. The XSA and A9 ELF built successfully. The physical board test remains pending because no ZC702 is connected to this machine.

GP0 base address: `0x43C00000`.

| Offset | Read | Write |
| --- | --- | --- |
| `0x00000` | ID `0x4C475055` | `1` starts, `2` stops/resets |
| `0x00004` | status: running bit 0, done bit 1, trap bit 2 | — |
| `0x00008` | trap PC | — |
| `0x0000C` | trap instruction | — |
| `0x00010` | last retired PC | — |
| `0x00014` | last retired register value | — |
| `0x10000`–`0x13FFF` | 16 KB lane memory | word writes while stopped |

The host can read or write memory only while the lane is stopped or halted. AXI writes outside the defined addresses return `SLVERR`. The memory window is the first runtime loader interface; it does not provide DDR or the larger scratchpad needed by Decide.
