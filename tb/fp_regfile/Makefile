LILGPU := $(abspath $(CURDIR)/../..)
SIM ?= verilator
TOPLEVEL_LANG = verilog
VERILOG_SOURCES = $(LILGPU)/rtl/lane/fp_regfile.v
COCOTB_TOPLEVEL = fp_regfile
COCOTB_TEST_MODULES = test_fp_regfile
EXTRA_ARGS += -Wno-fatal
include $(shell cocotb-config --makefiles)/Makefile.sim
