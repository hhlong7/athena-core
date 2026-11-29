# ASIC flow

The Athena core (with its caches) through an RTL-to-layout flow using open tools:
[OpenROAD-Flow-Scripts](https://github.com/The-OpenROAD-Project/OpenROAD-flow-scripts)
(Yosys, OpenROAD, OpenSTA) on the NanGate45 45 nm educational library. The phases and what is left: [docs/ASIC_PLAN.md](../docs/ASIC_PLAN.md).
This is an implementation study: nothing is manufactured, and open-library results are
not sign-off quality.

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

Synthesis on NanGate45, typical corner, 10 ns target (2026-11-02):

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
