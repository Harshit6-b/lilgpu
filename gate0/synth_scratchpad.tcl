set root [file normalize [file join [file dirname [info script]] ..]]
read_verilog [list [file join $root rtl gpu sp_xbar.v] [file join $root rtl gpu scratchpad_bank.v] [file join $root rtl gpu scratchpad.v]]
synth_design -top scratchpad -part xc7z020clg484-1 -mode out_of_context
report_utilization -file [file join $root gate0 scratchpad_util.txt]
write_checkpoint -force [file join $root gate0 scratchpad_synth.dcp]
