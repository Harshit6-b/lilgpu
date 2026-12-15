# Run an existing Qwen prompt payload with a QWEN_PROMPT ELF.
# Required environment: LILGPU_BOARD_APP, QWEN_LAYERS, QWEN_PROMPT, QWEN_OUTPUT.
set nm [file join [file dirname [lindex [auto_execok xsdb] 0]] .. .. gnu aarch32 lin gcc-arm-none-eabi bin arm-none-eabi-nm]
if {[info exists ::env(LILGPU_ARM_NM)]} { set nm $::env(LILGPU_ARM_NM) }
set symbols [exec $nm --defined-only $::env(LILGPU_BOARD_APP)]
if {![regexp -line {^([[:xdigit:]]+) [Tt] main$} $symbols -> addr]} {
    error "missing main symbol in prompt ELF"
}
set prompt_main 0x$addr
foreach symbol {
    qwen_layers_progress qwen_layers_status qwen_dot_errors
    qwen_tokens_completed qwen_vocab_groups qwen_logits qwen_greedy
} {
    if {![regexp -line [format {^([[:xdigit:]]+) [Bb] %s$} $symbol] $symbols -> addr]} {
        error "missing symbol $symbol in prompt ELF"
    }
    set $symbol 0x$addr
}
set generate [expr {[info exists ::env(QWEN_GENERATE)] && $::env(QWEN_GENERATE) eq "1"}]
if {$generate} {
    foreach symbol {qwen_generated_tokens qwen_generated_count qwen_embedding_request} {
        if {![regexp -line [format {^([[:xdigit:]]+) [Bb] %s$} $symbol] $symbols -> addr]} {
            error "missing symbol $symbol in generation ELF"
        }
        set $symbol 0x$addr
    }
}

proc open_payload {path} {
    set payload [open $path rb]
    fconfigure $payload -translation binary
    return $payload
}

set prompt_file [open_payload $::env(QWEN_PROMPT)]
set header [read $prompt_file 8]
close $prompt_file
if {[binary scan $header ii magic prompt_tokens] != 2} { error "missing Qwen prompt header" }
set slots [expr {$magic == 0x51575032 ? 32 : $prompt_tokens}]
if {($magic != 0x51575031 && $magic != 0x51575032) ||
    $prompt_tokens < 1 || $prompt_tokens > 32 ||
    [file size $::env(QWEN_PROMPT)] != 8 + $slots * 896 * 4 + 151936 * 28 * 34 ||
    [file size $::env(QWEN_LAYERS)] != 201567232} {
    error "invalid Qwen layer or prompt payload"
}

proc select_apu {} {
    targets -set -nocase -filter {name =~ "APU*"}
}

proc select_a9 {} {
    targets -set -nocase -filter {name =~ "*A9*#0"}
}

proc payload_matches {path base {start 0}} {
    set size [file size $path]
    set payload [open_payload $path]
    try {
        foreach offset [list $start [expr {(($size + $start) / 2) & ~3}] [expr {$size - 16}]] {
            seek $payload $offset
            binary scan [read $payload 16] i* sample
            set actual [mrd -force -value [expr {$base + $offset}] 4]
            foreach expected $sample observed $actual {
                if {($expected & 0xffffffff) != $observed} { return 0 }
            }
        }
    } finally {
        close $payload
    }
    return 1
}

proc stage_payload {path base {prefix_bytes 0}} {
    select_apu
    if {[info exists ::env(QWEN_REUSE_DDR)] && $::env(QWEN_REUSE_DDR) eq "1" &&
        [payload_matches $path $base $prefix_bytes]} {
        if {$prefix_bytes} {
            set prefix [file tempfile prefix_path]
            try {
                fconfigure $prefix -translation binary
                set payload [open_payload $path]
                try {
                    puts -nonewline $prefix [read $payload $prefix_bytes]
                } finally {
                    close $payload
                }
            } finally {
                close $prefix
            }
            try {
                select_a9
                dow -data $prefix_path $base
                select_apu
                if {![payload_matches $prefix_path $base]} { error "prompt embeddings failed DDR readback" }
            } finally {
                file delete $prefix_path
            }
        }
        puts "Reusing packed weights already in DDR"
        return
    }
    puts "Staging $path ([file size $path] bytes) in DDR at $base"
    flush stdout
    select_a9
    dow -data $path $base
    select_apu
    if {![payload_matches $path $base]} { error "DDR samples differ after loading $path" }
}

proc lilgpu_before_start {} {
    global magic generate
    stage_payload $::env(QWEN_LAYERS) 0x10000000
    set prefix_bytes [expr {$magic == 0x51575032 ? 8 + 32 * 896 * 4 : 0}]
    # Align the padded payload's vocabulary with the existing five-token upload.
    set prompt_base [expr {$prefix_bytes ? "0x1cfe8600" : "0x1d000000"}]
    stage_payload $::env(QWEN_PROMPT) $prompt_base $prefix_bytes
    if {$prefix_bytes} {
        foreach key {QWEN_LAYERS_CRC QWEN_PROMPT_CRC} {
            if {![info exists ::env($key)] || ![regexp {^0x[[:xdigit:]]{8}$} $::env($key)]} {
                error "missing or invalid $key for DDR integrity check"
            }
        }
        mwr -force 0x1cfe85f0 0x51575032
        mwr -force 0x1cfe85f4 $::env(QWEN_LAYERS_CRC)
        mwr -force 0x1cfe85f8 $::env(QWEN_PROMPT_CRC)
        puts "Checking packed model data in DDR before inference"
    }
    select_a9
    foreach symbol {qwen_layers_progress qwen_layers_status qwen_tokens_completed qwen_vocab_groups} {
        mwr [set ::$symbol] 0
    }
    if {$generate} {
        foreach symbol {qwen_generated_count qwen_embedding_request} {
            mwr [set ::$symbol] 0
        }
        select_apu
        mwr -force 0x0ff00e00 0
        select_a9
    }
}

proc lilgpu_after_start {} {
    global prompt_tokens qwen_layers_progress qwen_layers_status qwen_tokens_completed
    global qwen_vocab_groups qwen_dot_errors qwen_greedy qwen_logits prompt_main generate
    global qwen_generated_tokens qwen_generated_count qwen_embedding_request
    select_apu
    set last {}
    set start [clock milliseconds]
    set last_progress $start
    set resumed_main 0
    set emitted 0
    set supplied 0
    set deadline [expr {$start + 3600000}]
    while {[clock milliseconds] < $deadline} {
        set status [lindex [mrd -force -value $qwen_layers_status] 0]
        set tokens [lindex [mrd -force -value $qwen_tokens_completed] 0]
        set layer [lindex [mrd -force -value $qwen_layers_progress] 0]
        set groups [lindex [mrd -force -value $qwen_vocab_groups] 0]
        set generated 0
        if {$generate} {
            set generated [lindex [mrd -force -value $qwen_generated_count] 0]
            if {$generated < $emitted || $generated > 10} { error "invalid output token count" }
            while {$emitted < $generated} {
                set token [lindex [mrd -force -value [expr {$qwen_generated_tokens + $emitted * 4}]] 0]
                incr emitted
                puts "Qwen generated token $token"
                flush stdout
            }
            set request [lindex [mrd -force -value $qwen_embedding_request] 0]
            if {$request > $supplied && $status == 0} {
                if {$request != $supplied + 1 || $request > $emitted || $request >= 10} {
                    error "invalid generated-token embedding request"
                }
                set token [lindex [mrd -force -value [expr {$qwen_generated_tokens + ($request - 1) * 4}]] 0]
                puts "Qwen needs embedding $token"
                flush stdout
                if {[gets stdin path] < 0} {
                    error "missing generated-token embedding reply"
                }
                if {$path eq "STOP"} {
                    mwr -force -bypass-cache-sync 0x0ff00e08 1
                } else {
                    if {[gets stdin crc] < 0 || [file size $path] != 3584 ||
                        ![regexp {^0x[[:xdigit:]]{8}$} $crc]} {
                        error "invalid generated-token embedding reply"
                    }
                    mwr -force -bypass-cache-sync -bin -file $path 0x0ff00000 896
                    mwr -force -bypass-cache-sync 0x0ff00e04 $crc
                    mwr -force -bypass-cache-sync 0x0ff00e08 0
                }
                mwr -force -bypass-cache-sync 0x0ff00e00 $request
                set supplied $request
            }
        }
        set progress [list $tokens $layer $groups $generated]
        if {$progress ne $last} {
            puts "Prompt tokens $tokens/$prompt_tokens, layers $layer/24, vocabulary groups $groups/28, output tokens $generated"
            flush stdout
            set last $progress
            set last_progress [clock milliseconds]
        }
        if {$status == 0x5157414c} {
            set dots [mrd -force -value $qwen_dot_errors 7]
            if {$tokens != $prompt_tokens || $groups != 28 || [lindex $dots 0] != 0} {
                error "prompt verification failed, integer dot diagnostics: $dots"
            }
            set elapsed [expr {([clock milliseconds] - $start) / 1000.0}]
            set token [lindex [mrd -force -value $qwen_greedy] 0]
            mrd -force -bin -file $::env(QWEN_OUTPUT) $qwen_logits 151936
            puts "Qwen greedy token $token, integer dot mismatches [lindex $dots 0], elapsed ${elapsed}s"
            return
        }
        if {$status == 9 || $status == 10} {
            error "DDR integrity check failed, status $status. Retry to reload model weights."
        }
        if {$status != 0} { error "Qwen prompt failed, status $status" }
        if {[clock milliseconds] - $last_progress > 15000 &&
            [regexp {Cortex-A9 MPCore #0 \(Breakpoint\)} [targets]]} {
            select_a9
            if {!$resumed_main && $progress eq {0 0 0 0} &&
                [regexp {pc:\s+(?:0x)?([[:xdigit:]]+)} [rrd pc] -> pc] &&
                [scan $pc %x] == $prompt_main} {
                puts "Continuing past the launch breakpoint at Qwen main"
                flush stdout
                con
                select_apu
                set resumed_main 1
                set last_progress [clock milliseconds]
                continue
            }
            error "A9 core 0 is paused at a breakpoint. Stop the Vitis debug session before submitting another browser prompt."
        }
        after 1000
    }
    error "Qwen prompt timed out"
}

if {[info exists ::env(QWEN_REUSE_DDR)] && $::env(QWEN_REUSE_DDR) eq "1"} {
    # Keep the trained DDR controller and programmed fabric for the follow-up run.
    connect
    select_apu
    if {[lindex [mrd -force -value 0x43c00000] 0] != 0x4c475055} {
        error "warm launch requires the LiLGPU bitstream already running"
    }
    select_a9
    catch {stop}
    rst -processor
    dow $::env(LILGPU_BOARD_APP)
    lilgpu_before_start
    con
    lilgpu_after_start
    disconnect
} else {
    source [file join [file dirname [file normalize [info script]]] run_gpu_board.tcl]
}
