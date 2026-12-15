# Test the FP32 lane on the ZC702 in Vivado and Vitis

This test programs the current **single programmable lane**. It runs an integer program, a VFP assembly program, and an FP32 program compiled from C through the same AXI loader. It is a hardware bring-up test, not a Decide or Qwen GPU run.

## Files to use

Generate the Vivado project, Vitis workspace, and matching board artifacts using the [board smoke build](README.md).

- Vivado project: `board/vivado/lilgpu_lane.xpr`
- FPGA bitstream: `board/vivado/lilgpu_lane.runs/impl_1/lilgpu_system_wrapper.bit`
- Vitis workspace: `board/vitis`
- Hardware platform: `board/lilgpu_lane.xsa`
- A9 application ELF: `board/vitis/lilgpu_smoke/build/lilgpu_smoke.elf`

The bitstream, XSA, and ELF must all come from the **same completed build**. The current routed build reports **+0.104 ns setup** and **+0.022 ns hold** slack; confirm these in Vivado before programming. The project targets the ZC702 XC7Z020 at a 100 MHz PL clock. No physical board result has been recorded yet.

## Vivado GUI

1. Open `board/vivado/lilgpu_lane.xpr` in Vivado.
2. In **Flow Navigator → Implementation → Open Implemented Design**, open **Reports → Timing Summary**. Confirm no failing setup or hold endpoints.
3. Open **Hardware Manager**, choose **Open Target → Auto Connect**, and select the XC7Z020 device.
4. Choose **Program Device** and select `board/vivado/lilgpu_lane.runs/impl_1/lilgpu_system_wrapper.bit`.

## Vitis GUI

1. Open the `board/vitis` workspace in Vitis Unified IDE. Confirm the `arm_platform` platform and `lilgpu_smoke` application are present; their hardware design must point to `board/lilgpu_lane.xsa`.
2. If the workspace has not been built after the latest bitstream, rebuild the platform and application in Vitis. The application source is `board/sw/main.c`; it includes generated `t01_image.h`, `t07_image.h`, and `t09_image.h`.
3. Open a serial terminal on the ZC702 UART at **115200 baud, 8 data bits, no parity, 1 stop bit**.
4. Run `lilgpu_smoke` on `ps7_cortexa9_0` using a hardware launch configuration. Initialize the processing system from the platform before launching the ELF if Vitis prompts for it.

Expected UART lines:

```text
LiLGPU integer PASS: 17 + 25 = 42
LiLGPU FP32 PASS: 1.5 * 2.0 + 0.25 = 3.25
LiLGPU C FP32 PASS: same result from C source
```

The application loads each program through the same AXI Lite memory window, starts the lane, checks completion and compares the word at `0x43C13000`. The FP32 value there is `0x40500000` (3.25). If a line fails, record the reported status and result. Register `0x43C00008` holds the trap PC and `0x43C0000C` the trapped instruction.

Passing this GUI test proves the current lane works on the board. The shared multi-lane GPU, scratchpad, DDR DMA, matrix engine, runtime, Decide and Qwen remain later milestones.
