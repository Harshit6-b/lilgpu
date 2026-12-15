LILGPU := $(abspath $(CURDIR)/../..)
SIM ?= verilator
TOPLEVEL_LANG = verilog
VERILOG_SOURCES = $(LILGPU)/rtl/gpu/gpu_mem_replay.v $(LILGPU)/rtl/gpu/scratchpad.v $(LILGPU)/rtl/gpu/sp_xbar.v $(LILGPU)/rtl/gpu/scratchpad_bank.v
COCOTB_TOPLEVEL = gpu_mem_replay
COCOTB_TEST_MODULES = test_gpu_mem_replay
EXTRA_ARGS += -Wno-fatal
include $(shell cocotb-config --makefiles)/Makefile.sim
