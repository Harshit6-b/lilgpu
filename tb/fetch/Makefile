LILGPU := $(abspath $(CURDIR)/../..)
RTL := $(LILGPU)/rtl/lane
SIM ?= verilator
TOPLEVEL_LANG = verilog
VERILOG_SOURCES = fetch_top.v $(RTL)/warp_sched.v $(RTL)/pc_table.v
COCOTB_TOPLEVEL = fetch_top
COCOTB_TEST_MODULES = test_fetch
EXTRA_ARGS += -Wno-fatal
include $(shell cocotb-config --makefiles)/Makefile.sim
