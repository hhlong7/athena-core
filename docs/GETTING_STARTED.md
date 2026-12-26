# Getting started

How to build, simulate, and test the core on a Mac or Linux machine.

## How To Use It

### Prerequisites

- `python3`
- `iverilog` and `vvp`
- Optional: `verilator` for lint
- Optional: `spike` and GNU binutils (`riscv64-unknown-elf-as/ld/objcopy`)
  for the lockstep comparison and the assembler cross-check; both tools
  report `status=skipped` when these are missing
- Optional: `riscv64-unknown-elf-gcc` toolchain for the FreeRTOS + CoreMark
  example

Every flow compiles the RTL listed in `rtl.f` (`iverilog -c rtl.f`,
`verilator -f rtl.f`). `tools/build_sim.sh [out.vvp]` compiles the testbench
and hides Icarus's two "sorry" notices about SystemVerilog features it has not
implemented (constant selects in `always_*` blocks, `unique case`); they do not
affect results, and any other warning or error is still printed.

### Run The CPU On One Program

```bash
tools/build_sim.sh out/otter_tb.vvp
mkdir -p out/run && cp test_files/generated/rv32m.mem out/run/Test_All.mem
cd out/run && vvp -n ../otter_tb.vvp +PASS_SSEG=101
```

The testbench loads `Test_All.mem` from its working directory and ends with a
run report: pass/fail, cycles, retired instructions and IPC (from the core's
own `mcycle`/`minstret`), two-wide dispatch and commit share, dispatch
stalls, branch prediction accuracy, CDB contention, I-cache/D-cache/L2
behavior, store buffer, atomics, and traps.

| Option | Effect |
| --- | --- |
| `+PASS_SSEG=N` / `+FAIL_SSEG=N` | stop when the program writes N to the seven-segment register |
| `+MAX_CYCLES=N` | time out after N cycles |
| `+VERBOSE_COMMIT` / `+VERBOSE_LSU` | print every retired instruction, or store-buffer and atomic events |
| `+VERBOSE_MMIO` | print every MMIO write (LEDs, seven-segment) |
| `+IO_WAIT=n` | every device access waits 0 to n cycles (default 0) |
| `+XMEM_WAIT=n` | external memory waits 0 to n cycles, at random (default 3; needs a build with `-DOTTER_XMEM`) |
| `+COMMIT_LOG=file` | write the retirement trace used by `tools/lockstep.py` |
| `+STATS` | print machine-readable `TB FINAL/STATS/LSU/ATOM/OOO` lines instead of the report (used by the scripts) |

The directed assembly tests use the repo's own assembler script
`tools/assemble_tests.py`, so you do not need an external RISC-V assembler for
the normal regression flow.

### Run The Directed Regression Suite

```bash
bash tools/run_regression.sh
```

This rebuilds memory images from `test_files/asm/*.s`, runs the directed test
suite, and prints the last lines of each simulation run.

### Run The Lockstep Comparison Against Spike

```bash
python3 tools/lockstep.py --random 200
```

Add `--xmem` to put every program's data in external memory (`0x8000_0000`)
instead of on-chip memory, and `--xmem-wait n` to set its longest random wait.

Each program in `test_files/lockstep/` (plus N seeded random programs from
`tools/lockstep_random.py`) is assembled with GNU `as` and run on both Spike
and the RTL. The testbench's `+COMMIT_LOG` trace is compared against Spike's
commit log: every retired instruction's PC, destination register and value,
and every memory write's address, data and size. The directed programs cover
every RV32IMAC/Zicsr/Zifencei instruction with edge operands, traps, CSRs,
misaligned accesses, and self-modifying code; the random programs stress
forwarding, dual issue, mixed 16/32-bit streams, store-buffer forwarding and
overflow, atomics, branch prediction, and traps in arbitrary pipeline states.

The checker was validated by mutation: planted bugs in the ALU, the bypass
priority, the load-use stall, the RVC expander, and store-buffer conflict
detection are all reported, and a performance-only predictor change is not.

`--profile ooo` switches the random programs to an out-of-order stress mix:
branches that resolve late (behind cache misses or FP divides) with both
paths full of squashable stores, loads, FP ops, and `fflags` accesses, plus
long dependency chains; `--length N` sets the program length:

```bash
python3 tools/lockstep.py --no-directed --profile ooo --length 1500 --random 500
```

The testbench also checks the out-of-order bookkeeping every cycle, so a bug
that happens not to change an architectural result still fails the run: ROB
occupancy, every busy rename-table entry against the ROB, every reservation
station operand still waiting (it must have a live, older, unfinished
producer), store-queue order, the load in flight, checkpoint owners, and the
three CDBs. A planted rename-table bug is caught on its first recovery. Any
`ASSERT_FAIL` fails the regression, random, and lockstep flows.

### Run The Randomized Tests

```bash
python3 tools/run_random_tests.py
```

This generates deterministic randomized programs that stress ALU behavior,
control flow, two-wide dispatch, store-buffer behavior, and atomic
operations, and runs the store-buffer, cache-tag, and FP-unit unit tests
(`tb/tb_fpu_units.sv` checks the FP units against an exact-rational reference
model, `tools/fp_ref.py`).

### Run The Full Verification Flow

```bash
bash tools/run_verification_quality.sh
```

This runs the directed suite, randomized tests, report aggregation, the
assembler cross-check (`tools/check_assembler.py`: the repo's small assembler
against GNU `as`), and the Spike lockstep comparison. Logs and summary files
are written to:

```text
out/verification_logs/
```

The aggregated machine-readable summary is:

```text
out/verification_logs/verification_summary.json
```

### Run The FreeRTOS + CoreMark Demo

```bash
bash tools/run_freertos_coremark.sh
```

This builds the software image in `software/freertos_coremark/` (compiler
output is shown only on failure, or always with `VERBOSE=1`), runs it in a
scratch directory, and prints the run report. Extra testbench options can be
appended, e.g. `tools/run_freertos_coremark.sh +VERBOSE_MMIO`.

### Continuous Integration

`.github/workflows/verification.yml` runs on every push to `main` and on pull
requests: Verilator lint, then `tools/run_verification_quality.sh` with Spike
(built once at a pinned revision and cached). The runner is pinned to
`ubuntu-24.04`, whose packages provide Icarus Verilog 12.0 and Verilator
5.020, older than a typical local install, so the RTL avoids constructs those
versions reject or mis-simulate (see the bug list below). Every simulation has
a wall-clock limit, so a hang fails in minutes instead of using up the job's
hour. The CI environment can be reproduced locally with Docker:

```bash
docker run --rm -v "$PWD":/src:ro ubuntu:24.04 bash -c 'apt-get update && apt-get install -y iverilog verilator python3 gcc-riscv64-unknown-elf && cp -r /src /work && cd /work && bash tools/run_regression.sh'
```

### Record A Performance Snapshot

```bash
python3 tools/perf_snapshot.py --label "my change" --notes "what changed"
```

This runs FreeRTOS + CoreMark, the two system workloads, and four lockstep
kernels (integer, control, cache, FP) on the current RTL, records the run
reports in `docs/perf_history.json`, and regenerates `docs/PERFORMANCE.md`
(one column per snapshot, including dispatch-stall causes and mispredict
types). `--rtl-root DIR` measures another checkout on the same program images.
