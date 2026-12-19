// Renders docs/viz/ooo_story.html to an MP4, frame by frame (so the result does
// not depend on how fast this machine draws).
//
//   npm install playwright-core            # once, in the repo root
//   node tools/record_story_video.mjs --ffmpeg /path/to/ffmpeg
//
// With --out something.gif it writes a looping GIF instead (the README's):
//   node tools/record_story_video.mjs --speed 2 --fps 15 --width 1080 --out docs/media/athena_story.gif
//
// Options: --page, --out, --fps, --speed, --width (GIF), --stills "t1,t2,..." (PNG stills into --out, a
// directory, instead of a video). Uses the installed Google Chrome.
import { createRequire } from "node:module";
import { execFileSync, spawn } from "node:child_process";
import { once } from "node:events";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { pathToFileURL } from "node:url";

const require = createRequire(path.join(process.cwd(), "x.js"));
const { chromium } = require("playwright-core");
const opt = (name, dflt) => { const i = process.argv.indexOf("--" + name); return i < 0 ? dflt : process.argv[i + 1]; };
const root = path.resolve(import.meta.dirname, "..");
const page_path = path.resolve(opt("page", path.join(root, "docs/viz/ooo_story.html")));
const out = path.resolve(opt("out", path.join(root, "docs/media/athena_story.mp4")));
const fps = Number(opt("fps", 30)), speed = Number(opt("speed", 1)), width = Number(opt("width", 960));
const gif = out.endsWith(".gif"), ffmpeg = opt("ffmpeg", "ffmpeg");

const browser = await chromium.launch({ channel: "chrome" });
const page = await browser.newPage();
page.on("pageerror", e => { console.error(e); process.exit(1); });
await page.goto(pathToFileURL(page_path).href + "#record");
await page.evaluate(() => window.ready.then(() => 0));
const total = await page.evaluate(() => window.story.total);

if (opt("stills")) {
  fs.mkdirSync(out, { recursive: true });
  for (const t of opt("stills").split(",").map(Number))
    fs.writeFileSync(path.join(out, `t${String(t.toFixed(1)).padStart(5, "0")}.png`),
      Buffer.from(await page.evaluate(x => window.story.grab(x, "image/png"), t), "base64"));
  console.log(JSON.stringify(await page.evaluate(() => ({ total: story.total, start: story.start, order: story.order, result: story.result }))));
} else {
  // A GIF goes through a lossless copy first: compression noise would bloat it.
  const tmp = gif ? fs.mkdtempSync(path.join(os.tmpdir(), "athena_gif_")) : null;
  const video = gif ? path.join(tmp, "frames.mkv") : out;
  const encode = gif
    ? ["-vf", `scale=${width}:-2:flags=lanczos`, "-c:v", "libx264rgb", "-preset", "ultrafast", "-qp", "0"]
    : ["-c:v", "libx264", "-preset", "slow", "-crf", "18", "-vf", "scale=in_range=pc:out_range=tv:out_color_matrix=bt709,format=yuv420p",
       "-colorspace", "bt709", "-color_primaries", "bt709", "-color_trc", "bt709", "-color_range", "tv", "-movflags", "+faststart"];
  const ff = spawn(ffmpeg, ["-y", "-loglevel", "error", "-f", "image2pipe", "-c:v", gif ? "png" : "mjpeg", "-framerate", String(fps), "-i", "-",
    ...encode, video], { stdio: ["pipe", "inherit", "inherit"] });
  const closed = once(ff, "close");
  const n = Math.round(total / speed * fps);
  for (let i = 0; i < n; i++) {
    const buf = Buffer.from(await page.evaluate(([t, type]) => window.story.grab(t, type), [i / fps * speed, gif ? "image/png" : "image/jpeg"]), "base64");
    if (!ff.stdin.write(buf)) await once(ff.stdin, "drain");
    if (i % 600 === 0) console.log(`${i}/${n}`);
  }
  ff.stdin.end();
  const [code] = await closed;
  if (code) process.exit(code);
  if (gif) {
    const palette = path.join(tmp, "palette.png"), run = args => execFileSync(ffmpeg, ["-y", "-loglevel", "error", ...args], { stdio: "inherit" });
    run(["-i", video, "-vf", "palettegen=max_colors=64:stats_mode=full", palette]);
    run(["-i", video, "-i", palette, "-lavfi", "paletteuse=dither=none:diff_mode=rectangle", "-loop", "0", out]);
    fs.rmSync(tmp, { recursive: true });
  }
  console.log(`-> ${out} (${n} frames, ${(total / speed).toFixed(1)} s)`);
}
await browser.close();
