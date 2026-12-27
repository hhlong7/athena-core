# Verification

How the core is checked, the latest results, and the bugs the checks found.

## Latest Verification Run

Run on October 21, 2026 on the out-of-order core (milestone 4) with
`bash tools/run_verification_quality.sh`:

- Directed regression suite: `24 / 24` passed
- Legacy randomized tests: store-buffer, cache-tag, and FP-unit unit tests
  plus `16 / 16` seeded programs
- Coverage report: 46 / 46 bins hit (47 with the optional L2)
- Assembler cross-check: 6,000 random instructions, 0 encoding mismatches
- Lockstep vs Spike: 14 directed + 200 random programs, ~144k retired
  instructions, 0 mismatches; across M4, an additional ~21,500 random
  programs (~12M instructions) also passed, plus the break-the-core
  campaigns below (~6,000 programs, ~5.4M instructions, invariants on)
- The same flow under CI's Icarus 12.0 (Ubuntu 24.04 container): all passed
- FreeRTOS + CoreMark: PASS
- Verilator lint: no RTL warnings (only `PROCASSINIT` style warnings in
  `tb/tb_core.sv`)

### External memory port (December 25, 2026)

With the optional external memory port added ([ARCHITECTURE.md](ARCHITECTURE.md#external-memory-optional)):

- Port off (the default): `24 / 24` regression tests with unchanged cycle counts,
  also with slow devices and with the optional L2; 114 lockstep programs match Spike
- Port on, every program's data in external memory with random waits: 113 lockstep
  programs with the default mix and 73 with the `ooo` stress mix match Spike
  (`tools/lockstep.py --xmem`)
- Port on, with the data cache cleared at random moments (`--xmem-inval`): 53 lockstep
  programs match Spike, and 25 more with the L2. Clearing in the middle of a cache
  fill, put in on purpose, was caught
- Four bugs put in on purpose (a store not waiting for memory, a cache fill
  counting words that had not arrived, a fence not waiting, an atomic leaving an
  old cache line) were all caught
- One real bug found and fixed on the way: with the L2 on, its refill data passed
  through a one-bit wire, because a signal was used above its declaration.
  `tools/build_sim.sh` now fails on such implicit wires

These ran on Icarus 13 and Verilator locally, not yet on CI's Icarus 12.

### Bugs found in the in-order core by the lockstep flow (fixed October 2026)

- D-cache refill wrote zero into word 7 of the line (in L1 and L2) when the
  missing load was a sub-word load at a non-zero byte offset
- Atomics stalled in EX1 lost their forwarded operands once the producer
  retired, so LR/SC/AMO could use a stale address or data value
- `jalr` did not clear bit 0 of a target computed from an odd register
- `mepc` dropped bit 1, so a trap from a 2-byte-aligned PC returned to the
  wrong address under RV32C
- Misaligned loads/stores silently returned 0 or dropped the write, and
  misaligned atomics stopped the simulation; they now trap precisely
- `misa` omitted A and C; `mret` cleared `mstatus.MPP` instead of keeping M;
  writing `misa` and executing `wfi` raised illegal-instruction exceptions
- Reserved `SYSTEM` encodings (funct3=100, non-zero rs1/rd on
  ecall/ebreak/mret) executed instead of trapping
- `mret` and `fence.i` were not counted in `minstret`
- A trap could overtake an older in-flight `csrw` to `mcause`/`mtval`
- `tools/run_regression.sh` printed results but never failed on a failing test

## Trying To Break The Out-Of-Order Core

After the out-of-order core was finished (milestones 1-4), it was attacked on
purpose, looking for bugs the normal flows might miss. No bug in the shipped
core was found.

| Attack | What it targets | Scale | Result |
| --- | --- | --- | --- |
| Per-cycle invariant checker (in `tb/tb_core.sv`) | Bookkeeping bugs that happen not to change an architectural result | Every cycle of every run below | No violations |
| Random lockstep programs, default mix | Everything, compared against Spike instruction by instruction | 3,000 programs, 1.7M instructions | All match Spike |
| `--profile ooo` stress mix, 1,500-instruction programs | Branches that resolve late (behind D-cache misses or FP divides) with both paths full of stores, loads, FP ops, `fflags` accesses, and nested branches; long ALU/M/load dependency chains | 2,000 programs, 2.7M instructions | All match Spike |
| Shrunk hardware: ROB 8, branch RS 2, ALU RS 2, memory queue 2, store queue 2, store buffer 2 | Full, stall, and wrap-around corners that the shipped sizes reach only rarely | 14 directed + 1,000 stress programs, 0.96M instructions | All match Spike |
| CI toolchain (Icarus 12, Verilator 5.020) with the checker on | Simulator-version differences | Full verification flow | All pass, lint clean |

The invariant checker verifies, every cycle:

- ROB: the occupancy count matches the valid entries, all inside the window
- Rename table: every busy register names a live ROB entry that writes it
- Reservation stations and the memory queue: every entry belongs to a live,
  unfinished ROB entry, and every operand still waiting names a live,
  unfinished, older producer, so no wake-up can be lost
- Store queue: live stores only, in program order
- The load in flight, unless squashed, belongs to a live, unfinished load
- Checkpoints: held only by live, unresolved branches
- CDBs: each broadcasts a live, unfinished entry, never two the same tag

It was validated by mutation: with the rename-table restore on a mispredict
disabled, it reports stale mappings on the very first recovery. Any
`ASSERT_FAIL` now fails the regression, random, and lockstep flows (before,
the regression only looked for `TB PASS`).

One limitation turned up: a reservation station with a single entry does not
simulate (its valid bit is never reset in Icarus), so 2 is the minimum
station size. The shipped design uses 2 or more everywhere.

Reproduce the campaigns with:

```bash
python3 tools/lockstep.py --no-directed --random 3000 --seed-base 900000
python3 tools/lockstep.py --no-directed --profile ooo --length 1500 --random 2000
```

### Bugs found while building the out-of-order core

Each was caught by the verification flow before the milestone was reported:

- M1: the testbench logged a retired register by reading the register file,
  which slot 1 had already overwritten when both commit slots wrote the same
  register in one cycle (a checker bug, not an RTL bug)
- M1: two performance counters (fence wait, store-ordering stall) no longer
  counted anything once fences and loads waited in new places
- M2: a deadlock (1 random program in about 2,500): in a recovery cycle the
  LSU output buffer handed a younger result to the CDB, an older load filled
  the freed buffer in the same cycle, and the squash then erased the older
  load's result
- M4: the first gshare version predicted every cold branch taken, slowing
  short programs (and polluting the I-cache with wrong-path fetches); cold
  backward branches are now predicted taken and cold forward ones not taken
- M4: a store-buffer drain rule from the in-order core held back drains
  during store bursts and filled the buffer; removing it also made one
  directed test's expectation (a full buffer) obsolete
- M4 option 5: a faulting FP CSR access (FS off) took the new fast path and
  never completed
- CI only (Icarus 12 / Verilator 5.020): `always_comb` blocks sharing a
  function, or reading their own outputs, re-triggered each other forever at
  time 0 (the FP-subset commit's CI run hit the 1-hour limit); `break` and
  `continue` were rejected; a local array in `always_comb` crashed the
  simulator; Verilator could not unroll a 512-entry reset loop or the
  64 x 4 checkpoint update loop
