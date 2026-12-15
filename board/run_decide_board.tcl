# Run the full encoder on the A9 with LiLGPU linear projections and dump Q16 logits.
set board_dir [file dirname [file normalize [info script]]]
set fixture_dir [file normalize [file join $board_dir .. sw decide]]
set ::env(LILGPU_BOARD_VARIANT) gpu_front_debug_80
set ::env(LILGPU_BOARD_APP) [file join $board_dir decide_board.elf]
unset -nocomplain ::env(LILGPU_BOARD_MODEL) ::env(LILGPU_SLOW_FCLK)
set decide_output [file join $board_dir decide_board_outputs.bin]
if {[info exists ::env(LILGPU_DECIDE_OUTPUT)]} {
    set decide_output [file normalize $::env(LILGPU_DECIDE_OUTPUT)]
}
if {[file exists $decide_output]} { error "output already exists: $decide_output" }
set decide_inputs [file join $fixture_dir inputs.bin]
set decide_weights [file join $fixture_dir decide_int.bin]
set input_file [open $decide_inputs rb]
set header [read $input_file 4]
close $input_file
if {[binary scan $header iu fixture_count] != 1 || $fixture_count < 1} {
    error "invalid Decide input header"
}
set decide_count $fixture_count
if {[info exists ::env(LILGPU_DECIDE_COUNT)]} { set decide_count $::env(LILGPU_DECIDE_COUNT) }
if {![string is integer -strict $decide_count] || $decide_count < 1 || $decide_count > min($fixture_count, 4096)} {
    error "invalid Decide request count"
}
if {[file size $decide_weights] > 0x02000000 || [file size $decide_inputs] > 0x00100000} {
    error "Decide fixture exceeds its DDR buffer"
}

proc lilgpu_before_start {} {
    global decide_weights decide_inputs decide_count
    dow -data $decide_weights 0x10000000
    dow -data $decide_inputs 0x12000000
    mwr 0x12200000 [list 0 [file size $decide_weights] [file size $decide_inputs] $decide_count 0 0]
}

proc lilgpu_after_start {} {
    global decide_output decide_count
    set start_ms [clock milliseconds]
    set shown -1
    while {1} {
        set control [mrd -force -value 0x12200000 6]
        set status [lindex $control 0]
        set complete [expr {[lindex $control 4] + 0}]
        set launches [expr {[lindex $control 5] + 0}]
        if {$complete != $shown} {
            puts "Decide requests $complete/$decide_count, FPGA tiles $launches"
            set shown $complete
        }
        if {$status == 0x4c474f4b && $complete == $decide_count && $launches > 0} { break }
        if {$status != 0} { error [format "Decide returned %08X; check UART" $status] }
        if {[clock milliseconds] - $start_ms > 7200000} { error "Decide evaluation timed out; check UART" }
        after 1000
    }
    mrd -force -bin -file $decide_output 0x12100000 [expr {$decide_count * 7}]
    puts [format "Decide board logits: %s (%d requests, %.2f s elapsed)" $decide_output $decide_count \
          [expr {([clock milliseconds] - $start_ms) / 1000.0}]]
}

source [file join $board_dir run_gpu_board.tcl]
