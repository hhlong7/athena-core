# Architecture

The design in detail. The overview and the block diagram are in the [README](../README.md).

## Supported ISA

Current software target:

```text
rv32imac_zicsr_zifencei     (integer software, e.g. FreeRTOS + CoreMark)
rv32imafc_zicsr_zifencei    (FP tests; F is the subset listed below)
```

Implemented ISA pieces:

| Extension | Description |
| --- | --- |
| `RV32I` | Base 32-bit integer instruction set |
| `RV32M` | Integer multiply and divide |
| `RV32A` | Atomic instructions including `LR/SC` and AMOs |
| `RV32C` | Compressed 16-bit instruction support |
| `F` (subset) | Single-precision `fadd.s`, `fsub.s`, `fmul.s`, `fdiv.s`, `flw`, `fsw` (and `c.flw`, `c.fsw`, `c.flwsp`, `c.fswsp`), 32 FP registers, `fcsr`/`frm`/`fflags`, `mstatus.FS` |
| `Zicsr` | CSR read/modify/write instructions |
| `Zifencei` | Instruction-stream synchronization with `fence.i` |

Related system support included in the core:

- machine-mode CSR, trap, and `mret` handling (M-only hart: `mstatus.MPP`
  reads as M, `mtvec` is direct mode, `wfi` is a no-op)
- precise address-misaligned exceptions for loads, stores, and atomics
- IEEE-754 single precision: all five rounding modes (static or `frm`),
  subnormals, canonical NaNs, and all five exception flags; other F
  instructions (FMA, conversions, compares, moves) raise illegal-instruction
- timer interrupt support
- MMIO-backed software-visible I/O path
- verification workloads covering arithmetic, control flow, cache behavior,
  atomics, compressed instructions, CSR operations, traps, and `fence.i`

## Out-of-Order Core

| Structure | Size | Notes |
| --- | --- | --- |
| Fetch / dispatch / commit width | 2 / 2 / 2 | in order; slot 1 is fetched behind compressed and unaligned instructions and behind a branch predicted not-taken; slot 1 commits only simple instructions alongside slot 0 |
| Reorder buffer | 16 entries | the ROB index is the rename tag |
| Rename table | 64 entries | x0-x31 and f0-f31: busy bit + ROB tag |
| Integer ALU RS | 8 | issues the two oldest ready entries to two ALUs, which execute next cycle from registers |
| Integer multiply / divide RS | 2 / 2 | 3-stage pipelined multiplier (DSP slices); iterative radix-2 divider (about 35 cycles) |
| Branch RS | 4 | branches, `jal`, `jalr`; each holds one rename-table checkpoint |
| Memory queue / store queue | 8 / 4 | in order; stores wait in the store queue until commit and forward to younger loads |
| FP add / mul / div RS | 2 / 2 / 2 | |
| Common data buses | 3 | ALU 0, ALU 1, and the branch unit own CDB 0, 1, and 2 when they execute; `CdbArbiter` gives the free buses to the oldest of the other seven units' results |
| Branch predictor | 512 + 16 + 4 | gshare counters (halfword-indexed) XOR 8-bit speculative history, repaired on a mispredict; branch and `jal` targets computed at fetch; BTB for other `jalr`; RAS for returns |

Operands are read at dispatch from the register files or the ROB (finished
results); otherwise the RS entry waits for the producer's tag, and also
checks the CDBs as it is written, so a value broadcast in the dispatch cycle
is not missed. Each station selects in one cycle and its unit executes in the
next, from a register. To keep dependent ALU instructions issuing back to
back, a selected ALU instruction broadcasts its tag at once (a speculative,
tag-only wake-up): waiting consumers in the ALU, branch, and multiplier
stations become ready the next cycle, which is exactly when the ALU drives
the value on its own CDB, and take it from there. CSR accesses, atomics, fences, `mret`, and `wfi`
serialize: they dispatch into an empty ROB and execute as they commit. FP CSR
accesses that cannot change the rounding mode (any `fflags` access, and
reads of `frm`/`fcsr`) do not: they dispatch normally, read the CSR when they
reach the ROB head (after every older FP operation has accrued its flags),
and broadcast the value on a CDB to wake their dependents.
Exceptions, interrupts, `mret`, and `fence.i` are handled at the ROB head
with a full flush, so all state changes are precise.

Branch recovery happens at execute. Each branch or jump saves a checkpoint
of the rename table at dispatch (commits keep clearing busy bits inside the
checkpoints). When it resolves as mispredicted, in the cycle it executes,
fetch is redirected, the rename table is restored from the checkpoint, and
everything younger is squashed: the ROB tail, reservation-station and
memory-queue entries, the store-queue tail, the load in flight, the LSU
output buffer, FP and integer-multiply pipeline stages (live bits), and a
running FP or integer divide. Older
work keeps executing. The branch predictor's BHT and BTB train at commit;
the RAS updates at dispatch.

Loads use store-to-load forwarding. The memory queue is in order, so when a
load reaches its head every older store is already in the store queue with
its address and data. The youngest overlapping store forwards its data if it
covers every byte the load reads (the load completes without a cache
access); a partial overlap waits for those stores to commit; a load with no
overlapping store goes straight to the store buffer and caches. MMIO loads
still wait for all older stores, keeping device accesses in program order.

Slow devices use `IOBUS_READY`: a device load or store stays on the bus until it
is high (tied high in the board and ASIC tops, which gives the original
one-cycle bus). A device store leaves the store buffer only when the device
takes it. A device load can be on a wrongly predicted path; if it is squashed
while the device is busy, its read stays on the bus until the device answers,
and newer stores wait behind it. So device reads must have no side effects.

### External memory (optional)

`OTTER_MCU #(.XMEM(1))` adds a second data memory at `0x8000_0000` to
`0x8FFF_FFFF`, reached through the `XMEM_*` ports. The default is 0: the board and
ASIC builds tie the ports off, and every regression test takes the same number of
cycles as before the ports existed. Instructions still come only from the 64 KB
of on-chip memory.

- **Loads** are cached like on-chip data. A D-cache miss is one burst of eight
  words.
- **Stores** go out one at a time after commit. The core is released when the
  port accepts the store; `fence` waits until `XMEM_IDLE` says every accepted
  store has reached memory.
- **Atomics** read one word, then write one word.
- **Another master on the same memory:** after it has written, it holds `XMEM_INVAL`
  until `XMEM_INVAL_READY`. The data cache (and the L2) then forgets every line, so
  later loads read the new contents. Stores are written through, so nothing is lost.
- **Port rules:** a request holds still until `XMEM_READY`, which must not depend
  on `XMEM_REQ`. Read words come back in order, one per `XMEM_RVALID` cycle, and
  the core always takes them.

Milestones: M1 Tomasulo back end, M2 early branch recovery, M3 store-queue
forwarding, M4 tuning, M5 FPGA timing closure (all done; see the performance
section and [`docs/TIMING_CLOSURE_PLAN.md`](TIMING_CLOSURE_PLAN.md)). Ideas not
done: return-stack repair on mispredicts, and a 32-entry ROB (ROB-full
stalls are about 9k cycles of FreeRTOS + CoreMark).

## Floating-Point Units

| Unit | Instructions | Structure | Latency | Throughput |
| --- | --- | --- | --- | --- |
| `rtl/exec/fp_adder.sv` | `fadd.s`, `fsub.s` | 3-stage pipeline (align / add+normalize / round) | 3 cycles | 1 per cycle |
| `rtl/exec/fp_multiplier.sv` | `fmul.s` | 3-stage pipeline (unpack / 24x24 multiply / normalize+round) | 3 cycles | 1 per cycle |
| `rtl/exec/fp_divider.sv` | `fdiv.s` | iterative restoring divider, 1 quotient bit per cycle | 28 cycles (1 setup + 27 quotient bits) | 1 at a time |

Each unit has its own reservation station. The adder and multiplier accept a
new operation every cycle and hold their pipeline only when their result
loses CDB arbitration; the divider takes one operation at a time while other
units keep executing around it.

Verification: `tb/tb_fpu_units.sv` checks the three units against an
exact-rational reference model (`tools/fp_ref.py`, 150,000 vectors), and the
lockstep flow checks the integrated core against Spike with
`test_files/lockstep/fp_arith.s` (300 operand pairs through every operation
and rounding mode, generated by `tools/gen_fp_lockstep.py`),
`test_files/lockstep/fp_system.s` (FS gating and transitions, FP CSRs,
traps, compressed FP loads/stores, dependencies), and random programs that
mix FP with all other traffic.

## Architecture Diagrams

Top-level block view of the core:

<p align="center">
  <img src="images/otter_mcu_block.svg" alt="OTTER_MCU top-level block diagram" width="800">
</p>

Deeper module hierarchy view extracted from the RTL:

<p align="center">
  <img src="images/otter_mcu_hierarchy.svg" alt="OTTER_MCU module hierarchy diagram" width="800">
</p>

## Learn The Project

1. `rtl/core/otter_mcu_ooo.sv` (module `OTTER_MCU`)
   Main core RTL: front end, rename/dispatch, execution units, CDBs, commit.
   The out-of-order building blocks are `rtl/pkg/ooo_pkg.sv`, `rtl/core/DispatchDecode.sv`,
   `rtl/core/RenameTable.sv`, `rtl/core/ReservationStation.sv`, `rtl/core/ReorderBuffer.sv`,
   `rtl/core/CdbArbiter.sv`, and `rtl/exec/LoadStoreUnit.sv`.
2. `tb/tb_core.sv`
   Main testbench, pass/fail behavior, and verification checks.
3. `test_files/asm/`
   Directed assembly tests used by the regression flow.
4. `tools/lockstep.py`, `tools/run_regression.sh`, `tools/run_random_tests.py`
   How the project is tested; `lockstep.py` compares the core against Spike,
   with programs from `test_files/lockstep/` and `tools/lockstep_random.py`.
5. `tools/perf_snapshot.py` and `docs/PERFORMANCE.md`
   How performance is measured and the history of every core version.
6. `software/freertos_coremark/`
   A small software workload that boots FreeRTOS and runs CoreMark in
   simulation.

Other useful files:

- `rtl/mem/StoreBuffer.sv`, `rtl/mem/datacache.sv`, `rtl/mem/l2cache.sv` for the memory path;
  `rtl/mem/cache_tags.sv` holds the shared fully associative tag/replacement logic
  (unit-tested by `tb/tb_cache_tags.sv`)
- `rtl/core/BranchPredictor.sv`, `rtl/core/FrontendPacketBuilder.sv`, `rtl/core/RVCExpander.sv` for the
  front end
- `rtl/core/CSR_FILE.sv`, `rtl/core/AtomicDecode.sv` for system and atomic support (atomics
  execute in `rtl/exec/LoadStoreUnit.sv`)
- `docs/diagrams/*.dot`: Graphviz sources of the diagrams above
- `board/zybo/` (top, pins, board testbench) and `board/uart.sv` for the Zybo Z7-20; `board/basys3/OTTER_Wrapper_v1_03.sv` and `board/basys3/Basys3_Master.xdc` are the original Basys 3 wrapper (the core no longer fits a Basys 3)
