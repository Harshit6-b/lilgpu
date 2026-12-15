#!/usr/bin/env bash
set -euo pipefail
board_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
variant=${LILGPU_BOARD_VARIANT:-gpu_front_debug_80}
fsbl="$board_dir/${variant}_vitis/gpu_platform/zynq_fsbl/build/fsbl.elf"
bitstream="$board_dir/${variant}_vivado/lilgpu_gpu.runs/impl_1/lilgpu_gpu_system_wrapper.bit"
application="$board_dir/${variant}_vitis/gpu_smoke/build/gpu_smoke.elf"
for artifact in "$fsbl" "$bitstream" "$application"; do
    if [[ ! -f "$artifact" ]]; then
        printf 'Missing board artifact: %s\n' "$artifact" >&2
        exit 1
    fi
done
bif_file=$(mktemp)
trap 'rm -f "$bif_file"' EXIT
cat > "$bif_file" <<EOF
the_ROM_image:
{
    [bootloader] $fsbl
    $bitstream
    $application
}
EOF
bootgen -arch zynq -image "$bif_file" -o "$board_dir/${variant}_BOOT.BIN" -w
printf 'Created %s\n' "$board_dir/${variant}_BOOT.BIN"
