#!/usr/bin/env bash
set -euo pipefail

board_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
vitis_bin=$(dirname -- "$(command -v xsdb)")
cc=${LILGPU_ARM_CC:-$vitis_bin/../gnu/aarch32/lin/gcc-arm-none-eabi/bin/arm-none-eabi-gcc}
workspace=$board_dir/gpu_model_external_vitis
bsp=$workspace/gpu_platform/export/gpu_platform/sw/standalone_ps7_cortexa9_0
elf=$board_dir/decide_board.elf

"$cc" -O2 -g -Wall -Wextra -mcpu=cortex-a9 -mfpu=vfpv3 -mfloat-abi=hard \
    -DSDT -DLILGPU_DECIDE_BOARD -specs="$bsp/Xilinx.spec" \
    -I"$bsp/include" -I"$board_dir/sw" "$board_dir/../sw/decide/decide_int.c" \
    -T "$workspace/gpu_smoke/src/lscript.ld" -L"$bsp/lib" \
    -Wl,--start-group,-lxilstandalone,-lxiltimer,-lxil,-lgcc,-lc,--end-group \
    -o "$elf"
printf 'Built %s\n' "$elf"
