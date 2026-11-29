#!/usr/bin/env python3
"""Turn a cycle trace of the out-of-order core into the pipeline animation
(docs/viz/ooo_pipeline.html: tools/pipeline_viz_template.html with the trace
data filled in).

  python3 tools/pipeline_viz.py                      # build and trace the demos
  python3 tools/pipeline_viz.py --elf prog.elf       # trace another program
  python3 tools/pipeline_viz.py --trace t.jsonl --elf prog.elf   # reuse a trace

The demos (software/viz_demo/*.S, listed in SCENARIOS) each show one
behavior of the core; the page has a tab per demo.

The trace comes from tb_core.sv (+PIPE_TRACE=file): one JSON line per cycle
with the dispatched instructions (ROB tag, PC), the reservation stations'
entries and operand readiness, what issues and executes, the CDB
broadcasts, the ROB head and done bits, commits, and branch recoveries. This
script follows each dynamic instruction through those events (a ROB tag is
reused once its instruction commits or is squashed) and writes, per cycle,
where every instruction is and what happened, plus the disassembly.
"""
from __future__ import annotations

import argparse
import json
import pathlib
import re
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
DEMOS = ROOT / "software" / "viz_demo"
# (source, tab title, one-line summary shown above the diagram)
SCENARIOS = [
    ("ooo_demo.S", "Overview",
     "A divide and a cache miss with independent work around them, result buses waking waiting "
     "integer and floating-point instructions, and a loop exit that mispredicts."),
    ("ilp.S", "Parallel vs chained",
     "Independent instructions run two per cycle; a dependency chain runs one per cycle; two chains "
     "interleaved get back to two."),
    ("branches.S", "Branches",
     "An if that alternates inside a loop, and a call/return each iteration. The alternating branch "
     "mispredicts every other time and the loop exit once; each squashes the wrong path. The return "
     "is always predicted right (return address stack)."),
    ("memory.S", "Memory",
     "Two loads that miss the D-cache, a load that reads a value a store has not written yet, then "
     "hits on the refilled lines."),
    ("fp.S", "Floating point",
     "FP instructions use the same stations-and-bus machinery but have their own units: a divide runs "
     "for about 30 cycles while a dot product goes through the pipelined multiplier and a tree of adds."),
    ("rob_full.S", "Reorder buffer full",
     "A 35-cycle divide holds up commit: the 20 instructions after it finish, fill the reorder "
     "buffer and stop decode, then commit two per cycle."),
]
CROSS = "riscv64-unknown-elf-"
ROB_SIZE = 16
PASS_CODE = 77


def run(cmd, cwd=None):
    result = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True)
    if result.returncode != 0:
        sys.exit(f"{' '.join(map(str, cmd))} failed:\n{result.stdout}{result.stderr}")
    return result.stdout


def build_demo(src: pathlib.Path, work: pathlib.Path) -> pathlib.Path:
    elf = work / (src.stem + ".elf")
    run([CROSS + "gcc", "-march=rv32imafc_zicsr", "-mabi=ilp32", "-nostdlib", "-nostartfiles",
         "-T", str(ROOT / "software" / "freertos_coremark" / "linker.ld"), str(src), "-o", str(elf)])
    return elf


def make_trace(elf: pathlib.Path, sim: pathlib.Path, work: pathlib.Path, max_cycles: int) -> pathlib.Path:
    """Simulate elf (sim is a compiled tb_core) and return its trace file."""
    run_dir = work / elf.stem
    run_dir.mkdir(exist_ok=True)
    run([CROSS + "objcopy", "-O", "binary", str(elf), str(run_dir / "prog.bin")])
    run([sys.executable, str(ROOT / "tools" / "elf_to_mem.py"), str(run_dir / "prog.bin"), str(run_dir / "Test_All.mem")])
    trace = run_dir / "trace.jsonl"
    run(["vvp", "-n", str(sim), f"+PASS_SSEG={PASS_CODE}", f"+MAX_CYCLES={max_cycles}",
         f"+PIPE_TRACE={trace}", f"+PIPE_TRACE_MAX={max_cycles}"], cwd=run_dir)
    return trace


def disassemble(elf: pathlib.Path) -> dict[int, str]:
    """PC -> assembly text (with the usual aliases: li, mv, bnez, ...)."""
    asm = {}
    for line in run([CROSS + "objdump", "-d", str(elf)]).splitlines():
        m = re.match(r"\s*([0-9a-f]+):\s+[0-9a-f]+\s+(\S+)\s*(.*)$", line)
        if not m:
            continue
        pc, op, args = int(m.group(1), 16), m.group(2), m.group(3)
        args = re.sub(r"\s*#.*$", "", args)                 # objdump comments
        args = re.sub(r"\s*<[^>]*>", "", args)              # symbol annotations
        asm[pc] = f"{op} {args}".strip()
    return asm


def age(tag: int, head: int) -> int:
    return (tag - head) % ROB_SIZE


def build(trace_path: pathlib.Path, asm: dict[int, str]) -> dict:
    records = [json.loads(line) for line in trace_path.read_text().splitlines() if line.strip()]
    insts = []                 # one per dynamic instruction
    live = {}                  # ROB tag -> instruction index
    frames = []
    committed = 0
    ooo_done = 0

    for r in records:
        head, count, done_bits = r["rob"]
        events = []

        # Dispatch: a new dynamic instruction per (tag, pc).
        dispatched = []
        for tag, pc, _ir in r["d"]:
            idx = len(insts)
            insts.append({"pc": pc, "asm": asm.get(pc, f"0x{pc:x}"), "tag": tag,
                          "dispatch": r["c"], "issue": None, "complete": None,
                          "commit": None, "squash": None, "unit": None})
            live[tag] = idx
            dispatched.append(idx)

        # Where everything is this cycle.
        stations = {}
        for name, entries in r["rs"].items():
            stations[name] = [[live[t], r1, r2] for t, r1, r2 in entries if t in live]
        units = {}
        for unit, tag in r["ex"]:
            if tag in live:
                units.setdefault(unit, []).append(live[tag])
        issued = []
        for unit, tag in r["iss"]:
            if tag in live:
                i = live[tag]
                issued.append([unit, i])
                if insts[i]["issue"] is None:
                    insts[i]["issue"] = r["c"]
                    insts[i]["unit"] = unit
        cdb = []
        finishing = {tag for tag, _value in r["cdb"]}
        for tag, value in r["cdb"]:
            if tag not in live:
                continue
            i = live[tag]
            cdb.append([i, value])
            if insts[i]["complete"] is None:
                insts[i]["complete"] = r["c"]
                # Finished out of order: an older instruction is still unfinished
                # (not done, and not finishing in this same cycle).
                older_waiting = any(
                    age(t, head) < age(tag, head) and not (done_bits >> t) & 1 and t not in finishing
                    for t in live)
                if older_waiting:
                    ooo_done += 1
                    insts[i]["ooo"] = True

        rob = []
        for k in range(count):
            t = (head + k) % ROB_SIZE
            if t in live:
                rob.append([t, live[t], (done_bits >> t) & 1])

        commits = []
        for tag in r["cm"]:
            if tag in live:
                i = live.pop(tag)
                insts[i]["commit"] = r["c"]
                commits.append(i)
                committed += 1

        squashed = []
        if r["rec"] >= 0:
            rec_age = age(r["rec"], head)
            for t in list(live):
                if age(t, head) > rec_age:
                    i = live.pop(t)
                    insts[i]["squash"] = r["c"]
                    squashed.append(i)
            events.append(f"Mispredicted branch at {asm.get(insts[live[r['rec']]]['pc'], '')!s}: "
                          f"{len(squashed)} younger instruction(s) squashed, fetch restarts")
        if r["fl"]:
            for t in list(live):
                i = live.pop(t)
                insts[i]["squash"] = r["c"]
                squashed.append(i)
            events.append("Pipeline flush")

        frames.append({
            "c": r["c"],
            "pc": r.get("pc", 0),
            "fetch": r.get("fh", 0),
            "imiss": r.get("miss", 0),
            "fq": [[pc, asm.get(pc, "")] if pc >= 0 else None for pc in r["fq"]],
            "disp": dispatched,
            "rs": stations,
            "units": units,
            "iss": issued,
            "cdb": cdb,
            "rob": rob,
            "head": head,
            "count": count,
            "commit": commits,
            "squash": squashed,
            "events": events,
            "committed": committed,
            "ooo": ooo_done,
        })

    first = frames[0]["c"] if frames else 0
    return {
        "rob_size": ROB_SIZE,
        "program": sorted(([pc, text] for pc, text in asm.items()), key=lambda x: x[0]),
        "insts": insts,
        "frames": frames,
        "first_cycle": first,
    }


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--elf", type=pathlib.Path, help="program to trace (default: build the demo)")
    ap.add_argument("--trace", type=pathlib.Path, help="use this trace instead of simulating")
    ap.add_argument("--max-cycles", type=int, default=400)
    ap.add_argument("--out", type=pathlib.Path, default=ROOT / "docs" / "viz" / "ooo_pipeline.html")
    args = ap.parse_args()

    programs = []
    with tempfile.TemporaryDirectory(prefix="otter_viz_") as tmp:
        work = pathlib.Path(tmp)
        sim = None
        if not args.trace:
            sim = work / "tb.vvp"
            run([str(ROOT / "tools" / "build_sim.sh"), str(sim)], cwd=ROOT)
        if args.elf:
            jobs = [(args.elf, args.elf.stem, "")]
        else:
            jobs = [(build_demo(DEMOS / src, work), title, blurb) for src, title, blurb in SCENARIOS]
        for elf, title, blurb in jobs:
            trace = args.trace or make_trace(elf, sim, work, args.max_cycles)
            data = build(trace, disassemble(elf))
            data.update(title=title, blurb=blurb)
            programs.append(data)
            done = sum(1 for i in data["insts"] if i["commit"] is not None)
            squashed = sum(1 for i in data["insts"] if i["squash"] is not None)
            print(f"{title}: {len(data['frames'])} cycles, {len(data['insts'])} dynamic instructions "
                  f"({done} committed, {squashed} squashed)")

    args.out.parent.mkdir(parents=True, exist_ok=True)
    template = (ROOT / "tools" / "pipeline_viz_template.html").read_text()
    payload = json.dumps({"programs": programs}, separators=(",", ":")).replace("</", "<\\/")
    args.out.write_text(template.replace("/*TRACE_JSON*/", payload))
    print(f"-> {args.out}")


if __name__ == "__main__":
    main()
