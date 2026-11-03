# Run the ASIC flow in the OpenROAD-Flow-Scripts Docker image (Docker running;
# no native Apple Silicon image, so it runs x86 under emulation).
#
#   make -C asic synth                      synthesis, NanGate45, 10 ns clock
#   make -C asic synth CLOCK_PERIOD_NS=8    another clock target
#   make -C asic sta                        timing report of the last synthesis
#   make -C asic clean
#
# Results land in asic/run/ (not tracked).
IMAGE := openroad/orfs:latest
ROOT := $(abspath $(CURDIR)/..)
CLOCK_PERIOD_NS ?= 10.0
PLATFORM ?= nangate45

ORFS = docker run --rm --platform linux/amd64 -v $(ROOT):/work -w /OpenROAD-flow-scripts/flow \
    $(IMAGE) bash -lc 'source /OpenROAD-flow-scripts/env.sh >/dev/null; \
    make DESIGN_CONFIG=/work/asic/config.mk WORK_HOME=/work/asic/run \
    PLATFORM=$(PLATFORM) CLOCK_PERIOD_NS=$(CLOCK_PERIOD_NS) FLOW_VARIANT=$(FLOW_VARIANT) $(EXTRA) $(1)'

# Timing report for a finished stage: make -C asic sta STAGE=1_synth
STAGE ?= 1_synth
FLOW_VARIANT ?= base
RESULTS = /work/asic/run/results/$(PLATFORM)/otter/$(FLOW_VARIANT)

.PHONY: synth floorplan place cts route finish clean sta
sta:
	docker run --rm --platform linux/amd64 -v $(ROOT):/work $(IMAGE) bash -lc 'source /OpenROAD-flow-scripts/env.sh >/dev/null; \
	ODB=$(RESULTS)/$(STAGE).odb SDC=$(RESULTS)/$(STAGE).sdc PATHS=/work/asic/run/paths_$(STAGE).txt \
	openroad -no_splash -exit /work/asic/report_timing.tcl'
	python3 path_summary.py run/paths_$(STAGE).txt

synth floorplan place cts route finish:
	$(call ORFS,$@)

clean:
	rm -rf run
