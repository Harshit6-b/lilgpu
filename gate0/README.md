# Native FP32 deployment gate

This gate measures one programmable FP32 fused multiply-add for the XC7Z020. It is the arithmetic block proposed for native floating-point lanes. It does not decode ARM VFP instructions, store FP registers, access model memory, or run Decide/Qwen.

Rebuild from the LiLGPU root:

```sh
vivado -mode batch -source gate0/build_fma.tcl
vivado -mode batch -source gate0/route_fma.tcl -tclargs 4.000
vivado -mode batch -source gate0/route_fma.tcl -tclargs 8.000
```

The Vivado 2025.2 Floating-Point Operator v7.1 is configured for single-precision FMA, an 8-cycle latency, nonblocking flow and an initiation interval of one. The synthesis report in `fma_util.txt` measures **2 DSP48E1, 627 LUTs and 580 slice registers** on `xc7z020clg484-1`. The first isolated 4 ns route in `fma_timing_routed.txt` **fails setup by 1.185 ns** at 208 endpoints; hold passes by 0.058 ns. The isolated 8 ns route in `fma_timing_8.000ns.txt` passes setup by **1.447 ns** and hold by **0.058 ns**, with zero failing endpoints. The parametrized route writes reports named `fma_timing_<period>ns.txt`. The isolated IP's input/output ports lack board timing constraints, so the result validates only internal register-to-register paths. These block numbers cannot be added to the existing integer lane or projected to eight lanes as proof of a complete FPGA fit.

The deployment sequence after this gate is: connect an FP register file and compiler-visible instruction subset; verify FP arithmetic against a reference; implement the shared GPU front end, scratchpad and DDR DMA; run generic tensor kernels and Decide in simulation; route the complete design; run Decide on the ZC702; then stage a Qwen layer and a full model subject to measured DDR/storage capacity.

The first FP register-bank module is `rtl/lane/fp_regfile.v`: 8 warps × 32 single-precision registers, three combinational reads and one synchronous write, with no array reset. `make -C tb/fp_regfile` passes randomized reads and writes over all warps. `vivado -mode batch -source gate0/synth_fp_regfile.tcl` reports **628 LUTs total, 528 as distributed RAM, zero flip-flops, zero BRAM and zero DSPs** in `fp_regfile_util.txt`. That is an isolated synthesis result; VFP decode, hazard control and integration remain.
