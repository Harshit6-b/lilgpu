.syntax unified
.arm
.global _start
.type _start, %function
_start:
    ldr sp, =0x00003ffc
    bl main
    udf #0
