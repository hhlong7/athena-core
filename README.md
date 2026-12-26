# Athena: a two-wide out-of-order RISC-V core

Athena is a RISC-V processor written in SystemVerilog. It began as a 5-stage
in-order class design and is now a two-wide out-of-order core. It fetches,
decodes and commits two instructions per cycle and executes them in whatever
order their inputs become ready, using Tomasulo's algorithm with a 16-entry
reorder buffer. It boots FreeRTOS, runs CoreMark, matches the reference
simulator instruction for instruction, and runs on a Zybo Z7-20 FPGA at
35.7 MHz. (The RTL keeps the names from its OTTER origins: the top module is
`OTTER_MCU`, and files, build macros and Tcl commands start with `otter`.)

<p align="center">
  <a href="docs/media/athena_story.mp4"><img src="docs/media/athena_story.gif" alt="One short program running through Athena: instructions overtake a slow divide, a wrong branch guess is thrown away, and results commit in program order" width="900"></a>
</p>

<p align="center">
  <a href="docs/media/athena_story.mp4">Same walkthrough at normal speed (2 min)</a> ·
  <a href="docs/media/athena_pipeline.mp4">Six more programs (3 min)</a> ·
  <a href="docs/viz/ooo_pipeline.html">Interactive version</a> (download and open in a browser; step cycle by cycle)
</p>

One 12-instruction program on the real RTL, traced from simulation.
Instructions wait in reservation stations until their inputs arrive, run out
of order, and commit in program order from the reorder buffer. The slow divide
holds up only the two instructions that need its result. For more programs and
how to read them, see [The pipeline demo, explained](#the-pipeline-demo-explained).

## What it can do

- **Runs real software.** FreeRTOS + CoreMark, with traps, interrupts, a
  machine timer, CSRs and memory-mapped I/O.
- **ISA:** RV32I, M (multiply/divide), A (atomics), C (compressed), Zicsr,
  Zifencei, and a single-precision F subset (`fadd/fsub/fmul/fdiv.s`,
  `flw/fsw`, `fcsr`).
- **Performance:** IPC 1.106 on FreeRTOS + CoreMark in simulation, 21% fewer
  cycles than the dual-issue in-order core it replaced
  ([history](docs/PERFORMANCE.md)).
- **Correctness:** every retired instruction is compared with Spike, the
  reference RISC-V simulator. 214 lockstep programs (directed and random, plus an
  out-of-order stress mix), a 24-test regression, unit tests, per-cycle
  invariant checks, and coverage all run in GitHub Actions CI.
- **Hardware:** runs on a Digilent Zybo Z7-20 (Zynq-7020) at 35.7 MHz, where
  CoreMark reports "Correct operation validated".

## Instruction set

Athena is a 32-bit RISC-V machine-mode core. Software is built for
`rv32imac_zicsr_zifencei`; programs that use floating point are built for
`rv32imafc_zicsr_zifencei`.

| Extension | What it adds | Status |
| --- | --- | --- |
| RV32I | Base integer ISA: arithmetic, logic, shifts, compares, branches, jumps, loads, stores | Complete |
| M | `mul`, `mulh`, `mulhsu`, `mulhu`, `div`, `divu`, `rem`, `remu` | Complete |
| A | `lr.w`, `sc.w`, and the AMOs (`amoswap`, `amoadd`, `amoand`, `amoor`, `amoxor`, `amomin/max[u]`) | Complete |
| C | 16-bit compressed instructions, mixed freely with 32-bit ones | Complete |
| F | Single precision: `fadd.s`, `fsub.s`, `fmul.s`, `fdiv.s`, `flw`, `fsw` (and their compressed forms), 32 FP registers, `fcsr`/`frm`/`fflags` | Subset |
| Zicsr | CSR read, write, set and clear | Complete |
| Zifencei | `fence.i`, so self-modifying code and program loaders work | Complete |

- **FP behavior.** The F subset is IEEE-754 exact: all five rounding modes,
  subnormals, canonical NaNs, and all five exception flags. The other F
  instructions (fused multiply-add, conversions, compares, moves) raise an
  illegal-instruction trap. FP instructions need `mstatus.FS` turned on first.
- **Privilege.** Machine mode only. It supports traps and `mret`, the machine
  timer interrupt, direct-mode `mtvec`, and precise misaligned-access
  exceptions for loads, stores and atomics; `wfi` is a no-op.
- **Memory map.** 64 KB of memory from address 0. Addresses from
  `0x00010000` up are I/O: the LEDs, switches, seven-segment display
  (`0x11000040`) and UART (`0x11000080`) on the board, and the machine timer
  at the standard CLINT addresses (`mtime` at `0x0200BFF8`, `mtimecmp` at
  `0x02004000`).

## What the project offers

- **A full flow on one design:** RTL, verification, FPGA, and a chip-area
  study, each with measured numbers.
- **JTAG host bridge:** loads and runs a program over the board's USB cable
  without rebuilding the bitstream (`tools/vivado/host.tcl`). On the Zybo it
  loaded and verified CoreMark in 26 seconds, ran it, and read back the score.
- **ASIC study:** the same RTL through Yosys and OpenROAD on the NanGate45
  library ([asic/](asic/README.md)), from synthesis to a routed layout that meets
  timing at 100 MHz, and through LibreLane on SKY130 to a GDS that passes DRC and LVS
  (setup and hold met at 25 MHz, typical corner; antenna repair is left).
- **Pipeline animation** generated from real RTL traces (above).

## Results at a glance

| Area | Result | Where it comes from |
| --- | --- | --- |
| Performance | IPC 1.106 on FreeRTOS + CoreMark (300,763 cycles) | RTL simulation, `tools/run_freertos_coremark.sh` |
| vs the in-order core | 21% fewer cycles than the 7-stage dual-issue in-order core it replaced (379,141 cycles) | [PERFORMANCE.md](docs/PERFORMANCE.md) |
| CoreMark | 3.816 CoreMark/MHz, 136 iterations per second at 35.7 MHz | Measured on the Zybo Z7-20, [FPGA.md](docs/FPGA.md) |
| Branch prediction | 4,691 mispredictions on FreeRTOS + CoreMark, down from 11,476 on the in-order core | [PERFORMANCE.md](docs/PERFORMANCE.md) |
| Caches | 99.2% I-cache hits, 98.1% D-cache hits on FreeRTOS + CoreMark | Run report from `tb/tb_core.sv` |
| FPGA clock | 35.7 MHz on the Zybo Z7-20, up from about 8 MHz before timing closure | Vivado post-route, [FPGA.md](docs/FPGA.md) |
| FPGA resources | 41,959 LUTs (79%), 22,859 flip-flops, 48 block RAM tiles, 6 DSP slices (the JTAG bridge adds about 1,000 LUTs) | Vivado post-route, [FPGA.md](docs/FPGA.md) |
| On hardware | CoreMark reports "Correct operation validated" | Zybo Z7-20 |
| Verification | 214 of 214 lockstep programs match Spike, 24 of 24 regression tests, 46 of 46 coverage bins | `tools/run_verification_quality.sh` |
| ASIC (NanGate45) | Routed layout, timing met at 100 MHz (typical corner), 0 routing DRC violations; 0.372 mm² of cells after synthesis | OpenROAD + OpenSTA, [asic/README.md](asic/README.md) |
| ASIC (SKY130) | Full RTL-to-GDS run, 3.9 x 3.9 mm die; DRC and LVS pass, setup and hold met at 25 MHz (typical corner). Antenna repair and the slow corner are left | LibreLane, [asic/README.md](asic/README.md#layout-sky130) |

### Chip layout (SKY130)

<p align="center">
  <img src="docs/images/athena_sky130_layout.png" alt="Athena's SKY130 chip layout in KLayout: a 3.9 by 3.9 mm die filled with routed standard cells, with the power grid as evenly spaced horizontal and vertical stripes" width="640">
</p>

The final GDS of the core, opened in KLayout. Each color is a layer; the evenly
spaced lines are the power grid and the rest is signal wiring. The 64 KB data
memory and the devices are outside this block.

## Architecture

<p align="center">
  <img src="docs/images/athena_architecture.svg" alt="Athena block diagram: front end, reservation stations, execution units, common data buses, reorder buffer, register files, store buffer, D-cache, memory" width="900">
</p>

| Block | What it does | Source |
| --- | --- | --- |
| Branch predictor | gshare (512 counters, 8-bit history), 16-entry BTB, 4-entry return stack; trained at commit | `rtl/core/BranchPredictor.sv` |
| Fetch + I-cache | Two instructions per cycle, compressed included; fully associative 16 lines, 32-byte lines, tree-PLRU, next-line prefetch | `rtl/mem/cache.sv` |
| Decode + rename | Two per cycle; a 64-entry rename table (x0–x31, f0–f31) maps each destination to its reorder buffer index, which is its tag | `rtl/core/DispatchDecode.sv`, `rtl/core/RenameTable.sv` |
| Reservation stations | ALU 8, branch 4 (each with a rename checkpoint), memory queue 8 and store queue 4, integer mul/div 2+2, FP add/mul/div 2+2+2 | `rtl/core/ReservationStation.sv` |
| Execution units | Two 1-cycle ALUs, branch unit, load/store unit, 3-stage multiplier, ~35-cycle divider, 3-stage FP adder and multiplier, 28-cycle FP divider | `rtl/exec/` |
| Common data buses | Three result buses; the ALUs and branch unit own one each, and the arbiter hands free buses to the oldest result from the other units | `rtl/core/CdbArbiter.sv` |
| Branch recovery | Mispredictions recover at execute from the branch's checkpoint, not at commit | `rtl/core/otter_mcu_ooo.sv` |
| Load/store unit | Address generation, store-to-load forwarding, atomics, misaligned-access traps | `rtl/exec/LoadStoreUnit.sv` |
| Reorder buffer | 16 entries in program order, commits two per cycle; exceptions are taken at the head, so they are precise | `rtl/core/ReorderBuffer.sv` |
| Register files | 32 integer and 32 FP registers, written only at commit | `rtl/core/REG_FILE.sv`, `rtl/core/FP_REG_FILE.sv` |
| Store buffer + D-cache | Stores drain after commit; D-cache fully associative, 16 lines; optional 32-line L2 (`-DOTTER_L2`) | `rtl/mem/StoreBuffer.sv`, `rtl/mem/datacache.sv`, `rtl/mem/l2cache.sv` |
| Memory, MMIO, CSRs | 64 KB of block RAM, UART, LEDs, seven-segment display, timer, CSR file | `rtl/mem/`, `rtl/core/CSR_FILE.sv` |

More detail, including the full module hierarchy: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## The pipeline demo, explained

<p align="center">
  <img src="docs/media/athena_pipeline_overview.gif" alt="Animation of instructions moving through the Athena pipeline, one clock cycle per step" width="900">
</p>

Every frame is one clock cycle, drawn by `tools/pipeline_viz.py`. The
[six-program video](docs/media/athena_pipeline.mp4) runs six short assembly programs from `software/viz_demo/` on the
real RTL. Each was written to show one thing the out-of-order core does.
Every program ends by writing 77 to the seven-segment display, which stops
the simulation.

### How an instruction moves through the core

1. **Fetch.** The branch predictor guesses the next address. Fetch reads two
   instructions per cycle from the I-cache into the fetch queue.
2. **Decode and rename.** Each instruction gets a reorder buffer entry. Its
   entry number (`t0` to `t15` in the video) becomes the tag its result is
   known by. Each source register is looked up in the rename table: it is
   either a ready value or the tag of an older instruction that will produce
   it.
3. **Wait in a reservation station.** The instruction sits in its unit's
   station until all its operands are ready. The dots on its chip show which
   operands have arrived.
4. **Issue and execute.** When ready, it goes to its unit even if older
   instructions are still waiting. That is the "out of order" part.
5. **Broadcast.** The result goes out on one of the three common data buses
   (CDBs). Every waiting instruction whose tag matches picks the value up and
   may become ready the next cycle.
6. **Commit.** The reorder buffer retires instructions in program order, two
   per cycle. Only then is the register file written and a store released to
   memory. A finished instruction behind an unfinished one waits.
7. **Squash.** If a branch turns out to be mispredicted, everything fetched
   after it is thrown away and fetch restarts at the right address.

Colors in each frame: blue is waiting, orange is executing, a red outline is
on a result bus, gray is finished but waiting to commit, a purple outline is
committed, and a red fill is squashed. The listing on the right highlights
where each instruction is in the current cycle. The counters at the top show
instructions committed, IPC so far, and how many finished before an older
instruction did.

### The six programs

| Time in the video | Program | What it shows |
| --- | --- | --- |
| 0:00 | Overview (`ooo_demo.S`, 72 cycles) | Everything at once; walked through below |
| 0:38 | Parallel vs chained (`ilp.S`, 25 cycles) | Ten independent `addi`s run two per cycle. A chain of `add`s where each needs the one before runs one per cycle. Two chains interleaved get back to two per cycle, because the scheduler picks whatever is ready, not the next instruction in program order. |
| 0:53 | Branches (`branches.S`, 58 cycles) | A loop with an `if` that alternates every iteration and a function call. The alternating branch mispredicts every other time and the loop exit once; each time the wrong-path instructions turn red and disappear. The `ret` is always predicted right by the return address stack. |
| 1:25 | Memory (`memory.S`, 38 cycles) | Two loads miss the D-cache and wait for their lines. A store followed by a load from the same address: the load takes the value straight from the store queue (store-to-load forwarding) before the store reaches memory. Later loads to the same lines hit. |
| 1:46 | Floating point (`fp.S`, 75 cycles) | An `fdiv.s` runs for 29 cycles in the FP divider while a four-element dot product flows through the pipelined FP multiplier and a tree of `fadd.s`. The FP multiplier's two-entry station fills up, so decode stalls until it drains. |
| 2:26 | Reorder buffer full (`rob_full.S`, 54 cycles) | A `div` takes about 35 cycles. The 20 instructions after it don't need its result, so they finish right away, but they can't commit before the divide. The 16-entry reorder buffer fills and decode stops. When the divide finishes, the backlog commits two per cycle. |

### Walking through the Overview

The Overview (the GIF at the top) packs the main behaviors into one
33-instruction program:

1. **Setup.** `csrs mstatus` turns the FPU on. A CSR write must not happen
   speculatively, so it waits until it reaches the head of the reorder buffer.
2. **A slow instruction and the work around it.** `div s2, t3, t2` starts in
   the divider and takes about 35 cycles. `addi s3, s2, 1` needs its result,
   so it sits in the ALU station holding the divide's tag. `lw t0, 0(a0)` is
   the first data access, so it misses the D-cache, and `add t1, t0, t2`
   waits for it.
3. **Independent work goes first.** `mul t4` and `xor t5` don't depend on
   the divide or the load, so they issue and finish right away, far ahead of
   the divide in program order. They then wait in the reorder buffer.
4. **Wake-up chains.** The `mul` result goes out on a bus, which wakes
   `addi t6, t4, 5`; its result wakes `slli s4, t6, 2`, and so on down the
   chain. The FP side does the same: two `flw` loads wake the `fmul.s`,
   whose result wakes the `fadd.s`.
5. **A loop and a mispredicted exit.** The four-iteration loop (`lw`, `add`,
   `addi`, `bnez`) hits in the D-cache, because the first load already
   brought the line in. The predictor guesses the backward `bnez` is taken.
   On the last iteration that guess is wrong: the branch unit finds out when
   the branch executes, the instructions fetched past it are squashed, and
   fetch restarts after the loop without waiting for commit.
6. **In-order commit.** The final `add`s need the divide and the load.
   Everything after the divide may already be finished, but nothing retires
   past it. When the divide finally broadcasts, the backlog commits two per
   cycle, the `sw`/`fsw` write memory, and the write of 77 ends the run.

## Design decisions

Each change below was measured on the same seven workloads before it was
kept ([PERFORMANCE.md](docs/PERFORMANCE.md) has every version). Cycle counts
are FreeRTOS + CoreMark.

- **The reorder buffer index is the rename tag.** A destination register is
  renamed to the instruction's reorder buffer entry, so there is no separate
  free list to manage. When an entry commits or is squashed, its tag is free
  again.
- **Recover from a mispredicted branch at execute, not at commit.** The first
  out-of-order version recovered at commit and was slower than the in-order
  core it replaced (397,592 vs 379,141 cycles). Each branch now saves a copy
  of the rename table, so it can restore it and redirect fetch the moment the
  branch resolves: 375,765 cycles.
- **Forward stores to loads.** A load that reads an address an older store
  is about to write takes the value from the store queue instead of waiting
  for the store to commit: 369,375 cycles, and 11% fewer cycles on the
  cache-stress test.
- **A real branch predictor.** gshare with a BTB and a return stack cut
  mispredictions from 11,680 to 4,601 (352,921 cycles).
- **A second ALU and a third result bus.** This was the largest single gain:
  315,867 to 275,491 cycles, IPC 1.05 to 1.21.
- **Rewrite the result-bus arbiter for hardware, not for simulation.** The
  first arbiter picked the oldest results with loops over wide records, which
  synthesized to 44,239 LUTs. Comparing only the 4-bit ages and selecting
  one-hot brought it to 4,224 LUTs, with identical cycle counts, and a Yosys
  SAT check proved the two versions equivalent.
- **Trade some IPC for clock speed.** At IPC 1.21, Vivado estimated the core
  at about 8 MHz. Milestone 5 split issue from execute, moved multiply and
  divide out of the ALU into their own units (a 35-cycle iterative divider),
  moved the register files and caches to rising-edge clocking, and
  registered the FP rounding. IPC fell 8% to 1.106, but the clock rose 4.4
  times to 35.7 MHz, so the core runs about 4 times faster in wall-clock
  time.
- **Rejected: a two-stage fetch.** Splitting fetch would help reach 50 MHz,
  but it cost about 5% of the cycles, so it was left out.
- **Fully associative caches with pseudo-LRU.** They replaced 2-way caches:
  59% fewer I-cache fills on FreeRTOS + CoreMark. Tree pseudo-LRU performs
  within 0.2% of true LRU and its logic is about 20% smaller.
- **Correctness first.** Every change had to pass Spike lockstep before its
  speed was measured. The lockstep and stress flows found real bugs along
  the way ([VERIFICATION.md](docs/VERIFICATION.md)).

## Quick start

You need `python3` and Icarus Verilog (`iverilog`, `vvp`). Spike, the GNU
RISC-V toolchain and Verilator are optional; the scripts skip what is missing.

```bash
tools/run_regression.sh
```

```bash
python3 tools/lockstep.py
```

```bash
bash tools/run_verification_quality.sh out/verification_logs
```

```bash
bash tools/run_freertos_coremark.sh
```

These run the directed regression, the Spike lockstep comparison, the full
verification flow (what CI runs), and FreeRTOS + CoreMark. Every option is in
[docs/GETTING_STARTED.md](docs/GETTING_STARTED.md).

To regenerate the animation and the video (needs Chrome, `npm install
playwright-core` in the repo root, and `pip install imageio-ffmpeg`):

```bash
python3 tools/pipeline_viz.py
```

```bash
node tools/record_pipeline_video.mjs docs/viz/ooo_pipeline.html out/frames && python3 tools/make_pipeline_video.py out/frames docs/media

# Rebuild the captioned walkthrough (npm install playwright-core first; needs Chrome and ffmpeg)
python3 tools/story_video.py && node tools/record_story_video.mjs
node tools/record_story_video.mjs --speed 2 --fps 15 --width 1080 --out docs/media/athena_story.gif
```

## Repository layout

| Path | Contents |
| --- | --- |
| `rtl/pkg/` | Shared packages: types, sizes, FP formats |
| `rtl/core/` | Top (`otter_mcu_ooo.sv`, module `OTTER_MCU`), decode, rename, stations, reorder buffer, predictor, register and CSR files |
| `rtl/exec/` | ALUs, branch logic, integer and FP execution units |
| `rtl/mem/` | Caches, store buffer, instruction and data memories, MMIO |
| `rtl.f` | The RTL file list every flow compiles (Icarus, Verilator, Vivado, OpenROAD) |
| `tb/` | Core testbench (`tb_core.sv`) and unit testbenches |
| `test_files/` | Directed assembly tests, lockstep programs, generated memory images |
| `tools/` | Build, test, lockstep, performance, visualization scripts; `tools/vivado/` for the FPGA |
| `board/` | Zybo Z7-20 top, UART, JTAG host bridge; `board/basys3/` is the original Basys 3 wrapper (the core no longer fits it) |
| `asic/` | Chip-flow setups: OpenROAD-Flow-Scripts for NanGate45, LibreLane for SKY130 (`asic/sky130/`) |
| `software/` | FreeRTOS + CoreMark, the board demo, the animation's demo programs |
| `docs/` | Topic docs, plans, performance history, diagrams, media |
| `reports/` | Vivado timing and utilization reports |
| `third_party/` | Vendored FreeRTOS and CoreMark |

## Documentation

| Document | What's in it |
| --- | --- |
| [ARCHITECTURE.md](docs/ARCHITECTURE.md) | ISA support, the out-of-order core in detail, FP units, module hierarchy |
| [GETTING_STARTED.md](docs/GETTING_STARTED.md) | Prerequisites and every way to run the core and its tests |
| [VERIFICATION.md](docs/VERIFICATION.md) | Latest verification run, how the core was stress-tested, bugs found |
| [PERFORMANCE.md](docs/PERFORMANCE.md) | Measured cycles and IPC for every core version on seven workloads |
| [PERFORMANCE_HISTORY.md](docs/PERFORMANCE_HISTORY.md) | Notes on each milestone and what changed |
| [FPGA.md](docs/FPGA.md), [BOARD_ZYBO.md](docs/BOARD_ZYBO.md) | Zybo Z7-20 results, and how to build and load the board design |
| [TIMING_CLOSURE_PLAN.md](docs/TIMING_CLOSURE_PLAN.md) | How the FPGA clock went from 8 MHz to 35.7 MHz |
| [HOST_AND_ACCELERATOR_PLAN.md](docs/HOST_AND_ACCELERATOR_PLAN.md) | JTAG host bridge and the planned matrix-multiply accelerator |
| [ASIC_PLAN.md](docs/ASIC_PLAN.md), [asic/README.md](asic/README.md) | The chip-flow study: phases, results, how to run it |

## Status and goals

Done: the out-of-order core, FP subset, verification flow and CI, FPGA
timing closure at 35.7 MHz, the JTAG bridge and a measured CoreMark score on
the board, a routed NanGate45 layout, and a SKY130 layout that passes DRC and LVS.

Next:

1. Antenna repair and all-corner timing on SKY130, then timing work on the reorder-buffer-head path
   (the worst path on both the FPGA and the ASIC), then a sweep of the size
   parameters against area and IPC.
2. A UVM testbench, starting with the integer multiplier and divider.
3. Athena on the PolarFire SoC Icicle Kit, then together with chilliTPU, a 12x12
   systolic array. The pair already runs LeNet-5 in simulation, in the separate
   [athena-tpu](https://github.com/hhlong7/athena-tpu) project.
4. Later: a non-blocking D-cache, a stride prefetcher, return-stack repair,
   a larger reorder buffer.
