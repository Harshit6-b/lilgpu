set root [file normalize [file join [file dirname [info script]] ..]]
set out [file join $root gate0 sfu_ip_project]
create_project fp32_sfu $out -part xc7z020clg484-1 -force
foreach {module operation} {
    fp32_exp Exponential
    fp32_recip Reciprocal
    fp32_rsqrt Rec_Square_Root
} {
    create_ip -name floating_point -vendor xilinx.com -library ip \
        -module_name $module -dir [file join $root rtl ip]
    set_property -dict [list \
        CONFIG.Operation_Type $operation \
        CONFIG.A_Precision_Type {Single} \
        CONFIG.Result_Precision_Type {Single} \
        CONFIG.Flow_Control {NonBlocking} \
        CONFIG.Has_RESULT_TREADY {false} \
        CONFIG.C_Rate {1} \
    ] [get_ips $module]
    generate_target all [get_ips $module]
}
puts "STAGE_OK sfu-ip"
