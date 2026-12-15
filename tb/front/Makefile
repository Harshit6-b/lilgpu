LILGPU := $(abspath $(CURDIR)/../..)
SIM ?= verilator
TOPLEVEL_LANG = verilog
VERILOG_SOURCES = $(LILGPU)/rtl/gpu/lane_pcs.v
COCOTB_TOPLEVEL = lane_pcs
COCOTB_TEST_MODULES = test_lane_pcs
EXTRA_ARGS += -Wno-fatal
include $(shell cocotb-config --makefiles)/Makefile.sim
