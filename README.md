# LiLGPU

LiLGPU is an experimental FPGA GPU targeting the AMD Zynq ZC702. Its RTL includes an ARMv7-A instruction subset, warp scheduling, FP32 execution, and an integer matrix engine. The repository includes simulation testbenches and Cortex-A9 host code for running kernels on the board.

## Run a simulation

Install GNU Make, a C++ toolchain, Verilator, and Python. In your Python environment, install cocotb and Unicorn, which supplies the ARM reference used by some testbenches. Run these commands from the repository root.

```sh
python3 -m pip install 'cocotb>=2,<3' unicorn
make -C tb/decoder
make -C tb/matrix_tile
```

The lane program tests also need Clang, LLD, and `llvm-objcopy` to build the ARM test programs.

## Build for the ZC702

Follow the [board smoke build](board/README.md) for the Vivado and Vitis steps. The [lane specifications](docs/spec/) describe the RTL modules and interfaces.

Build outputs and model weights are supplied locally. See [Qwen preparation](sw/qwen/PREP.md) for the model and reference setup.
