LILGPU := $(abspath $(CURDIR)/../..)
SIM ?= verilator
TOPLEVEL_LANG = verilog
VERILOG_SOURCES = $(LILGPU)/rtl/gpu/matrix_dot16.v
COCOTB_TOPLEVEL = matrix_dot16
COCOTB_TEST_MODULES = test_matrix_dot16
EXTRA_ARGS += -Wno-fatal
include $(shell cocotb-config --makefiles)/Makefile.sim
