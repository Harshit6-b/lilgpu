# Inspect the installed Floating Point IP parameters for the actual Vivado version.
set root [file normalize [file join [file dirname [info script]] ..]]
set out [file join $root gate0 vivado]
file mkdir $out
create_project fp_probe $out -part xc7z020clg484-1 -force
create_ip -name floating_point -vendor xilinx.com -library ip -module_name fp32_fma
report_property [get_ips fp32_fma] -file [file join $root gate0 fp32_fma_properties.txt]
puts "STAGE_OK probe"
