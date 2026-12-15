LILGPU := $(abspath $(CURDIR)/../..)
SIM ?= verilator
TOPLEVEL_LANG = verilog
VERILOG_SOURCES = $(LILGPU)/rtl/gpu/fp_sfu_wrap.v $(LILGPU)/rtl/gpu/fp_sfu_sim.sv
COCOTB_TOPLEVEL = fp_sfu_wrap
COCOTB_TEST_MODULES = test_fp_sfu
EXTRA_ARGS += -Wno-fatal $(LILGPU)/rtl/gpu/fp_sfu_model.cpp
include $(shell cocotb-config --makefiles)/Makefile.sim
