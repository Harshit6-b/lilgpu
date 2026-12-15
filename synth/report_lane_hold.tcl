set root [file normalize [file join [file dirname [info script]] ..]]
set out [file join $root synth out_lane_top_8.000ns]
open_checkpoint [file join $out routed.dcp]
report_timing -delay_type min -max_paths 10 -file [file join $out hold_paths_prior_route.txt]
