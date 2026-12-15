# Launch the routed multi-lane GPU smoke image on a connected ZC702.
set board_dir [file dirname [file normalize [info script]]]
set variant [expr {[info exists ::env(LILGPU_BOARD_VARIANT)] ? $::env(LILGPU_BOARD_VARIANT) : "gpu_front_debug_80"}]
set bitstream [file join $board_dir ${variant}_vivado lilgpu_gpu.runs impl_1 lilgpu_gpu_system_wrapper.bit]
set platform_init [file join $board_dir ${variant}_vitis gpu_platform export gpu_platform hw sdt ps7_init.tcl]
set application [file join $board_dir ${variant}_vitis gpu_smoke build gpu_smoke.elf]
if {[info exists ::env(LILGPU_BOARD_APP)]} {
    set application [file normalize $::env(LILGPU_BOARD_APP)]
}
foreach artifact [list $bitstream $platform_init $application] {
    if {![file exists $artifact]} { error "missing board artifact: $artifact" }
}
if {[info exists ::env(LILGPU_BOARD_MODEL)]} {
    set model_file [file normalize $::env(LILGPU_BOARD_MODEL)]
    set model_size [file size $model_file]
    set nm [file join [file dirname [lindex [auto_execok xsdb] 0]] .. gnu aarch32 lin gcc-arm-none-eabi bin arm-none-eabi-nm]
    if {[info exists ::env(LILGPU_ARM_NM)]} { set nm $::env(LILGPU_ARM_NM) }
    set symbols [exec $nm -S --defined-only $application]
    if {![regexp -line {^([[:xdigit:]]+) ([[:xdigit:]]+) [Dd] lilgpu_model_mailbox$} $symbols -> mailbox mailbox_size] ||
        ![regexp -line {^([[:xdigit:]]+) [[:xdigit:]]+ [Bb] lilgpu_model_result$} $symbols -> model_result]} {
        error "selected app does not support external LiLGPU models"
    }
    set mailbox 0x$mailbox
    set mailbox_size 0x$mailbox_size
    if {$model_size < 6 || $model_size > $mailbox_size - 4} {
        error "external model size exceeds the app mailbox or omits its header"
    }
}
connect
targets -set -nocase -filter {name =~ "APU*"}
rst -system
after 1000
targets -set -nocase -filter {name =~ "xc7z020*"}
fpga -f $bitstream
targets -set -nocase -filter {name =~ "APU*"}
source $platform_init
ps7_init
ps7_post_config
if {[info exists ::env(LILGPU_SLOW_FCLK)] && $::env(LILGPU_SLOW_FCLK) eq "1"} {
    # PS CLK at 1000 MHz, FPGA0 divisor 16 gives 62.5 MHz.
    mwr -force 0xF8000008 0x0000DF0D
    mask_write 0xF8000170 0x00003F00 0x00001000
    mwr -force 0xF8000004 0x0000767B
    puts "FPGA0 clock divisor set to 16 (62.5 MHz)"
}
targets -set -nocase -filter {name =~ "*A9*#0"}
rst -processor
dow $application
if {[info exists model_file]} {
    dow -data $model_file [expr {$mailbox + 4}]
    mwr $mailbox $model_size
}
if {[llength [info commands lilgpu_before_start]]} { lilgpu_before_start }
con
if {[llength [info commands lilgpu_after_start]]} { lilgpu_after_start }
after 3000
puts "LiLGPU GPU ID (expect 4c475055): [mrd -force 0x43C00000]"
puts "LiLGPU status: [mrd -force 0x43C00004]"
puts "LiLGPU halted mask: [mrd -force 0x43C00008]"
puts "LiLGPU last retired PC: [mrd -force 0x43C00010]"
puts "LiLGPU last retired data: [mrd -force 0x43C00014]"
puts "LiLGPU DMA status: [mrd -force 0x40400004]"
if {[info exists model_file]} {
    set result [lindex [mrd -force -value 0x$model_result] 0]
    puts [format "LiLGPU external model result: %08X" $result]
    if {$result != 0x4c474f4b} { error "external model did not report PASS; check UART" }
}
if {[string match "gpu_debug_*" $variant] || [string match "gpu_front_debug_*" $variant]} {
    puts "LiLGPU memory counts: [mrd -force 0x43C00028]"
    puts "LiLGPU memory state: [mrd -force 0x43C0002C]"
}
if {[string match "gpu_front_debug_*" $variant]} {
    puts "LiLGPU front counts: [mrd -force 0x43C00064]"
    puts "LiLGPU front state: [mrd -force 0x43C00068]"
    puts "LiLGPU lane0 PC: [mrd -force 0x43C0006C]"
}
puts "Check the ZC702 UART for the application PASS or FAIL line"
disconnect
