# Performance history

Notes on each core version, newest first. The measured table for every version is in [PERFORMANCE.md](PERFORMANCE.md).

## Performance Snapshots

[`docs/PERFORMANCE.md`](PERFORMANCE.md) tracks every core version on the
same seven workloads (FreeRTOS + CoreMark, the two system workloads, and four
lockstep kernels including FP), with cycles, IPC, branch, cache, and
store-buffer numbers per snapshot. A new snapshot is recorded after each
feature:

```bash
python3 tools/perf_snapshot.py --label "OoO M2" --notes "early branch recovery"
```

`--rtl-root DIR` measures another tree (for example an export of `main`) on
the same program images.

### Out-of-Order Core, Milestone 5: FPGA Timing Closure (October 2026)

The design ran at about 8 MHz on an FPGA (Vivado, Artix-7 200T): one clock
cycle held a whole out-of-order step, from picking an instruction through a
single-cycle 32-bit divide to broadcasting and capturing the result (a
337-level path). Milestone 5 split that chain; see
[`docs/TIMING_CLOSURE_PLAN.md`](TIMING_CLOSURE_PLAN.md) for the plan,
measurements, and results.

| Step | Change | FreeRTOS + CoreMark cycles | IPC |
| --- | --- | ---: | ---: |
| Before | | 275,491 | 1.207 |
| 1 + 2 | Iterative integer divider and 3-stage pipelined multiplier as their own units | 281,339 | 1.182 |
| 3 | Select and execute in separate cycles; ALUs and branch unit own their CDBs; speculative tag wake-up keeps dependent ALU operations back to back | 300,374 | 1.107 |
| 4 | Register files write on the rising edge | 300,374 | 1.107 |

Together the steps cost 9% of the cycles (8% IPC) on FreeRTOS + CoreMark, in
exchange for a much shorter clock period: the longest path in the Yosys
logic-depth proxy fell from 267 to 44 LUT levels. Vivado post-route timing
gives the real clock speed (see [FPGA Synthesis Estimate](FPGA.md#fpga-synthesis-estimate)).
The first Vivado synthesis after these steps measured -17.1 ns of slack at
50 MHz (about 27 MHz, from 8 MHz); its worst path was instruction selection,
which was then rewritten as parallel age compares and proven equivalent to
the old selection with a Yosys sequential equivalence check.
A measured trade-off: the small `system_workload` programs and the
divide-heavy `rv32im_alu` test now take more cycles than on the old in-order
core (932 vs 902, 1,040 vs 984, 14,504 vs 5,586), while FreeRTOS + CoreMark
still takes 21% fewer.

### Out-of-Order Core, Milestone 4: Tuning (October 2026)

Each option was measured on its own (`docs/PERFORMANCE.md` has every counter
for every step) and validated against Spike (thousands of random programs per
step) and in the CI container (Icarus 12) before the next one.

| Step | Change | FreeRTOS + CoreMark cycles | IPC |
| --- | --- | ---: | ---: |
| In-order dual-issue core | | 379,141 | 0.877 |
| OoO M3 (start of M4) | | 369,375 | 0.900 |
| 0 | dispatch-stall attribution counters (testbench only) | 369,375 | 0.900 |
| 1 | gshare predictor, branch targets at fetch, BTFN for cold branches | 352,921 | 0.942 |
| 2 | branch RS and checkpoints 2 -> 4 | 350,240 | 0.950 |
| 6 | store buffer drains every cycle (depth 8 measured: no gain) | 345,430 | 0.963 |
| 3 | slot 1 behind compressed/unaligned instructions; past not-taken branches | 315,867 | 1.053 |
| 4 | second integer ALU, 8-entry ALU RS, third CDB | **275,491** | **1.207** |
| 5 | FP CSR accesses (`fflags`, `frm`/`fcsr` reads) no longer serialize | 275,491 | 1.207 |

| Workload | In-order | OoO M3 | OoO M4 |
| --- | ---: | ---: | ---: |
| FreeRTOS + CoreMark | 379,141 | 369,375 | **275,491** (-27.3%) |
| `system_workload` | 902 | 941 | **805** (-10.8%) |
| `system_workload_benchmark` | 984 | 1,022 | **901** (-8.4%) |
| `rv32im_alu` | 5,586 | 6,865 | **3,856** (-31.0%) |
| `rv32i_control` | 1,024 | 1,031 | **801** (-21.8%) |
| `cache_stress` | 4,271 | 4,057 | **4,031** (-5.6%) |
| `fp_arith` | 86,804 | 93,138 | **51,620** (-40.5%) |

(Percentages are against the in-order core.) What the measurements showed:
81% of mispredicts were taken branches missing in the 8-entry BTB, so branch
targets are now computed from the instruction; branch-RS-full stalls were
mostly branches waiting on loads (8 entries only moved the stall to the
memory queue); the store buffer never needed more entries, just to stop
holding back drains during store bursts; and the largest single limit was
fetch, which filled slot 1 only behind a word-aligned 32-bit instruction;
and `fp_arith`, which reads `fflags` after almost every FP operation, was
throttled by CSR serialization until option 5 (FreeRTOS has no FP, so that
step leaves it unchanged). Every workload is now faster than on the in-order
core.

### Out-of-Order Core, Milestone 3: Store-to-Load Forwarding (October 2026)

| Workload | Metric | In-order dual-issue | OoO M1 | OoO M2 | OoO M3 |
| --- | --- | ---: | ---: | ---: | ---: |
| FreeRTOS + CoreMark | cycles | 379,141 | 397,592 | 375,765 | **369,375** |
| FreeRTOS + CoreMark | IPC | 0.877 | 0.837 | 0.885 | **0.900** |
| FreeRTOS + CoreMark | store-ordering stall cycles | 0 | 9,077 | 9,065 | 3 |
| `cache_stress` | cycles | 4,271 | 4,696 | 4,555 | **4,057** |
| `system_workload` | cycles | **902** | 1,001 | 964 | 941 |
| `system_workload_benchmark` | cycles | **984** | 1,102 | 1,058 | 1,022 |

Almost every M1/M2 store-ordering stall was a load waiting behind an older
store to a different address; those loads now issue at once, and loads that
read a just-stored value take it from the store queue. The out-of-order core
now leads the in-order one by 2.6% on FreeRTOS + CoreMark and 5.0% on
`cache_stress`. It still trails on integer-only code (one integer ALU:
`rv32im_alu` IPC 0.998 vs 1.227), on `fp_arith` (frequent `frm`/`fflags`
CSR accesses serialize the ROB), and slightly on the small system workloads.

### Out-of-Order Core, Milestone 2: Early Branch Recovery (October 2026)

| Workload | Metric | In-order dual-issue | OoO M1 | OoO M2 |
| --- | --- | ---: | ---: | ---: |
| FreeRTOS + CoreMark | cycles | 379,141 | 397,592 | **375,765** |
| FreeRTOS + CoreMark | IPC | 0.877 | 0.837 | **0.885** |
| `system_workload` | cycles | **902** | 1,001 | 964 |
| `system_workload_benchmark` | cycles | **984** | 1,102 | 1,058 |
| `rv32i_control` | cycles | **1,024** | 1,140 | 1,031 |

Recovering at execute instead of commit cuts FreeRTOS + CoreMark by 5.5%,
which puts the out-of-order core ahead of the in-order one there. The small
system workloads remain behind: their loads still wait for older stores
(M3), and integer-only code is limited by the single integer ALU. Mispredict
counts can rise slightly versus M1 because wrong-path branches now resolve
and recover before an older branch squashes them.

### Out-of-Order Core, Milestone 1 (October 2026)

| Workload | Metric | In-order dual-issue (before) | Out-of-order M1 |
| --- | --- | ---: | ---: |
| FreeRTOS + CoreMark | cycles | **379,141** | 397,592 |
| FreeRTOS + CoreMark | IPC | **0.877** | 0.837 |
| `system_workload` | cycles | **902** | 1,001 |
| `system_workload_benchmark` | cycles | **984** | 1,102 |

Milestone 1 is about correctness, and it is slower than the in-order core it
replaces: a mispredicted branch is recovered only when it reaches the ROB
head (11,824 mispredicts in the FreeRTOS run), and loads wait until every
older store has committed (9,077 such stall cycles). Those are the two
planned next milestones.

### Fully Associative Caches (October 2026)

The L1 I-cache, L1 D-cache, and L2 changed from 2-way set associative (LRU)
to fully associative, sharing one tag/replacement module (`rtl/mem/cache_tags.sv`).
Both tree pseudo-LRU and true LRU were implemented and measured; pseudo-LRU
is the default, and `IVERILOG_FLAGS=-DOTTER_TRUE_LRU` selects true LRU.

| Workload | Metric | 2-way LRU (before) | FA pseudo-LRU | FA true LRU |
| --- | --- | ---: | ---: | ---: |
| FreeRTOS + CoreMark | cycles | 381,132 | **379,141** | 379,407 |
| FreeRTOS + CoreMark | I-cache line fills | 2,178 | **890** | 1,049 |
| FreeRTOS + CoreMark | D-cache misses | **1,018** | 1,080 | 1,074 |
| FreeRTOS + CoreMark | misses served by L2 | 598 | 583 | **661** |
| `system_workload` | cycles | 910 | 902 | **900** |
| `system_workload_benchmark` | cycles | 993 | 984 | **982** |

Replacement-logic cost (Yosys generic synthesis of `cache_tags`, one lookup
port): 16 lines, 2,295 cells for pseudo-LRU vs 2,872 for true LRU (15 vs 64
replacement-state bits); 32 lines, 4,660 vs 6,106. With performance within
0.2% either way, pseudo-LRU is about 20-24% smaller, so it is the default.

Verification: `tb/tb_cache_tags.sv` checks both policies against independent
reference models (20,000 random operations); the lockstep flow
(`test_files/lockstep/cache_stress.s` plus 1,000 random programs) and the
full regression pass for both policies.

These snapshots are kept here so the project history stays visible.

### Historical Comparison

Captured on March 27, 2026 before the `IF1` / `IF2` split:

| Workload | Metric | Old 5-stage core | 6-stage predicted core | + store buffer core | 7-stage dual-issue core |
| --- | --- | ---: | ---: | ---: | ---: |
| `system_workload` | TB completion cycles | 1047 | 1034 | 1027 | 952 |
| `system_workload` | `flush_id` | 110 | 54 | 54 | 63 |
| `system_workload` | `flush_ex` | 131 | 111 | 111 | 120 |
| `system_workload_benchmark` | TB completion cycles | 1141 | 1113 | 1113 | 1049 |
| `system_workload_benchmark` | benchmark-window cycle delta (`last_leds`) | 804 | 800 | 800 | 759 |
| `system_workload_benchmark` | `flush_id` | 116 | 56 | 56 | 68 |
| `system_workload_benchmark` | `flush_ex` | 160 | 124 | 124 | 136 |

### 7-Stage Dual-Issue Snapshot

Captured on March 28, 2026:

| Workload | Metric | 7-stage dual-issue core RV32IMA |
| --- | --- | ---: |
| `system_workload` | TB completion cycles | 952 |
| `system_workload` | `flush_id` | 63 |
| `system_workload` | `flush_ex` | 120 |
| `system_workload_benchmark` | TB completion cycles | 1049 |
| `system_workload_benchmark` | benchmark-window cycle delta (`last_leds`) | 759 |
| `system_workload_benchmark` | `flush_id` | 68 |
| `system_workload_benchmark` | `flush_ex` | 136 |

### Current RV32IMAC Snapshot

Rerun on April 15, 2026:

| Workload | Metric | 7-stage RV32IMA core |
| --- | --- | ---: |
| `system_workload` | TB completion cycles | 914 |
| `system_workload` | `flush_id` | 36 |
| `system_workload` | `flush_ex` | 93 |
| `system_workload_benchmark` | TB completion cycles | 999 |
| `system_workload_benchmark` | benchmark-window cycle delta (`last_leds`) | 713 |
| `system_workload_benchmark` | `flush_id` | 37 |
| `system_workload_benchmark` | `flush_ex` | 105 |

### Post-Verification Snapshot

Rerun on October 15, 2026 after the bug fixes above (MRET and FENCE.I now
retire through the pipe instead of being killed in EX1):

| Workload | Metric | Before | After |
| --- | --- | ---: | ---: |
| `system_workload` | TB completion cycles | 914 | 910 |
| `system_workload` | `flush_ex` | 93 | 88 |
| `system_workload_benchmark` | TB completion cycles | 999 | 993 |
| `system_workload_benchmark` | `flush_ex` | 105 | 98 |

FreeRTOS + CoreMark (one iteration, GCC 16.1 `-O2`) on the same RTL:
PASS at cycle 381,132; 332,588 instructions retired (IPC 0.873); 84.9% of
control-flow instructions predicted correctly; I-cache 99.3% and D-cache
98.2% hit rate; 4.4% of instructions retired from the second issue slot.

### FreeRTOS + CoreMark Smoke Snapshot

Captured during the April 2026 software bring-up:

- `system_workload`: 914 TB completion cycles
- `system_workload_benchmark`: 999 TB completion cycles
- FreeRTOS/CoreMark simulation pass code: `201`
