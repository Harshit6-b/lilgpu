# Explore a four-cycle FP32 FMA that could share the integer lane's writeback slot.
set root [file normalize [file join [file dirname [info script]] ..]]
set out [file join $root gate0 fma4_project]
create_project fp32_fma4_gate $out -part xc7z020clg484-1 -force
create_ip -name floating_point -vendor xilinx.com -library ip -module_name fp32_fma4
set_property -dict [list \
    CONFIG.Operation_Type {FMA} \
    CONFIG.A_Precision_Type {Single} \
    CONFIG.Result_Precision_Type {Single} \
    CONFIG.Flow_Control {NonBlocking} \
    CONFIG.Has_RESULT_TREADY {false} \
    CONFIG.C_Rate {1} \
    CONFIG.Maximum_Latency {false} \
    CONFIG.C_Latency {4} \
] [get_ips fp32_fma4]
generate_target all [get_ips fp32_fma4]
create_ip_run [get_ips fp32_fma4]
launch_runs fp32_fma4_synth_1 -jobs 2
wait_on_run fp32_fma4_synth_1
if {[get_property PROGRESS [get_runs fp32_fma4_synth_1]] ne "100%"} { error "FMA4 synthesis failed" }
open_run fp32_fma4_synth_1
report_utilization -file [file join $root gate0 fma4_util.txt]
puts "STAGE_OK native-fp32-fma4"
