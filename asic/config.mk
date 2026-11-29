# OpenROAD-Flow-Scripts configuration for the ASIC block. Run through
# asic/Makefile, which sets these up inside the Docker image.
export DESIGN_NICKNAME = otter
export DESIGN_NAME = otter_core_asic
export PLATFORM ?= nangate45

ROOT := $(abspath $(dir $(DESIGN_CONFIG))..)

# Everything in rtl.f except the memories and MMIO block, which stay outside.
export VERILOG_FILES = $(addprefix $(ROOT)/,$(filter-out rtl/mem/imem.sv rtl/mem/otter_memory_v1_07.sv rtl/mem/OTTER_MMIO.sv,$(shell grep '\.sv' $(ROOT)/rtl.f))) \
    $(ROOT)/asic/otter_core_asic.sv
export SYNTH_HDL_FRONTEND = slang
export VERILOG_DEFINES = -D OTTER_ASIC -D OTTER_ASIC_SYNTH

# The caches, register files and branch tables are built from flip-flops, not
# SRAM macros: their read timing and port counts do not match one-port macros.
export SYNTH_MEMORY_MAX_BITS = 16384

export SDC_FILE = $(ROOT)/asic/constraint.sdc
export CLOCK_PERIOD_NS ?= 10.0
export CORE_UTILIZATION ?= 40
export PLACE_DENSITY_LB_ADDON ?= 0.20
export TNS_END_PERCENT = 100
export GPL_PLACE_IOS = 1
