# Isolated Step 3 PC-table timing/resource probe for eight lanes per warp.
set root [file normalize [file join [file dirname [info script]] ..]]
create_project lane_pcs_gate [file join $root gate0 lane_pcs_project] -part xc7z020clg484-1 -force
add_files [file join $root rtl gpu lane_pcs.v]
set_property top lane_pcs [current_fileset]
synth_design -top lane_pcs -part xc7z020clg484-1 -mode out_of_context
create_clock -period 10.000 -name clk [get_ports clk]
set data_inputs [get_ports -filter {DIRECTION == IN && NAME != clk}]
set data_outputs [get_ports -filter {DIRECTION == OUT}]
set_input_delay -min 1.500 -clock clk $data_inputs
set_input_delay -max 2.000 -clock clk $data_inputs
set_output_delay -min 0.000 -clock clk $data_outputs
set_output_delay -max 2.000 -clock clk $data_outputs
report_utilization -file [file join $root gate0 lane_pcs_util_synth.txt]
opt_design
place_design
phys_opt_design
route_design
report_utilization -file [file join $root gate0 lane_pcs_util_routed.txt]
report_timing_summary -file [file join $root gate0 lane_pcs_timing_routed.txt]
puts "STAGE_OK eight-lane-pc-table-routed"
