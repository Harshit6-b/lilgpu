LILGPU := $(abspath $(CURDIR)/../..)
SIM ?= verilator
TOPLEVEL_LANG = verilog
VERILOG_SOURCES = $(LILGPU)/rtl/gpu/scratchpad_bank.v
COCOTB_TOPLEVEL = scratchpad_bank
COCOTB_TEST_MODULES = test_bank
EXTRA_ARGS += -Wno-fatal
include $(shell cocotb-config --makefiles)/Makefile.sim
