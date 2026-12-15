set root [file normalize [file join [file dirname [info script]] ..]]
read_verilog [list [file join $root rtl gpu gpu_front.v] [file join $root rtl gpu lane_pcs.v] [file join $root rtl gpu kernel_mem.v] [file join $root rtl lane warp_sched.v]]
synth_design -top gpu_front -part xc7z020clg484-1 -mode out_of_context
create_clock -period 10.000 -name clk [get_ports clk]
set_input_delay -min 1.500 -clock clk [get_ports -filter {DIRECTION == IN && NAME != clk}]
set_input_delay -max 2.000 -clock clk [get_ports -filter {DIRECTION == IN && NAME != clk}]
set_output_delay -min 0.000 -clock clk [get_ports -filter {DIRECTION == OUT}]
set_output_delay -max 2.000 -clock clk [get_ports -filter {DIRECTION == OUT}]
opt_design
place_design
phys_opt_design
route_design
report_timing_summary -file [file join $root gate0 gpu_front_timing_routed.txt]
report_utilization -file [file join $root gate0 gpu_front_util_routed.txt]
write_checkpoint -force [file join $root gate0 gpu_front_routed.dcp]
