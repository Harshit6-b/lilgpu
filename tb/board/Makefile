LILGPU := $(abspath $(CURDIR)/../..)
RTL := $(LILGPU)/rtl/lane
SIM ?= verilator
TOPLEVEL_LANG = verilog
VERILOG_SOURCES = $(wildcard $(RTL)/*.v) $(RTL)/fp_fma4_sim.sv $(LILGPU)/rtl/board/lane_axi.v
COCOTB_TOPLEVEL = lane_axi
COCOTB_TEST_MODULES = test_lane_axi
EXTRA_ARGS += -Wno-fatal -I$(RTL) $(RTL)/fp_fma4_model.cpp
export PYTHONPATH := $(LILGPU)/tb/common:$(LILGPU)/.venv/lib/python3.12/site-packages:$(PYTHONPATH)

sim: program

.PHONY: program
program:
	$(MAKE) -C $(LILGPU)/sw/lane_tests PROGRAM=t01_add

include $(shell cocotb-config --makefiles)/Makefile.sim
