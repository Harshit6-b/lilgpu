LILGPU := $(abspath $(CURDIR)/../..)
RTL := $(LILGPU)/rtl/lane

SIM ?= verilator
TOPLEVEL_LANG = verilog
VERILOG_SOURCES = $(RTL)/decoder.v
COCOTB_TOPLEVEL = decoder
COCOTB_TEST_MODULES = test_decoder
EXTRA_ARGS += -I$(RTL) -Wno-fatal

export PYTHONPATH := $(LILGPU)/tb/common:$(LILGPU)/.venv/lib/python3.12/site-packages:$(PYTHONPATH)

include $(shell cocotb-config --makefiles)/Makefile.sim
