# OTTER: a two-wide out-of-order RISC-V core

OTTER is a RISC-V processor written in SystemVerilog. It began as a 5-stage
in-order class design and is now a two-wide out-of-order core. It fetches,
decodes and commits two instructions per cycle and executes them in whatever
order their inputs become ready, using Tomasulo's algorithm with a 16-entry
reorder buffer. It boots FreeRTOS, runs CoreMark, matches the reference
simulator instruction for instruction, and runs on a Zybo Z7-20 FPGA at
35.7 MHz.

<p align="center">
  <img src="docs/media/otter_pipeline_overview.gif" alt="Animation of instructions moving through the OTTER pipeline, one clock cycle per step" width="900">
</p>

<p align="center">
  <a href="docs/media/otter_pipeline.mp4">Full video, all six programs (3 min)</a> ·
  <a href="docs/viz/ooo_pipeline.html">Interactive version</a> (download and open in a browser; step cycle by cycle)
</p>

Every frame above is one clock cycle of the real RTL in simulation, traced by
the testbench and drawn by `tools/pipeline_viz.py`. Instructions wait in
stations until their operands arrive, run out of order, broadcast their
results on the common data buses, and retire in program order from the
reorder buffer.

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
  out-of-order stress mix), a 23-test regression, unit tests, per-cycle
  invariant checks, and coverage all run in GitHub Actions CI.
- **Hardware:** runs on a Digilent Zybo Z7-20 (Zynq-7020) at 35.7 MHz, where
  CoreMark reports "Correct operation validated".

## What the project offers

- **A full flow on one design:** RTL, verification, FPGA, and a chip-area
  study, each with measured numbers.
- **JTAG host bridge:** loads and runs a program over the board's USB cable
  without rebuilding the bitstream (`tools/vivado/host.tcl`). The build with
  the bridge meets timing at 35.7 MHz; it has not been run on the board yet.
- **ASIC study:** the same RTL through Yosys and OpenROAD on the NanGate45
  library ([asic/](asic/README.md)). Synthesis is done: 0.372 mm² and about
  237 MHz before place and route.
- **Pipeline animation** generated from real RTL traces (above).

## Architecture

<p align="center">
  <img src="docs/images/otter_architecture.svg" alt="OTTER block diagram: front end, reservation stations, execution units, common data buses, reorder buffer, register files, store buffer, D-cache, memory" width="900">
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
| `asic/` | OpenROAD-Flow-Scripts setup for the NanGate45 study |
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
timing closure at 35.7 MHz, CoreMark on the board, the JTAG bridge in
simulation, and ASIC synthesis.

Next:

1. Run the JTAG bridge on the board and read a CoreMark score straight from
   the hardware.
2. ASIC place and route, then timing work on the reorder-buffer-head path
   (the worst path on both the FPGA and the ASIC), then a sweep of the size
   parameters against area and IPC.
3. A UVM testbench, starting with the integer multiplier and divider.
4. A matrix-multiply accelerator on the FPGA's DSP slices, measured against
   the same multiply in plain RISC-V code.
5. Later: a non-blocking D-cache, a stride prefetcher, return-stack repair,
   a larger reorder buffer.
