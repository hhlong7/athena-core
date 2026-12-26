# Athena on SKY130 with LibreLane, in Docker. Native on Apple Silicon and x86.
#
#   make -C asic/sky130 pdk                      once: get the SKY130 files
#   make -C asic/sky130 smoke                    small example, full flow
#   make -C asic/sky130 synth                    Athena, synthesis only
#   make -C asic/sky130 size SIZES="25 20 15"    place it at several chip sizes
#   make -C asic/sky130 layout UTIL=15           take one size to GDS + signoff
#   make -C asic/sky130 run                      all of it at one size
#   make -C asic/sky130 run CLOCK_PERIOD_NS=30   another clock target
#   make -C asic/sky130 run STRATEGY="DELAY 4" TAG=delay4   synthesis recipe
#   make -C asic/sky130 run TO=OpenROAD.STAPrePNR   stop after a step
#   make -C asic/sky130 resume FROM=OpenROAD.GlobalRouting   continue a run
#
# resume starts from the last finished step's result, so FROM has to be the step
# after it. Repeating a finished step runs it on its own output (a second clock
# tree crashes the tool).
#
# Results land in asic/run/sky130/ (not tracked).
IMAGE := ghcr.io/librelane/librelane:3.0.19
PDK_HASH := 8afc8346a57fe1ab7934ba5a6056ea8b43078e71
ROOT := $(abspath $(CURDIR)/../..)
PDK_ROOT ?= $(HOME)/.ciel
CLOCK_PERIOD_NS ?= 40
# AREA 3 is the OpenROAD-Flow-Scripts recipe. LibreLane's default, AREA 0, was
# still running after 30 minutes on this design.
STRATEGY ?= AREA 3
TAG ?= clk$(CLOCK_PERIOD_NS)
# Percent of the core area the synthesized cells fill; lower is a bigger chip
# with more room for wires. At 40, global routing had not finished after 65
# minutes.
UTIL ?= 15
SIZES ?= 25 20 15
OUT := $(ROOT)/asic/run/sky130

# The memories and the MMIO block stay outside the chip block.
OUTSIDE := rtl/mem/imem.sv rtl/mem/otter_memory_v1_07.sv rtl/mem/OTTER_MMIO.sv
RTL = $(filter-out $(OUTSIDE),$(shell grep '\.sv' $(ROOT)/rtl.f)) asic/otter_core_asic.sv

DOCKER = docker run --rm --user $(shell id -u):$(shell id -g) -e HOME=/tmp -e PDK_ROOT=/pdk \
    -v $(PDK_ROOT):/pdk -v $(ROOT):/work -w /work/asic/run/sky130 $(IMAGE)
# The interim timing reports need over 7.5 GB and change nothing in the layout,
# so they are skipped; the final multi-corner timing still runs.
SKIP := $(foreach n,STAMidPNR STAMidPNR-1 STAMidPNR-2 STAMidPNR-3,--skip OpenROAD.$(n))
FLOW = $(DOCKER) librelane --run-tag $(TAG) $(SKIP) $(if $(TO),--to $(TO)) $(EXTRA)

.PHONY: pdk smoke synth size size-one layout run resume clean
pdk:
	mkdir -p $(PDK_ROOT) $(OUT)
	$(DOCKER) ciel enable --pdk-family sky130 $(PDK_HASH)

smoke:
	mkdir -p $(OUT)
	$(DOCKER) librelane --smoke-test

$(OUT)/config.yaml: config.yaml Makefile $(ROOT)/rtl.f FORCE
	mkdir -p $(OUT)
	{ cat config.yaml; echo "FP_CORE_UTIL: $(UTIL)"; echo "CLOCK_PERIOD: $(CLOCK_PERIOD_NS)"; \
	  echo "SYNTH_STRATEGY: $(STRATEGY)"; echo "VERILOG_FILES:"; \
	  for f in $(RTL); do echo "  - /work/$$f"; done; } > $@
FORCE:

synth:
	$(MAKE) run TAG=synth TO=OpenROAD.STAPrePNR

# Floorplan and placement only, from the synth run. Prints how many tiles need
# more wiring than they have, per placement pass, and the final congestion,
# which averages only the most crowded 0.5% and 1% of tiles. It compares sizes;
# global routing decides whether one fits.
size:
	for u in $(SIZES); do $(MAKE) size-one UTIL=$$u TAG=size$$u || exit 1; done
	@for u in $(SIZES); do echo "UTIL=$$u"; grep -hE 'overflowed tiles|final weighted' \
	  $(OUT)/runs/size$$u/*-openroad-globalplacement/*.log; done

size-one: $(OUT)/config.yaml
	$(FLOW) --overwrite --from OpenROAD.Floorplan --to OpenROAD.GlobalPlacement \
	  --with-initial-state runs/synth/12-openroad-staprepnr/state_out.json config.yaml

layout:
	$(MAKE) resume TAG=size$(UTIL) FROM=Odb.WriteVerilogHeader

run: $(OUT)/config.yaml
	$(FLOW) --overwrite config.yaml

resume: $(OUT)/config.yaml
	$(FLOW) --from $(FROM) config.yaml

clean:
	rm -rf $(OUT)
