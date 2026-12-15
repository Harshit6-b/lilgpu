LILGPU := $(abspath $(CURDIR)/../..)
RTL := $(LILGPU)/rtl/lane
SIM ?= verilator
TOPLEVEL_LANG = verilog
VERILOG_SOURCES = mem_top.v $(RTL)/lane_mem.v $(RTL)/load_align.v
COCOTB_TOPLEVEL = mem_top
COCOTB_TEST_MODULES = test_mem
EXTRA_ARGS += -Wno-fatal
include $(shell cocotb-config --makefiles)/Makefile.sim
