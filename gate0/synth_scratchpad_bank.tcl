set root [file normalize [file join [file dirname [info script]] ..]]
read_verilog [file join $root rtl gpu scratchpad_bank.v]
synth_design -top scratchpad_bank -part xc7z020clg484-1 -mode out_of_context
report_utilization -file [file join $root gate0 scratchpad_bank_util.txt]
write_checkpoint -force [file join $root gate0 scratchpad_bank_synth.dcp]
