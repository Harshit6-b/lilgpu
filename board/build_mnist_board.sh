#!/usr/bin/env bash
set -euo pipefail

board_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
model_dir=${1:?Pass the path to the Vitis mnist_app containing model_data.h}
vitis_bin=$(dirname -- "$(command -v xsdb)")
cc=${LILGPU_ARM_CC:-$vitis_bin/../gnu/aarch32/lin/gcc-arm-none-eabi/bin/arm-none-eabi-gcc}
workspace=$board_dir/gpu_model_external_vitis
bsp=$workspace/gpu_platform/export/gpu_platform/sw/standalone_ps7_cortexa9_0
source_file=mnist_main.c
elf=mnist_board.elf
extra_flags=()
if [[ ${2:-} == showcase || ${2:-} == showcase-live ]]; then
    source_file=mnist_showcase.c
    elf=mnist_showcase.elf
fi
if [[ ${2:-} == showcase-live ]]; then
    extra_flags+=(-DMNIST_LIVE)
    elf=mnist_showcase_live.elf
fi

"$cc" -O2 -g -Wall -Wextra -mcpu=cortex-a9 -mfpu=vfpv3 -mfloat-abi=hard \
    -DSDT -specs="$bsp/Xilinx.spec" -I"$bsp/include" -I"$model_dir" -I"$board_dir/sw" \
    -I"$board_dir/../sw/decide" "${extra_flags[@]}" "$board_dir/sw/$source_file" \
    -T "$workspace/gpu_smoke/src/lscript.ld" -L"$bsp/lib" \
    -Wl,--start-group,-lxilstandalone,-lxiltimer,-lxil,-lgcc,-lc,--end-group \
    -o "$board_dir/$elf"
