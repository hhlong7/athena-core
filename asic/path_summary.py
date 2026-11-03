#!/usr/bin/env python3
"""Summarize an OpenSTA path report: the estimated maximum clock, and the worst
slack and logic depth per start/end module pair, like the Vivado summary."""
import re
import sys


def module(name: str) -> str:
    # CORE.OTTER_LSU.sq_count[2]$_SDFF_PP0_ -> OTTER_LSU; ports -> (port)
    parts = name.split(".")
    if len(parts) == 1:
        return "(port)"
    return parts[1] if parts[0] == "CORE" and len(parts) > 2 else "core"


text = open(sys.argv[1]).read()
worst = {}
for block in text.split("Startpoint: ")[1:]:
    start = block.split()[0]
    end = re.search(r"Endpoint: (\S+)", block).group(1)
    slack = float(re.search(r"(-?\d+\.\d+)\s+slack", block).group(1))
    levels = len(re.findall(r"/(?:Z|ZN|S|CO|Q|QN) \(", block)) - 1
    key = (module(start), module(end))
    if key not in worst or slack < worst[key][0]:
        worst[key] = (slack, levels, start, end)

paths = sorted(worst.items(), key=lambda kv: kv[1][0])
print(f"{'slack (ns)':>10} {'levels':>6}  start -> end")
for (src, dst), (slack, levels, _start, _end) in paths[:20]:
    print(f"{slack:10.2f} {levels:6d}  {src} -> {dst}")
