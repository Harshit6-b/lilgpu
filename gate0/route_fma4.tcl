# Check four-cycle FMA internal timing at the board prototype's 100 MHz clock.
set root [file normalize [file join [file dirname [info script]] ..]]
open_project [file join $root gate0 fma4_project fp32_fma4_gate.xpr]
open_run fp32_fma4_synth_1
create_clock -period 10.000 -name aclk [get_ports aclk]
opt_design
place_design
phys_opt_design
route_design
report_timing_summary -file [file join $root gate0 fma4_timing_10ns.txt]
report_utilization -file [file join $root gate0 fma4_util_routed.txt]
puts "STAGE_OK native-fp32-fma4-routed"
