LILGPU := $(abspath $(CURDIR)/../..)
SIM ?= verilator
TOPLEVEL_LANG = verilog
VERILOG_SOURCES = $(LILGPU)/rtl/lane/vfp_decode.v
COCOTB_TOPLEVEL = vfp_decode
COCOTB_TEST_MODULES = test_vfp_decode
EXTRA_ARGS += -Wno-fatal
include $(shell cocotb-config --makefiles)/Makefile.sim
