# FPGA results

Results on the Zybo Z7-20. How to build and load the board design: [BOARD_ZYBO.md](BOARD_ZYBO.md).

## Running On A Zybo Z7-20

The core runs on a Digilent Zybo Z7-20 (Zynq-7020, programmable logic only)
at **35.7 MHz**, with 64 KB of block RAM, LEDs, switches, buttons, and a UART
on Pmod JE.

**FreeRTOS + CoreMark runs on the board and passes.** CoreMark calibrates
itself to a timed run of at least 10 seconds (about 28 seconds in all at
35.7 MHz) and checks its own results against reference CRCs; on the board it
reports "Correct operation validated", and every LED blinks green.

| Post-route, Zybo Z7-20 (`xc7z020clg400-1`) | |
| --- | ---: |
| Core clock | 35.7 MHz (125 MHz x 6 / 21 in an MMCM) |
| Timing | met: setup +0.002 ns, hold +0.035 ns |
| LUTs | 41,959 of 53,200 (79%) |
| Flip-flops | 22,859 of 106,400 (21%) |
| Block RAM | 48 of 140 tiles (64 KB of memory, three copies) |
| DSP slices | 6 |

The table is the build without the JTAG host bridge. With the bridge it is
42,958 LUTs (81%), 25,563 flip-flops, 51 block RAM tiles, 6 DSP slices, and
+0.254 ns of setup slack at the same clock (`reports/vivado/zybo/summary.txt`).

### Measured CoreMark score

Read from the board over the JTAG host bridge in December 2026:

| CoreMark on the Zybo Z7-20 | |
| --- | ---: |
| Score | **3.816 CoreMark/MHz** (the program prints 3.815) |
| Iterations per second | 136.3 at 35.7 MHz |
| Timed run | 2,000 iterations, 524,168,670 cycles, 14.7 seconds |
| Cycles per iteration | 262,084 |
| Compiler flags | `-O2 -march=rv32imac_zicsr_zifencei -mabi=ilp32` |
| Result | "Correct operation validated" (`crcfinal` 0x4983) |

Simulation agrees: going from 1 to 2 to 4 iterations of the simulation
workload adds about 262,300 cycles per iteration, within 0.1% of the board.
`tools/run_board_test.sh coremark` reports a lower 3.11 CoreMark/MHz. It times
a single iteration with a pretend 20 kHz clock, and that one iteration takes
about 59,000 cycles more than a repeated one (the cause has not been traced),
so use it as a pass/fail check, not as a score.

On the LEDs:

| LEDs | Meaning |
| --- | --- |
| LD6 solid blue | CoreMark running |
| everything blinking, LD5 and LD6 green | finished, results validated |
| LD5 and LD6 blinking red, LD0-LD3 steady | finished with errors; LD0 wrong results, LD1 run shorter than 10 s, LD2 data-type check, LD3 validated anyway |

To build it and load it onto the board, in the Vivado Tcl Console:

```text
cd C:/path/to/RV32IMACZ
set program coremark.mem
source tools/vivado/build_zybo.tcl
source tools/vivado/program_zybo.tcl
```

Without `set program`, the build loads the demo program
(`software/zybo_hello`) instead, which prints a banner, echoes what you
type, and shows the switches on the LEDs.

Getting there took a few fixes found on the real board. The clock is 35.7 MHz
because the first build at 37.5 MHz missed timing by 0.1 ns on the fetch
loop. CoreMark first reported a run shorter than 10 seconds: the port read
its iteration count from a seed hard-coded to 1, so `ITERATIONS` was
ignored and it never calibrated. The simulation workload (one iteration,
about 325,000 cycles) is unchanged by the fix.

With the JTAG host bridge (built in by default), the Vivado Tcl Console can
also load any program into the core and run it without rebuilding the
bitstream, and read its console output over the same USB cable
(`tools/vivado/host.tcl`: `otter_load`, `otter_run`, `otter_console`).

Wiring, the memory map, the serial terminal, and running other programs:
[docs/BOARD_ZYBO.md](BOARD_ZYBO.md). `tools/run_board_test.sh`
simulates the whole board with a terminal model, and
`tools/run_board_test.sh coremark` runs the CoreMark board image the same
way.

## FPGA Synthesis Estimate

The core (`OTTER_MCU`, with the 64 KB memory and the two `imem` memory
models left out as black boxes, since they model external RAM and have more
ports than FPGA block RAM) was synthesized with Yosys `synth_xilinx` for
Xilinx 7-series after converting the SystemVerilog with `sv2v`:

| | Original | After the CDB arbiter rewrite |
| --- | ---: | ---: |
| LUTs | 131,016 | **90,742** |
| Flip-flops | 25,367 | 25,367 |
| DSP slices | 37 | 13 |
| `CdbArbiter` alone | 44,239 LUTs + 24 DSPs | 4,224 LUTs |

The original arbiter picked the oldest requests with integer loop variables
indexing the wide (about 170-bit) request records, which synthesized into
huge multiplexer chains. It now compares only the 4-bit ages once, ranks each
request, and selects the CDB records one-hot with an AND-OR. The rewrite was
proven equivalent to the old arbiter with a Yosys SAT miter (and a
million-vector simulation), and every workload keeps exactly the same cycle
count.

To open the core in the Vivado GUI on any machine, recreate the project from
the repository (the project itself is not committed: Vivado projects hold
absolute paths and machine-specific caches):

```bash
vivado -source tools/vivado/create_project.tcl
```

This builds `vivado/otter_core/otter_core.xpr` for the Zybo Z7-20 board
design (top `zybo_top`, pin constraints, the demo program in the
memories, `tb_zybo` as the simulation top) and opens the elaborated design;
Run Synthesis, Run Implementation, and Generate Bitstream then work from
the GUI. Options go after `-tclargs`: `core=1` for the core alone
(`OTTER_MCU`, out of context), `program=<file>` for another memory image,
`elaborate=0` to only create the project.

To get Vivado's numbers and timing for the core alone against the 50 MHz
goal, synthesize it out of context (no board, no pins); on Windows or Linux,
from the repository root:

```bash
vivado -mode batch -source tools/vivado/synth_core.tcl
```

The top is `OTTER_MCU`, the part defaults to the Zynq-7020 on the Zybo
Z7-20 (`xc7z020clg400-1`; pass another part with `-tclargs`), the clock target is
50 MHz (`tools/vivado/core_ooc.xdc`). The console ends with a summary
(resources, worst slack, estimated maximum clock, the five worst paths), and
the full utilization and timing reports land in `reports/vivado/<part>/`,
which is tracked, so a `git push` from the Vivado machine shares them.

The first Vivado run (before milestone 5, synthesis only) reported 52,826
LUTs (39% of the 200T), 33,595 flip-flops, 10 DSP slices, and a worst setup
slack of -101.7 ns at 50 MHz: about 8 MHz. After milestone 5, Yosys reports
83,859 LUTs (from 90,742), 27,114 flip-flops, and 6 DSP slices; rerun the
script for Vivado's post-route numbers.

Post-route on the Artix-7 200T (after milestone 5 and the fixes in
[docs/TIMING_CLOSURE_PLAN.md](TIMING_CLOSURE_PLAN.md)): 51,069 LUTs,
35,529 flip-flops, 6 DSP slices, 37.9 MHz. To fit the Zybo Z7-20 (Zynq-7020:
53,200 LUTs, 106,400 flip-flops), the ROB keeps its allocation-only fields
in LUT RAM (Vivado had it at 15,644 LUTs) and the L2 became optional and
off, since on-chip block RAM refills a line as fast as the L2 did; neither
changed any workload's cycle count. Estimated from Vivado's per-module
numbers: about 34,000 LUTs; Vivado measured 41,808 LUTs (79% of the 7020)
and 23,600 flip-flops post-route for the core alone, closing at 39.6 MHz.
The full board design meets timing at 35.7 MHz (see
[Running On A Zybo Z7-20](#running-on-a-zybo-z7-20)). All core logic, caches included, now runs on
the rising edge (see [docs/TIMING_CLOSURE_PLAN.md](TIMING_CLOSURE_PLAN.md)).
The memories are synchronous block RAM (`rtl/mem/imem.sv`, `rtl/mem/otter_memory_v1_07.sv`),
the same RTL in simulation and on the FPGA.
