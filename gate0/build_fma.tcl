# Native FP32 FMA feasibility probe for XC7Z020; no model-specific arithmetic.
set root [file normalize [file join [file dirname [info script]] ..]]
set out [file join $root gate0 fma_project]
file mkdir $out
create_project fp32_gate $out -part xc7z020clg484-1 -force
create_ip -name floating_point -vendor xilinx.com -library ip -module_name fp32_fma
set_property -dict [list \
    CONFIG.Operation_Type {FMA} \
    CONFIG.A_Precision_Type {Single} \
    CONFIG.Result_Precision_Type {Single} \
    CONFIG.Flow_Control {NonBlocking} \
    CONFIG.Has_RESULT_TREADY {false} \
    CONFIG.C_Rate {1} \
    CONFIG.Maximum_Latency {false} \
    CONFIG.C_Latency {8} \
] [get_ips fp32_fma]
generate_target all [get_ips fp32_fma]
create_ip_run [get_ips fp32_fma]
launch_runs fp32_fma_synth_1 -jobs 2
wait_on_run fp32_fma_synth_1
if {[get_property PROGRESS [get_runs fp32_fma_synth_1]] ne "100%"} { error "FMA synthesis failed" }
open_run fp32_fma_synth_1
report_utilization -file [file join $root gate0 fma_util.txt]
puts "STAGE_OK native-fp32-fma"
