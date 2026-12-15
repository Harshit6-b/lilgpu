# Step 1: lane_execute vs a real ARM (unicorn).
#
#   make                 all tests (cond, shifter, alu, extras, random N=100000)
#   make cond            one test: cond | shifter | alu | extras | random
#   make random N=1000   fewer random instructions
#   make SEED=1234 ...   repeat an exact run (the seed is printed every run)
#   make WAVES=1 ...     also write a waveform: dump.fst -> gtkwave dump.fst
#   make clean

LILGPU := $(abspath $(CURDIR)/../..)
RTL    := $(LILGPU)/rtl/lane

SIM           ?= verilator
TOPLEVEL_LANG  = verilog
VERILOG_SOURCES = $(addprefix $(RTL)/,lane_execute.v shift_prep.v shift_rotate.v cond_check.v alu_decode.v alu.v alu_result.v)
COCOTB_TOPLEVEL     = lane_execute
COCOTB_TEST_MODULES = test_execute

# Lint warnings stay visible but don't stop the build.
EXTRA_ARGS += -Wno-fatal

# cocotb runs inside the simulator with the system Python; unicorn lives in the
# LiLGPU venv, so add the venv's packages and tb/common to the path.
export PYTHONPATH := $(LILGPU)/tb/common:$(LILGPU)/.venv/lib/python3.12/site-packages:$(PYTHONPATH)
export N SEED

# Waves: build a traced copy in its own folder; the run writes dump.fst here.
ifeq ($(WAVES),1)
  EXTRA_ARGS += --trace-fst --trace-structs
  SIM_ARGS   += --trace
  SIM_BUILD  ?= sim_build_waves
endif

include $(shell cocotb-config --makefiles)/Makefile.sim

TESTS := cond shifter alu extras random imm12
.PHONY: $(TESTS)
$(TESTS):
	$(MAKE) sim COCOTB_TESTCASE=test_$@
