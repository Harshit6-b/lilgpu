# Measure distributed-RAM cost of an eight-warp, 32-register FP bank.
set root [file normalize [file join [file dirname [info script]] ..]]
create_project fp_regfile_gate [file join $root gate0 fp_regfile_project] -part xc7z020clg484-1 -force
add_files [file join $root rtl lane fp_regfile.v]
set_property top fp_regfile [current_fileset]
synth_design -top fp_regfile -part xc7z020clg484-1 -mode out_of_context
report_utilization -file [file join $root gate0 fp_regfile_util.txt]
puts "STAGE_OK native-fp32-register-file"
