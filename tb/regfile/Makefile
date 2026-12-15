LILGPU := $(abspath $(CURDIR)/../..)
SIM ?= verilator
TOPLEVEL_LANG = verilog
VERILOG_SOURCES = regfile_top.v $(LILGPU)/rtl/lane/regfile.v $(LILGPU)/rtl/lane/pc_mux.v
COCOTB_TOPLEVEL = regfile_top
COCOTB_TEST_MODULES = test_regfile
EXTRA_ARGS += -Wno-fatal
include $(shell cocotb-config --makefiles)/Makefile.sim
