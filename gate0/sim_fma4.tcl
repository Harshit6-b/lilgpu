set root [file normalize [file join [file dirname [info script]] ..]]
open_project [file join $root gate0 fma4_project fp32_fma4_gate.xpr]
add_files -fileset sim_1 [file join $root gate0 tb_fma4.sv]
set_property top tb_fma4 [get_filesets sim_1]
launch_simulation -mode behavioral
run 200 ns
close_sim
puts "STAGE_OK native-fp32-fma4-sim"
