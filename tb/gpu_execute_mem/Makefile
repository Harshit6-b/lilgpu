LILGPU := $(abspath $(CURDIR)/../..)
RTL := $(LILGPU)/rtl/lane
SIM ?= verilator
TOPLEVEL_LANG = verilog
VERILOG_SOURCES = $(LILGPU)/rtl/gpu/gpu_execute_group.v $(RTL)/decoder.v $(RTL)/lane_execute.v $(RTL)/mul_unit.v $(RTL)/fp_fma4_wrap.v $(RTL)/fp_fma4_sim.sv $(RTL)/shift_prep.v $(RTL)/shift_rotate.v $(RTL)/branch_unit.v $(RTL)/cond_check.v $(RTL)/alu_decode.v $(RTL)/alu.v $(RTL)/alu_result.v
COCOTB_TOPLEVEL = gpu_execute_group
COCOTB_TEST_MODULES = test_gpu_execute_mem
EXTRA_ARGS += -Wno-fatal -I$(RTL) $(RTL)/fp_fma4_model.cpp
include $(shell cocotb-config --makefiles)/Makefile.sim
