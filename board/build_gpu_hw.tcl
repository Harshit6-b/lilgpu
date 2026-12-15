set stage [expr {$argc > 0 ? [lindex $argv 0] : "all"}]
set fclk_mhz [expr {$argc > 2 ? [lindex $argv 2] : 80}]
set root [file normalize [file join [file dirname [info script]] ..]]
if {$argc > 1} {
    set out [file normalize [lindex $argv 1]]
    set xsa_file [file join $out lilgpu_gpu.xsa]
} else {
    set out [file join $root board gpu_vivado]
    set xsa_file [file join $root board lilgpu_gpu.xsa]
}
file mkdir $out
create_project lilgpu_gpu $out -part xc7z020clg484-1 -force
set_property board_part xilinx.com:zc702:part0:1.4 [current_project]
set_property target_language Verilog [current_project]
set lane [file join $root rtl lane]
set_property include_dirs [list $lane] [current_fileset]
add_files -norecurse [concat [glob -directory $lane *.v] \
    [glob -directory [file join $root rtl gpu] *.v] \
    [list [file join $lane lane_defs.vh] [file join $root rtl board gpu_axi.v] \
          [file join $root rtl ip fp32_fma4.xci] \
          [file join $root rtl ip fp32_exp fp32_exp.xci] \
          [file join $root rtl ip fp32_recip fp32_recip.xci] \
          [file join $root rtl ip fp32_rsqrt fp32_rsqrt.xci]]]
update_compile_order -fileset sources_1

create_bd_design lilgpu_gpu_system
set ps [create_bd_cell -type ip -vlnv xilinx.com:ip:processing_system7 processing_system7_0]
apply_bd_automation -rule xilinx.com:bd_rule:processing_system7 \
    -config {make_external "FIXED_IO, DDR" apply_board_preset "1" Master "Disable" Slave "Disable"} $ps
set_property -dict [list CONFIG.PCW_USE_M_AXI_GP0 {1} \
    CONFIG.PCW_USE_S_AXI_HP0 {1} \
    CONFIG.PCW_USE_FABRIC_INTERRUPT {1} \
    CONFIG.PCW_IRQ_F2P_INTR {1} \
    CONFIG.PCW_FPGA0_PERIPHERAL_FREQMHZ $fclk_mhz] $ps
set clk [get_bd_pins $ps/FCLK_CLK0]
connect_bd_net $clk [get_bd_pins $ps/M_AXI_GP0_ACLK]
connect_bd_net $clk [get_bd_pins $ps/S_AXI_HP0_ACLK]
set rst [create_bd_cell -type ip -vlnv xilinx.com:ip:proc_sys_reset:5.0 rst_fclk0]
connect_bd_net $clk [get_bd_pins $rst/slowest_sync_clk]
connect_bd_net [get_bd_pins $ps/FCLK_RESET0_N] [get_bd_pins $rst/ext_reset_in]

set gpu [create_bd_cell -type module -reference gpu_axi gpu_axi_0]
set cdma [create_bd_cell -type ip -vlnv xilinx.com:ip:axi_cdma:4.1 axi_cdma_0]
set_property -dict [list CONFIG.C_INCLUDE_SG {0} \
    CONFIG.C_M_AXI_DATA_WIDTH {32} CONFIG.C_M_AXI_MAX_BURST_LEN {16}] $cdma
set ctrl_sc [create_bd_cell -type ip -vlnv xilinx.com:ip:smartconnect:1.0 ctrl_sc]
set gpu_sc [create_bd_cell -type ip -vlnv xilinx.com:ip:smartconnect:1.0 gpu_sc]
set dma_sc [create_bd_cell -type ip -vlnv xilinx.com:ip:smartconnect:1.0 dma_sc]
set_property -dict [list CONFIG.NUM_SI {1} CONFIG.NUM_MI {2}] $ctrl_sc
set_property -dict [list CONFIG.NUM_SI {2} CONFIG.NUM_MI {1}] $gpu_sc
set_property -dict [list CONFIG.NUM_SI {1} CONFIG.NUM_MI {2}] $dma_sc
connect_bd_net $clk [get_bd_pins $gpu/s_axi_aclk] \
    [get_bd_pins $cdma/m_axi_aclk] [get_bd_pins $cdma/s_axi_lite_aclk] \
    [get_bd_pins $ctrl_sc/aclk] [get_bd_pins $gpu_sc/aclk] [get_bd_pins $dma_sc/aclk]
connect_bd_net [get_bd_pins $rst/peripheral_aresetn] [get_bd_pins $gpu/s_axi_aresetn]
connect_bd_net [get_bd_pins $rst/peripheral_aresetn] [get_bd_pins $cdma/s_axi_lite_aresetn]
connect_bd_net [get_bd_pins $rst/interconnect_aresetn] \
    [get_bd_pins $ctrl_sc/aresetn] [get_bd_pins $gpu_sc/aresetn] [get_bd_pins $dma_sc/aresetn]
connect_bd_intf_net [get_bd_intf_pins $ps/M_AXI_GP0] [get_bd_intf_pins $ctrl_sc/S00_AXI]
connect_bd_intf_net [get_bd_intf_pins $ctrl_sc/M00_AXI] [get_bd_intf_pins $gpu_sc/S00_AXI]
connect_bd_intf_net [get_bd_intf_pins $ctrl_sc/M01_AXI] [get_bd_intf_pins $cdma/S_AXI_LITE]
connect_bd_intf_net [get_bd_intf_pins $cdma/M_AXI] [get_bd_intf_pins $dma_sc/S00_AXI]
connect_bd_intf_net [get_bd_intf_pins $dma_sc/M00_AXI] [get_bd_intf_pins $gpu_sc/S01_AXI]
connect_bd_intf_net [get_bd_intf_pins $dma_sc/M01_AXI] [get_bd_intf_pins $ps/S_AXI_HP0]
connect_bd_intf_net [get_bd_intf_pins $gpu_sc/M00_AXI] [get_bd_intf_pins $gpu/S_AXI]
set irq_join [create_bd_cell -type ip -vlnv xilinx.com:ip:xlconcat:2.1 irq_join]
set_property CONFIG.NUM_PORTS {2} $irq_join
connect_bd_net [get_bd_pins $gpu/irq] [get_bd_pins $irq_join/In0]
connect_bd_net [get_bd_pins $cdma/cdma_introut] [get_bd_pins $irq_join/In1]
connect_bd_net [get_bd_pins $irq_join/dout] [get_bd_pins $ps/IRQ_F2P]
assign_bd_address -target_address_space [get_bd_addr_spaces processing_system7_0/Data] \
    [get_bd_addr_segs gpu_axi_0/S_AXI/reg0] -offset 0x43C00000 -range 1M -force
assign_bd_address -target_address_space [get_bd_addr_spaces processing_system7_0/Data] \
    [get_bd_addr_segs axi_cdma_0/S_AXI_LITE/Reg] -offset 0x40400000 -range 64K -force
assign_bd_address
set dma_gpu_seg [get_bd_addr_segs -excluded -of_objects [get_bd_addr_spaces axi_cdma_0/Data]]
if {[llength $dma_gpu_seg] != 1} { error "expected one excluded GPU segment, got $dma_gpu_seg" }
include_bd_addr_seg $dma_gpu_seg
assign_bd_address -target_address_space [get_bd_addr_spaces axi_cdma_0/Data] \
    $dma_gpu_seg -offset 0x43C00000 -range 1M -force
validate_bd_design
save_bd_design
set bd_file [get_files lilgpu_gpu_system.bd]
set_property synth_checkpoint_mode None $bd_file
make_wrapper -files $bd_file -top
add_files -norecurse [file join $out lilgpu_gpu.gen sources_1 bd lilgpu_gpu_system hdl lilgpu_gpu_system_wrapper.v]
set_property top lilgpu_gpu_system_wrapper [current_fileset]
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
write_hw_platform -fixed -include_bit -force -file $xsa_file
puts "STAGE_OK all WNS=$wns WHS=$whs"
