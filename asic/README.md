# ASIC flow

The Athena core (with its caches) through an RTL-to-layout flow using open tools:
[OpenROAD-Flow-Scripts](https://github.com/The-OpenROAD-Project/OpenROAD-flow-scripts)
(Yosys, OpenROAD, OpenSTA) on the NanGate45 45 nm educational library. The phases and what is left: [docs/ASIC_PLAN.md](../docs/ASIC_PLAN.md).
This is an implementation study: nothing is manufactured, and open-library results are
not sign-off quality.

The NanGate45 flow is finished through a routed layout (results below). The same
RTL has also been through SKY130, a manufacturable 130 nm process, to a layout that
passes DRC and LVS; antenna repair and the slow corner are left: see [SKY130](#sky130).

## Running it

Needs Docker. The image has no Apple Silicon build, so it runs under x86
emulation there.

```bash
make -C asic synth                    # synthesis, 10 ns clock target
make -C asic sta                      # timing report and module-pair summary
make -C asic synth CLOCK_PERIOD_NS=8  # another clock target
```

Results land in `asic/run/` (not tracked).

## What is in the block

`otter_core_asic.sv` is the top: the core and caches. The two instruction
memories, data memory and MMIO block stay outside and connect through 735 pins
at the same timing as the instances they replace, which keeps a behavioral
memory usable around the block.

- `OTTER_ASIC` moves the memories out to ports. `tb/tb_core.sv` puts the same
  memories around the block in this mode, so lockstep and regression run on it.
- `OTTER_ASIC_SYNTH` also drops `initial` blocks and simulation checks, which a
  chip cannot have. The registers, branch tables and ROB banks then power up
  unknown, as the RISC-V spec allows for registers, so a gate-level simulation
  has to initialize them the way the FPGA build does.

The FPGA build defines neither and is unchanged. Storage is flip-flops, not SRAM
macros: the caches read in the same cycle as the tag lookup and the register
files have four read ports, which one-port macros do not match.

## Results

### Routed layout, NanGate45

Full flow, typical corner, 10 ns target (100 MHz):

| | Synthesis | Placement | Clock tree | Final, routed wires |
| --- | --- | --- | --- | --- |
| Setup slack | +5.79 ns | +5.45 ns | +5.42 ns | **+5.40 ns** |
| Hold slack | - | - | +0.09 ns | **+0.09 ns** |
| Estimated maximum clock | 237 MHz | 220 MHz | 219 MHz | **217 MHz** |

- Timing is met at 100 MHz. 217 MHz is an estimate from that run's slack; no run
  has targeted it.
- The router finished with 0 design rule violations. That covers the routing
  only: full-layout DRC, LVS and antenna checks were not run on NanGate45.
- Power is about 41 mW at 100 MHz with the tool's default activity, not a real
  program's.

### Synthesis, NanGate45

Typical corner, 10 ns target (2026-11-02):

| Metric | Value |
| --- | --- |
| Cell area | 0.372 mm² |
| Cells | 209,464 |
| Flip-flops | 26,725 (32% of the area) |
| Worst slack at 10 ns | +5.79 ns |
| Estimated maximum clock | about 237 MHz, before wires and clock tree |
| Worst path | `OTTER_ROB` head tag to `OTTER_LSU`, 70 levels |

That clock is optimistic: there are no wire delays until placement and the clock
is ideal, so expect it to fall after place and route. The worst paths all start
at the ROB head, the same limit Vivado found on the FPGA
([docs/TIMING_CLOSURE_PLAN.md](../docs/TIMING_CLOSURE_PLAN.md)). MUX2 cells are
31% of the area. Many are probably flip-flop write enables and storage read
muxes, which clock gating could partly reduce; this has not been measured.

Area by module, from a hierarchical synthesis (0.451 mm² total, larger than flat
because optimization stops at module boundaries, so compare shares, not sizes):

| Block | Share |
| --- | ---: |
| Reservation stations and memory queue | 25% |
| L1 caches (I + D) | 23% |
| Reorder buffer | 11% |
| Load/store logic and store buffer (without cache and queue) | 3% |
| Register files (integer + FP) | 7% |
| Branch predictor | 6% |
| Rename table | 6% |
| CSR file | 5% |
| FP units | 5% |
| Integer multiplier, divider, ALUs | 3% |

The remaining 8% is the logic in the core's top level and small blocks.

## SKY130

[LibreLane](https://github.com/librelane/librelane), the successor to OpenLane,
takes the same RTL to GDS on SKY130 (`sky130_fd_sc_hd` cells) and then runs DRC
(Magic and KLayout), LVS (Netgen), antenna checks, and timing over slow, typical
and fast corners. Needs Docker; the image is native on Apple Silicon and x86.

```bash
make -C asic/sky130 pdk     # once: about 2 GB of SKY130 files, into ~/.ciel
make -C asic/sky130 smoke   # LibreLane's small example, about a minute
make -C asic/sky130 synth   # Athena, synthesis
make -C asic/sky130 size    # place it at three chip sizes, print the congestion
make -C asic/sky130 layout UTIL=15   # take one size to GDS and signoff
```

`UTIL` is the percent of the core area the synthesized cells fill, so a lower
number is a bigger chip with more room for wires. The first layout used 40 and
was stopped after 65 minutes in global routing. Give Docker about 12 GB of
memory.

| `UTIL` | Placer's final congestion |
| --- | --- |
| 40 | 1.66 |
| 25 | 1.51 |
| 20 | 1.35 |
| 15 | 1.26 |

That number averages the most crowded 0.5% and 1% of tiles, so it compares hot
spots between sizes. It does not say whether the whole chip routes; global
routing does, and stops the run if wires do not fit.

`TO=<step>` stops early, `make resume FROM=<step>` continues, and
`CLOCK_PERIOD_NS` sets the clock target. Settings are in
[sky130/config.yaml](sky130/config.yaml); results land in `asic/run/sky130/`.

### Layout, SKY130

<p align="center">
  <img src="../docs/images/athena_sky130_layout.png" alt="Final SKY130 GDS of Athena in KLayout" width="520">
</p>

First complete run, through all of LibreLane's steps (2026-12-25): `UTIL=15`, a die of about
3.9 x 3.9 mm, 40 ns target (25 MHz), timing from the routed wires.

| Check | Result |
| --- | --- |
| Routing | 0 violations |
| DRC | 0 violations in Magic, 0 in KLayout |
| Magic GDS against KLayout GDS (XOR) | 0 differences |
| LVS (Netgen) | Passed |
| Antenna | **Fails:** 5,312 nets, 7,981 pins |
| Slew and capacitance limits | **Fails** at every corner |

| Corner (worst of three wire conditions) | Setup slack | Hold slack |
| --- | --- | --- |
| Typical | +9.61 ns | +0.21 ns |
| Fast | +19.59 ns | **-0.013 ns** (two register paths) |
| Slow | **-15.09 ns** | **-1.73 ns** (input paths only) |

So setup and hold are met at 25 MHz at the typical corner only. The slow corner
would need about 55 ns (18 MHz). This is not a signed-off layout.

- Global routing needs `GRT_ADJUSTMENT: 0.2`; the default 0.3 left it over
  capacity.
- This layout is the route from before antenna repair. The router repeats the
  whole route, hours each time, for up to three repair rounds, and that was
  stopped to get to the checks. The next run needs the repair, more hold margin
  and a slower clock target.
- Magic was killed at about 28 GB of memory while writing the LEF outline, which
  no later check reads. Give WSL or Docker at least 36 GB of RAM plus swap.

### Synthesis, SKY130

40 ns target (25 MHz), before layout, so with no wire delays (2026-12-22):

| Metric | Value |
| --- | --- |
| Cell area | 2.22 mm² |
| Cells | 238,615 |
| Setup slack: slow / typical / fast corner | +15.4 / +24.6 / +27.2 ns |
| Hold slack: slow / typical / fast corner | +0.56 / +0.16 / +0.02 ns |

The slow corner is 100 °C at 1.60 V, typical 25 °C at 1.80 V, fast -40 °C at
1.95 V. LibreLane adds clock uncertainty and a timing derate that the NanGate45
run did not have, so the two sets of slacks are not comparable.

LibreLane's check stopped the first run on 298 combinational loops, all from
loop temporaries in `StoreBuffer.sv` that kept an old value on some paths.
Synthesis had removed them from the final netlist, but the RTL now gives every
temporary a value, and the check reports none. Regression and the 214 lockstep
programs still pass.
