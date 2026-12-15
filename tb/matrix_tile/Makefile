LILGPU := $(abspath $(CURDIR)/../..)
SIM ?= verilator
TOPLEVEL_LANG = verilog
VERILOG_SOURCES = $(LILGPU)/tb/matrix_tile/matrix_tile_top.v $(LILGPU)/rtl/gpu/matrix_tile.v $(LILGPU)/rtl/gpu/matrix_dot16.v $(LILGPU)/rtl/gpu/scratchpad.v $(LILGPU)/rtl/gpu/scratchpad_bank.v $(LILGPU)/rtl/gpu/sp_xbar.v $(LILGPU)/rtl/lane/fp_fma4_wrap.v $(LILGPU)/rtl/lane/fp_fma4_sim.sv
COCOTB_TOPLEVEL = matrix_tile_top
COCOTB_TEST_MODULES = test_matrix_tile
EXTRA_ARGS += -Wno-fatal $(LILGPU)/rtl/lane/fp_fma4_model.cpp
include $(shell cocotb-config --makefiles)/Makefile.sim
