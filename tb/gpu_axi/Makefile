LILGPU := $(abspath $(CURDIR)/../..)
RTL := $(LILGPU)/rtl/lane
SIM ?= verilator
TOPLEVEL_LANG = verilog
VERILOG_SOURCES = $(LILGPU)/rtl/board/gpu_axi.v $(LILGPU)/rtl/gpu/gpu_core_alu.v $(LILGPU)/rtl/gpu/gpu_front.v $(LILGPU)/rtl/gpu/lane_pcs.v $(LILGPU)/rtl/gpu/kernel_mem.v $(LILGPU)/rtl/gpu/gpu_execute_group.v $(LILGPU)/rtl/gpu/gpu_mem_replay.v $(LILGPU)/rtl/gpu/matrix_tile.v $(LILGPU)/rtl/gpu/matrix_dot16.v $(LILGPU)/rtl/gpu/scratchpad.v $(LILGPU)/rtl/gpu/sp_xbar.v $(LILGPU)/rtl/gpu/scratchpad_bank.v $(RTL)/warp_sched.v $(RTL)/decoder.v $(RTL)/lane_execute.v $(RTL)/mul_unit.v $(RTL)/fp_fma4_wrap.v $(RTL)/fp_fma4_sim.sv $(RTL)/shift_prep.v $(RTL)/shift_rotate.v $(RTL)/branch_unit.v $(RTL)/cond_check.v $(RTL)/alu_decode.v $(RTL)/alu.v $(RTL)/alu_result.v $(RTL)/regfile.v $(RTL)/fp_regfile.v $(RTL)/pc_mux.v
VERILOG_SOURCES += $(LILGPU)/rtl/gpu/fp_sfu_wrap.v $(LILGPU)/rtl/gpu/fp_sfu_sim.sv
COCOTB_TOPLEVEL = gpu_axi
COCOTB_TEST_MODULES = test_gpu_axi
EXTRA_ARGS += -Wno-fatal -I$(RTL) $(RTL)/fp_fma4_model.cpp $(LILGPU)/rtl/gpu/fp_sfu_model.cpp
include $(shell cocotb-config --makefiles)/Makefile.sim
