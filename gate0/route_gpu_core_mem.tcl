set root [file normalize [file join [file dirname [info script]] ..]]
set lane [file join $root rtl lane]
cd $lane
read_verilog [list \
    [file join $root rtl gpu gpu_core_alu.v] \
    [file join $root rtl gpu gpu_front.v] \
    [file join $root rtl gpu lane_pcs.v] \
    [file join $root rtl gpu kernel_mem.v] \
    [file join $root rtl gpu gpu_execute_group.v] \
    [file join $root rtl gpu gpu_mem_replay.v] \
    [file join $root rtl gpu scratchpad.v] \
    [file join $root rtl gpu sp_xbar.v] \
    [file join $root rtl gpu scratchpad_bank.v] \
    [file join $lane warp_sched.v] \
    [file join $lane decoder.v] \
    [file join $lane lane_execute.v] \
    [file join $lane shift_prep.v] \
    [file join $lane shift_rotate.v] \
    [file join $lane branch_unit.v] \
    [file join $lane cond_check.v] \
    [file join $lane alu_decode.v] \
    [file join $lane alu.v] \
    [file join $lane alu_result.v] \
    [file join $lane regfile.v] \
    [file join $lane pc_mux.v]]
cd $root
synth_design -top gpu_core_alu -part xc7z020clg484-1 -mode out_of_context
create_clock -period 12.500 -name clk [get_ports clk]
set_input_delay -min 1.500 -clock clk [get_ports -filter {DIRECTION == IN && NAME != clk}]
set_input_delay -max 2.000 -clock clk [get_ports -filter {DIRECTION == IN && NAME != clk}]
set_output_delay -min 0.000 -clock clk [get_ports -filter {DIRECTION == OUT}]
set_output_delay -max 2.000 -clock clk [get_ports -filter {DIRECTION == OUT}]
opt_design
place_design
phys_opt_design
route_design
report_timing_summary -file [file join $root gate0 gpu_core_mem_timing_routed.txt]
report_utilization -file [file join $root gate0 gpu_core_mem_util_routed.txt]
