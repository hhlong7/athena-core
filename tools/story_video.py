#!/usr/bin/env python3
"""Build the captioned story page: docs/viz/ooo_story.html.

Simulates software/viz_demo/story.S on the core (tb_core +PIPE_TRACE) and puts
the trace into tools/story_video_template.html. Open the page to watch it, or
render it to docs/media/athena_story.mp4 with tools/record_story_video.mjs.

    python3 tools/story_video.py
"""
import json
import pathlib
import tempfile

import pipeline_viz as viz

OUT = viz.ROOT / "docs" / "viz" / "ooo_story.html"


def main() -> None:
    with tempfile.TemporaryDirectory(prefix="athena_story_") as tmp:
        work = pathlib.Path(tmp)
        sim = work / "tb.vvp"
        viz.run([str(viz.ROOT / "tools" / "build_sim.sh"), str(sim)], cwd=viz.ROOT)
        elf = viz.build_demo(viz.DEMOS / "story.S", work)
        data = viz.build(viz.make_trace(elf, sim, work, 400), viz.disassemble(elf))
    template = (viz.ROOT / "tools" / "story_video_template.html").read_text()
    payload = json.dumps(data, separators=(",", ":")).replace("</", "<\\/")
    OUT.write_text(template.replace("/*TRACE_JSON*/null", payload))
    print(f"-> {OUT}")


if __name__ == "__main__":
    main()
