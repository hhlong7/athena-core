#!/usr/bin/env python3
"""Encode the pipeline animation frames into a video and a README GIF.

Frames come from tools/record_pipeline_video.mjs (one folder of PNGs per
program, plus frames.json). Writes:

  <out>/athena_pipeline.mp4       every program, back to back (H.264, 24 fps)
  <out>/athena_pipeline_overview.gif   the first program only, smaller, for the README

  python3 tools/make_pipeline_video.py <frames_dir> [out_dir]

Needs an ffmpeg with libx264 (on PATH, or FFMPEG=/path/to/ffmpeg; the
imageio-ffmpeg pip package ships one).
"""
import json
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile


def ffmpeg() -> str:
    exe = os.environ.get("FFMPEG") or shutil.which("ffmpeg")
    if not exe:
        try:
            import imageio_ffmpeg
            exe = imageio_ffmpeg.get_ffmpeg_exe()
        except ImportError:
            sys.exit("ffmpeg not found: install it, set FFMPEG, or pip install imageio-ffmpeg")
    return exe


def main() -> None:
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    frames = pathlib.Path(sys.argv[1])
    out = pathlib.Path(sys.argv[2] if len(sys.argv) > 2 else "docs/media")
    out.mkdir(parents=True, exist_ok=True)
    meta = json.loads((frames / "frames.json").read_text())
    fps = meta["fps"]
    ff = ffmpeg()

    # One numbered sequence across every program, linked rather than copied.
    with tempfile.TemporaryDirectory() as tmp:
        n = 0
        for prog in meta["programs"]:
            for f in sorted(pathlib.Path(prog["dir"]).glob("*.png")):
                os.symlink(f.resolve(), pathlib.Path(tmp) / f"{n:06d}.png")
                n += 1
        mp4 = out / "athena_pipeline.mp4"
        subprocess.run([ff, "-y", "-loglevel", "error", "-framerate", str(fps),
                        "-i", f"{tmp}/%06d.png",
                        "-vf", "scale=trunc(iw/2)*2:trunc(ih/2)*2",
                        "-c:v", "libx264", "-pix_fmt", "yuv420p", "-crf", "26",
                        "-preset", "slow", "-movflags", "+faststart", str(mp4)], check=True)
        print(f"{mp4}: {n} frames, {n / fps:.0f} s, {mp4.stat().st_size / 1e6:.1f} MB")

    first = meta["programs"][0]
    gif = out / "athena_pipeline_overview.gif"
    vf = ("fps=12,scale=960:-1:flags=lanczos,split[a][b];"
          "[a]palettegen=max_colors=96:stats_mode=diff[p];"
          "[b][p]paletteuse=dither=none:diff_mode=rectangle")
    subprocess.run([ff, "-y", "-loglevel", "error", "-framerate", str(fps),
                    "-i", f"{first['dir']}/%05d.png", "-vf", vf, str(gif)], check=True)
    print(f"{gif}: {first['title']}, {gif.stat().st_size / 1e6:.1f} MB")


if __name__ == "__main__":
    main()
