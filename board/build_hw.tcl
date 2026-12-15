# ZC702 Step 2 lane board smoke. Run from repository root:
# vivado -mode batch -source board/build_hw.tcl -tclargs bd|synth|all
set stage [expr {$argc > 0 ? [lindex $argv 0] : "all"}]
set root [file normalize [file join [file dirname [info script]] ..]]
set out [file join $root board vivado]
file mkdir $out
create_project lilgpu_lane $out -part xc7z020clg484-1 -force
set_property board_part xilinx.com:zc702:part0:1.4 [current_project]
set_property target_language Verilog [current_project]
set rtl [file join $root rtl lane]
set_property include_dirs [list $rtl] [current_fileset]
add_files -norecurse [concat [glob -directory $rtl *.v] \
    [list [file join $rtl lane_defs.vh] [file join $root rtl board lane_axi.v]]]
add_files -norecurse [file join $root rtl ip fp32_fma4.xci]
update_compile_order -fileset sources_1

create_bd_design lilgpu_system
set ps [create_bd_cell -type ip -vlnv xilinx.com:ip:processing_system7 processing_system7_0]
apply_bd_automation -rule xilinx.com:bd_rule:processing_system7 \
    -config {make_external "FIXED_IO, DDR" apply_board_preset "1" Master "Disable" Slave "Disable"} $ps
set_property -dict [list CONFIG.PCW_USE_M_AXI_GP0 {1} \
    CONFIG.PCW_FPGA0_PERIPHERAL_FREQMHZ {100}] $ps
set clk [get_bd_pins $ps/FCLK_CLK0]
connect_bd_net $clk [get_bd_pins $ps/M_AXI_GP0_ACLK]
set rst [create_bd_cell -type ip -vlnv xilinx.com:ip:proc_sys_reset:5.0 rst_fclk0]
connect_bd_net $clk [get_bd_pins $rst/slowest_sync_clk]
connect_bd_net [get_bd_pins $ps/FCLK_RESET0_N] [get_bd_pins $rst/ext_reset_in]

set lane [create_bd_cell -type module -reference lane_axi lane_axi_0]
set sc [create_bd_cell -type ip -vlnv xilinx.com:ip:smartconnect:1.0 smartconnect_0]
set_property -dict [list CONFIG.NUM_SI {1} CONFIG.NUM_MI {1}] $sc
connect_bd_net $clk [get_bd_pins $lane/s_axi_aclk] [get_bd_pins $sc/aclk]
connect_bd_net [get_bd_pins $rst/peripheral_aresetn] [get_bd_pins $lane/s_axi_aresetn]
connect_bd_net [get_bd_pins $rst/interconnect_aresetn] [get_bd_pins $sc/aresetn]
connect_bd_intf_net [get_bd_intf_pins $ps/M_AXI_GP0] [get_bd_intf_pins $sc/S00_AXI]
connect_bd_intf_net [get_bd_intf_pins $sc/M00_AXI] [get_bd_intf_pins $lane/S_AXI]
assign_bd_address -target_address_space [get_bd_addr_spaces processing_system7_0/Data] \
    [get_bd_addr_segs lane_axi_0/S_AXI/reg0] -offset 0x43C00000 -range 256K -force
validate_bd_design
save_bd_design
set bd_file [get_files lilgpu_system.bd]
set_property synth_checkpoint_mode None $bd_file
make_wrapper -files $bd_file -top
add_files -norecurse [file join $out lilgpu_lane.gen sources_1 bd lilgpu_system hdl lilgpu_system_wrapper.v]
set_property top lilgpu_system_wrapper [current_fileset]
update_compile_order -fileset sources_1
if {$stage eq "bd"} { puts "STAGE_OK bd"; exit 0 }

launch_runs synth_1 -jobs 4
wait_on_run synth_1
if {[get_property PROGRESS [get_runs synth_1]] ne "100%"} { error "synthesis failed" }
if {$stage eq "synth"} { puts "STAGE_OK synth"; exit 0 }

launch_runs impl_1 -to_step write_bitstream -jobs 4
wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] ne "100%"} { error "implementation failed" }
open_run impl_1
report_timing_summary -file [file join $out timing_summary.rpt]
report_utilization -file [file join $out utilization.rpt]
set wns [get_property SLACK [get_timing_paths -max_paths 1 -setup]]
if {$wns < 0} { error "timing not met (WNS = $wns ns)" }
set whs [get_property SLACK [get_timing_paths -max_paths 1 -delay_type min]]
if {$whs < 0} { error "hold timing not met (WHS = $whs ns)" }
write_hw_platform -fixed -include_bit -force -file [file join $root board lilgpu_lane.xsa]
puts "STAGE_OK all WNS=$wns WHS=$whs"
