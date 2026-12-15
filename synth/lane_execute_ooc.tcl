# Step 1, item 10: lane_execute alone on the ZC702's FPGA, 250 MHz target.
#   cd ~/Documents/LiLGPU/synth
#   vivado -mode batch -source lane_execute_ooc.tcl -log out/vivado.log -journal out/vivado.jou
# Reports land in synth/out/.
#
# Out-of-context (OOC): the block is built on its own, with no I/O pins.
# Its inputs will come from the R-stage pipeline register, so they are
# constrained as arriving at the clock edge (input delay 0). Then the path
# that matters is timed: inputs -> shifter -> ALU -> flags -> X/M register.

set root [file normalize [file join [file dirname [info script]] ..]]
set out  [file join $root synth out]
file mkdir $out

read_verilog [list \
    $root/rtl/lane/lane_execute.v \
    $root/rtl/lane/shift_prep.v \
    $root/rtl/lane/shift_rotate.v \
    $root/rtl/lane/cond_check.v \
    $root/rtl/lane/alu_decode.v \
    $root/rtl/lane/alu.v \
    $root/rtl/lane/alu_result.v]

synth_design -top lane_execute -part xc7z020clg484-1 -mode out_of_context

create_clock -name clk -period 4.000 [get_ports clk]
set_input_delay  -clock clk 0.0 [get_ports -filter {DIRECTION == IN && NAME != "clk"}]
set_output_delay -clock clk 0.0 [all_outputs]

report_utilization    -file $out/util_synth.txt
report_timing_summary -file $out/timing_synth.txt

opt_design
place_design
route_design

report_utilization    -file $out/util_routed.txt
report_timing_summary -file $out/timing_routed.txt
report_timing -max_paths 3 -nworst 1 -file $out/worst_paths_routed.txt
