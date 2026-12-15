LILGPU := $(abspath $(CURDIR)/../..)
SIM ?= verilator
TOPLEVEL_LANG = verilog
VERILOG_SOURCES = $(LILGPU)/rtl/gpu/sp_xbar.v $(LILGPU)/rtl/gpu/scratchpad_bank.v $(LILGPU)/rtl/gpu/scratchpad.v
COCOTB_TOPLEVEL = scratchpad
COCOTB_TEST_MODULES = test_scratchpad
EXTRA_ARGS += -Wno-fatal
include $(shell cocotb-config --makefiles)/Makefile.sim
