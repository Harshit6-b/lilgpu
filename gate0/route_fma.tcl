# Route the native FP32 FMA alone at a specified GPU clock period in ns.
# This is a block feasibility gate, not a complete GPU timing result.
set root [file normalize [file join [file dirname [info script]] ..]]
set clock_ns 4.000
if {[llength $argv] > 0} { set clock_ns [lindex $argv 0] }
set tag [format "%.3fns" $clock_ns]
open_project [file join $root gate0 fma_project fp32_gate.xpr]
open_run fp32_fma_synth_1
create_clock -period $clock_ns -name aclk [get_ports aclk]
opt_design
place_design
phys_opt_design
route_design
report_timing_summary -file [file join $root gate0 fma_timing_${tag}.txt]
report_utilization -file [file join $root gate0 fma_util_${tag}.txt]
write_checkpoint -force [file join $root gate0 fp32_fma_routed_${tag}.dcp]
puts "STAGE_OK native-fp32-fma-routed"
