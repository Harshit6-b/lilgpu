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
set out  [file join $root synth out_reg2reg]
file mkdir $out

read_verilog [list $root/synth/timing_wrap.v \
    $root/rtl/lane/lane_execute.v \
    $root/rtl/lane/shift_prep.v \
    $root/rtl/lane/shift_rotate.v \
    $root/rtl/lane/cond_check.v \
    $root/rtl/lane/alu_decode.v \
    $root/rtl/lane/alu.v \
    $root/rtl/lane/alu_result.v]

synth_design -top lane_execute_timing_wrap -part xc7z020clg484-1 -mode out_of_context

create_clock -name clk -period 4.000 [get_ports clk]

report_utilization    -file $out/util_synth.txt
report_timing_summary -file $out/timing_synth.txt

opt_design
place_design
route_design

report_utilization    -file $out/util_routed.txt
report_timing_summary -file $out/timing_routed.txt
report_timing -max_paths 3 -nworst 1 -file $out/worst_paths_routed.txt

# worst path into each stage's register
foreach {stage pat} {X0 u/x1_* X1 u/x2_* X2 u/x3_* X3 u/out_*} {
    set p [get_timing_paths -to [get_cells -hier -filter "NAME =~ $pat"] -max_paths 1]
    puts "STAGE $stage  slack [get_property SLACK $p] ns  levels [get_property LOGIC_LEVELS $p]  from [get_property STARTPOINT_PIN $p]  to [get_property ENDPOINT_PIN $p]"
}
write_checkpoint -force $out/routed.dcp
