# Run with xsdb from the repository root after building hardware and software.
connect
targets -set -nocase -filter {name =~ "APU*"}
rst -system
after 1000
targets -set -nocase -filter {name =~ "xc7z020*"}
fpga -f board/vivado/lilgpu_lane.runs/impl_1/lilgpu_system_wrapper.bit
targets -set -nocase -filter {name =~ "APU*"}
source board/vitis/arm_platform/export/arm_platform/hw/sdt/ps7_init.tcl
ps7_init
ps7_post_config
targets -set -nocase -filter {name =~ "*A9*#0"}
rst -processor
dow board/vitis/lilgpu_smoke/build/lilgpu_smoke.elf
con
after 3000
puts "LiLGPU ID: [mrd -force 0x43C00000]"
puts "LiLGPU status: [mrd -force 0x43C00004]"
puts "FP32 result (expect 40500000): [mrd -force 0x43C13000]"
disconnect
