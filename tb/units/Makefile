LILGPU := $(abspath $(CURDIR)/../..)
RTL := $(LILGPU)/rtl/lane
UNIT ?= branch_unit
SIM ?= verilator
SIM_BUILD = sim_build_$(UNIT)
TOPLEVEL_LANG = verilog
VERILOG_SOURCES = $(RTL)/$(UNIT).v $(RTL)/cond_check.v
COCOTB_TOPLEVEL = $(UNIT)
COCOTB_TEST_MODULES = test_$(UNIT)
EXTRA_ARGS += -Wno-fatal -I$(RTL)
include $(shell cocotb-config --makefiles)/Makefile.sim

.PHONY: all_units
all_units:
	$(MAKE) sim UNIT=branch_unit
	$(MAKE) sim UNIT=mul_unit
	$(MAKE) sim UNIT=writeback
