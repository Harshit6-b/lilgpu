set root [file normalize [file join [file dirname [info script]] ..]]
open_checkpoint [file join $root gate0 scratchpad_synth.dcp]
create_clock -period 10.000 -name clk [get_ports clk]
set_input_delay 2.000 -clock clk [get_ports -filter {DIRECTION == IN && NAME != clk}]
set_output_delay 2.000 -clock clk [get_ports -filter {DIRECTION == OUT}]
opt_design
place_design
phys_opt_design
route_design
report_timing_summary -file [file join $root gate0 scratchpad_timing_routed.txt]
report_utilization -file [file join $root gate0 scratchpad_util_routed.txt]
write_checkpoint -force [file join $root gate0 scratchpad_routed.dcp]
