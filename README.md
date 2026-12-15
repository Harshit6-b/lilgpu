# LiLGPU

LiLGPU is an experimental FPGA GPU targeting the AMD Zynq ZC702. Its RTL includes an ARMv7-A instruction subset, warp scheduling, FP32 execution, and an integer matrix engine. The repository includes simulation testbenches and Cortex-A9 host code for running kernels on the board.

## Hardware demos

### Live MNIST digit classification

The [drawing app](board/mnist_draw.py) sends a handwritten digit to the ZC702 over UART. LiLGPU runs the classifier's integer matrix operation on the FPGA, and the board returns the predicted digit, all ten logits, and the measured compute time.

![Ten live MNIST predictions on the ZC702, showing the handwritten inputs, logits, and timing](assets/mnist-live.gif)

### Qwen2.5-0.5B-Instruct on the ZC702

The board ran the Q4_0 model through all 24 transformer layers and the vocabulary projection. LiLGPU ran the integer matrix operations, while the Cortex-A9 handled orchestration and the remaining model operations. For the prompt **The capital of France is**, the board selected **Paris**, the same next token as the desktop llama.cpp reference.

The [browser demo](sw/qwen/prompt_ui.py) also generated **The capital of Spain is Madrid** on the board.

![Qwen running on LiLGPU and generating The capital of Spain is Madrid](assets/qwen-demo.png)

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
