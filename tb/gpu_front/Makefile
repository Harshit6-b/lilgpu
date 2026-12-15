LILGPU := $(abspath $(CURDIR)/../..)
SIM ?= verilator
TOPLEVEL_LANG = verilog
VERILOG_SOURCES = $(LILGPU)/rtl/gpu/gpu_front.v $(LILGPU)/rtl/gpu/lane_pcs.v $(LILGPU)/rtl/gpu/kernel_mem.v $(LILGPU)/rtl/lane/warp_sched.v
COCOTB_TOPLEVEL = gpu_front
COCOTB_TEST_MODULES = test_gpu_front
EXTRA_ARGS += -Wno-fatal
include $(shell cocotb-config --makefiles)/Makefile.sim
