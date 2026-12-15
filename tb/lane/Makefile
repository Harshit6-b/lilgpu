LILGPU := $(abspath $(CURDIR)/../..)
RTL := $(LILGPU)/rtl/lane
PROGRAM ?= t01_add
SIM ?= verilator
TOPLEVEL_LANG = verilog
VERILOG_SOURCES = $(wildcard $(RTL)/*.v) $(RTL)/fp_fma4_sim.sv
COCOTB_TOPLEVEL = lane_top
COCOTB_TEST_MODULES = test_lane
EXTRA_ARGS += -Wno-fatal -I$(RTL) $(RTL)/fp_fma4_model.cpp
export PROGRAM
export PYTHONPATH := $(LILGPU)/tb/common:$(LILGPU)/.venv/lib/python3.12/site-packages:$(PYTHONPATH)

program.hex: FORCE
	$(MAKE) -C $(LILGPU)/sw/lane_tests PROGRAM=$(PROGRAM)
	cp $(LILGPU)/sw/lane_tests/$(PROGRAM).hex $@

sim: program.hex

include $(shell cocotb-config --makefiles)/Makefile.sim

.PHONY: all_programs
all_programs:
	@for p in t01_add t02_branch t03_mem t04_mul t05_call t06_switch t07_fp t08_fp_mem t09_fp_c; do \
	  $(MAKE) sim PROGRAM=$$p || exit 1; \
	done

.PHONY: FORCE
FORCE:
