# ASIC Implementation Plan

The core already runs on an FPGA (Zybo Z7-20, 35.7 MHz). This plan takes the
same RTL through an open-source chip flow, from synthesis to a routed layout
(GDS), to measure what an FPGA cannot: area in mm², power, and clock speed as a
standard-cell design, and how the design's size choices trade against IPC.

It is an implementation study. Nothing is manufactured, and results from an
open library are not sign-off quality. Every number is reported with the
library it came from (NanGate45 is a 45 nm educational library), because
results from different libraries are not comparable.

How to run the flow and the current numbers: [asic/README.md](../asic/README.md).

## Tools

| Step | Tool | FPGA equivalent |
| --- | --- | --- |
| Synthesis | Yosys (slang frontend for SystemVerilog) | Vivado synthesis |
| Static timing analysis | OpenSTA | Report Timing Summary |
| Floorplan, placement, clock tree, routing | OpenROAD | Vivado implementation |
| Layout output | GDS (viewable in KLayout) | Bitstream |
| Constraints | SDC (`asic/constraint.sdc`) | XDC |

All of them come in the OpenROAD-Flow-Scripts Docker image
(`openroad/orfs`), driven by `asic/Makefile`. The image has no Apple Silicon
build, so on a Mac it runs under x86 emulation and is slower.

## Status

| Phase | What | Status |
| --- | --- | --- |
| 0 | Make the RTL ASIC-ready | Done |
| 1 | Synthesis and first timing | Done |
| 3 | Physical design on NanGate45 (place and route) | Done |
| 3b | SKY130 layout with DRC, LVS and multi-corner timing | DRC and LVS pass; antennas and timing left |
| 2 | Timing optimization | After SKY130 |
| 4 | Design space sweep | Not started |
| 5 | Automation and writeup | Partly started |

Phase 3 runs before Phase 2 on purpose: before placement there are no wire
delays, so the synthesis timing can point at the wrong paths. One routed run
shows the real worst paths, and Phase 2 then fixes those.

## Phase 0: ASIC-ready RTL (done)

- **Memories outside the block.** `OTTER_ASIC` turns the two instruction
  memories and the data memory (with the MMIO block) into ports, 735 pins in
  all, with the same timing as the instances they replace. The top is
  `asic/otter_core_asic.sv`, which ties off the FPGA-only ports (host program
  loading, IO bus).
- **No simulation-only code in synthesis.** `OTTER_ASIC_SYNTH` also drops the
  `initial` blocks (register files, branch table, ROB banks) and the `$fatal`
  checks. Those registers then power up unknown, as the RISC-V spec allows.
- **Storage stays in flip-flops**, not SRAM macros: the caches read their data in
  the same cycle as the tag lookup, and the register files have four read and
  two write ports. One-port macros with a clocked read would change the
  pipeline and the IPC.
- **Verified.** `tb/tb_core.sv` puts the same memories around the block in
  `OTTER_ASIC` mode. Both builds matched Spike on 214 lockstep programs and
  passed 23 of 23 regression tests with the same cycle counts. The FPGA build
  defines neither macro and is unchanged.

## Phase 1: synthesis and first timing (done)

NanGate45, typical corner, 10 ns clock target:

| Metric | Value |
| --- | --- |
| Cell area | 0.372 mm² |
| Cells | 209,464 |
| Flip-flops | 26,725 |
| Estimated maximum clock | about 237 MHz, before wires and clock tree |
| Worst path | ROB head tag to the load/store unit, 70 logic levels |

All of the worst paths but one start at the reorder buffer head, the same limit
Vivado found on the FPGA. Area by module (from a hierarchical run): reservation
stations and memory queue 25%, L1 caches 23%, reorder buffer 11%, register
files 7%, branch predictor 6%, rename table 6%, FP units 5%, CSR file 5%.

## Phase 3: physical design on NanGate45 (done)

```bash
make -C asic floorplan
make -C asic place
make -C asic cts
make -C asic route
make -C asic finish
```

Steps:

1. Floorplan at 40% core utilization (`CORE_UTILIZATION` in `asic/config.mk`),
   with the 735 pins placed by the tool.
2. Placement, clock tree synthesis, routing.
3. Post-route timing, power, and IR drop reports; DRC on the routed design.
4. A layout image for the README.

Done when: the design routes with no DRC violations, and the post-route clock,
area, and power are recorded in `asic/README.md`.

Risks:

- **Memory.** Less than feared: the run peaked at 2.3 GB through clock tree
  synthesis.
- **Run time.** Synthesis alone takes about 17 minutes under emulation; expect
  hours for place and route.
- **Disk.** The image is 6 GB and each run adds more; keep at least 20 GB free.
- **Congestion.** If routing fails, lower `CORE_UTILIZATION` (a larger die).

Result: routed with 0 routing violations and timing met at 100 MHz (typical
corner). Numbers are in [asic/README.md](../asic/README.md).

## Phase 3b: SKY130 layout and signoff (in progress)

NanGate45 cannot be manufactured, and the flow has no LVS rules for it. SKY130 is
a real 130 nm process with open rules, so the same RTL goes through it with
LibreLane (`asic/sky130/`). Expect cells about 4.5 times larger and a slower
clock; results are not comparable with NanGate45.

Done when, on the final layout: Magic and KLayout DRC, Netgen LVS and the antenna
check are clean, and setup and hold are met at every corner.

First complete run, 2026-12-25: DRC and LVS pass, and setup and hold are met at 25 MHz at
the typical corner. Left: antenna repair, slew and capacitance limits, two hold
paths at the fast corner, and the slow corner, which needs about 18 MHz. Numbers
are in [asic/README.md](../asic/README.md#layout-sky130).

## Gate-level simulation

Run the lockstep and regression tests on the synthesized netlist, with the
SKY130 cell models, to show the gates behave like the RTL. The registers,
branch table and ROB banks have no power-up value in this build, so the test
bench has to load the same initial values the FPGA build uses before reset
ends. Done when: the directed lockstep programs match Spike on the netlist.

## Phase 2: timing optimization

The loop is the one used for FPGA timing closure
([TIMING_CLOSURE_PLAN.md](TIMING_CLOSURE_PLAN.md)):

1. `make -C asic sta` (or the post-route report) for the worst paths.
2. Change the RTL on that path: pipeline it, narrow a comparison, or
   restructure the selection logic.
3. Spike lockstep, regression, and cycle counts (IPC), as for every RTL change.
4. Re-run the flow and log the result.

Each change gets a row in a log in `asic/README.md`:

| Change | Clock (MHz) | WNS / TNS (ns) | Area (mm²) | CoreMark IPC |
| --- | --- | --- | --- | --- |

A faster clock that costs IPC is only a win if IPC × clock goes up. The first
target is the ROB head path.

## Phase 4: design space sweep

Sweep the sizes the RTL already exposes and measure each configuration:

| Parameter | Values | Where |
| --- | --- | --- |
| Reorder buffer entries | 8, 16, 32 | `ROB_SIZE`, `TAG_BITS` in `rtl/pkg/ooo_pkg.sv`; 32 needs RTL changes first (the ROB's occupancy counters are 5 bits) |
| ALU station entries | 4, 8 | `RS_ALU` in `rtl/core/otter_mcu_ooo.sv` |
| L1 cache lines | 8, 16, 32 | cache `LINES` |

For each one: IPC from simulation (FreeRTOS + CoreMark), and clock, area and
power from the flow. To keep run times reasonable, sweep after synthesis or
placement and fully route only the two or three best configurations. Plot
performance (IPC × clock) against area and power. The caches are fully
associative by design, so the sweep varies their size, not their
associativity.

## Phase 5: automation and writeup

- One command that runs a configuration end to end.
- A Python script that pulls the numbers from the reports into one results
  table (`asic/path_summary.py` already summarizes the timing paths).
- `asic/README.md`: the results table, the timing log, the sweep plots, and the
  layout image.

## Claims

Only claim what has been run. Post-synthesis numbers have no wires and are
labeled pre-layout. Don't call the design DRC clean, or quote a post-route
clock, until the routed run shows it, and name the library with every number.
