    .syntax unified
    .arm
    .fpu vfpv4
    .text
    .global fp_encoding_probe
fp_encoding_probe:
    vfma.f32 s0, s14, s15
    vfma.f32 s1, s2, s3
    vfma.f32 s31, s30, s29
    vldr s0, [pc, #20]
    vldr s1, [r4, #12]
    vstr s31, [r5, #-16]
    vldmia r0!, {s14}
    vldmia r3!, {s31}
    vstmia r0!, {s15}
    vstmia r7!, {s30}
    bx lr
