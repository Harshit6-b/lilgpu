# Integrated Step 2 lane on XC7Z020. Override with LANE_CLOCK_NS=8.000.
# The reset and active inputs are assumed to come from registers in this clock
# domain. Check those source registers and their delays in the board-level top.
# Run from any directory: vivado -mode batch -source synth/lane_top_reg2reg.tcl
set root [file normalize [file join [file dirname [info script]] ..]]
set rtl [file join $root rtl lane]
set period 10.000
if {[info exists ::env(LANE_CLOCK_NS)]} { set period $::env(LANE_CLOCK_NS) }
set out [file join $root synth out_lane_top_${period}ns]
file mkdir $out
set_property include_dirs [list $rtl] [current_fileset]
read_verilog [glob -directory $rtl *.v]
read_ip [file join $root rtl ip fp32_fma4.xci]
synth_design -top lane_top -part xc7z020clg484-1 -mode out_of_context
create_clock -name clk -period $period [get_ports clk]
set_input_delay -min 1.500 -clock clk [get_ports {rst active[*]}]
set_input_delay -max 2.000 -clock clk [get_ports {rst active[*]}]
set_output_delay 0 -clock clk [get_ports {halted[*] trap trap_pc[*] trap_ins[*] retire_*}]
report_utilization -file [file join $out util_synth.txt]
report_timing_summary -file [file join $out timing_synth.txt]
opt_design
place_design
phys_opt_design -directive Explore
route_design
report_utilization -file [file join $out util_routed.txt]
report_timing_summary -file [file join $out timing_routed.txt]
report_timing -max_paths 10 -file [file join $out worst_paths_routed.txt]
report_timing -delay_type min -max_paths 10 -file [file join $out hold_paths_routed.txt]
write_checkpoint -force [file join $out routed.dcp]
