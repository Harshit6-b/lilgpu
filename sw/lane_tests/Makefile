CC := clang
OBJCOPY := llvm-objcopy
PROGRAM ?= t01_add
CFLAGS := --target=armv7a-none-eabi -marm -march=armv7-a -mno-unaligned-access -ffreestanding -fno-builtin -fno-exceptions -O1
ifneq ($(filter $(PROGRAM),t07_fp t08_fp_mem t09_fp_c),)
CFLAGS += -mfpu=vfpv4-d16 -mfloat-abi=softfp -ffp-contract=fast
endif
LDFLAGS := -fuse-ld=lld -nostdlib -Wl,-T,lane.ld -Wl,--no-gc-sections

all: $(PROGRAM).elf $(PROGRAM).bin $(PROGRAM).hex

$(PROGRAM).elf: crt0.S $(PROGRAM).c lane.ld
	$(CC) $(CFLAGS) $(LDFLAGS) crt0.S $(PROGRAM).c -o $@

$(PROGRAM).bin: $(PROGRAM).elf
	$(OBJCOPY) -O binary $< $@

$(PROGRAM).hex: $(PROGRAM).bin bin_to_hex.py
	python3 bin_to_hex.py $< $@

clean:
	rm -f *.elf *.bin *.hex

.PHONY: all clean
