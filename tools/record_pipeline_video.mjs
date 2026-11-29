// Records docs/viz/ooo_pipeline.html as a sequence of PNG frames, one
// program (tab) at a time, for tools/make_pipeline_video.py to encode.
//
// Each clock cycle is shown for 1/CPS seconds. The page's CSS transitions
// (instructions sliding between blocks) are paused and stepped with the Web
// Animations API, so every frame is exact and the result does not depend on
// how fast the machine takes screenshots.
//
//   node tools/record_pipeline_video.mjs <page.html> <out_dir> [fps] [cycles_per_s]
//
// Needs playwright-core (npm) and Google Chrome.

import { chromium } from "playwright-core";
import fs from "node:fs";
import path from "node:path";
import url from "node:url";

const [page_html, outDir, fpsArg, cpsArg] = process.argv.slice(2);
if (!page_html || !outDir) {
  console.error("usage: node record_pipeline_video.mjs <page.html> <out_dir> [fps] [cycles_per_s]");
  process.exit(2);
}
const FPS = Number(fpsArg || 24);
const CPS = Number(cpsArg || 2);
const perCycle = Math.round(FPS / CPS);

const browser = await chromium.launch({ channel: "chrome" });
const page = await browser.newPage({ viewport: { width: 1600, height: 1000 }, deviceScaleFactor: 1 });
await page.goto(url.pathToFileURL(path.resolve(page_html)).href);
// Frame the schematic, narration and program listing; drop the page footer.
await page.addStyleTag({ content: ".foot { display: none !important; } body { margin: 0; padding: 16px; }" });
const wrap = page.locator(".wrap");
const tabs = await page.locator("#tabs button").allTextContents();

const meta = [];
for (let k = 0; k < tabs.length; k++) {
  const dir = path.join(outDir, String(k).padStart(2, "0"));
  fs.mkdirSync(dir, { recursive: true });
  await page.locator("#tabs button").nth(k).click();
  const last = Number(await page.locator("#scrub").getAttribute("max"));
  let n = 0;
  const shot = async () => {
    await wrap.screenshot({ path: path.join(dir, `${String(n).padStart(5, "0")}.png`) });
    n++;
  };
  const dup = () => {
    const prev = path.join(dir, `${String(n - 1).padStart(5, "0")}.png`);
    fs.copyFileSync(prev, path.join(dir, `${String(n).padStart(5, "0")}.png`));
    n++;
  };
  // Hold the first cycle a little longer so the viewer can read the setup.
  await shot();
  for (let i = 1; i < perCycle * 2; i++) dup();
  for (let c = 1; c <= last; c++) {
    await page.locator("#b-next").click();
    for (let s = 0; s < perCycle; s++) {
      const t = (s * 1000) / FPS;
      const running = await page.evaluate((t) => {
        let any = false;
        for (const a of document.getAnimations()) {
          a.pause();
          const end = a.effect.getComputedTiming().endTime;
          a.currentTime = Math.min(t, end);
          if (t < end) any = true;
        }
        return any;
      }, t);
      if (running || s === 0) await shot(); else dup();
    }
    await page.evaluate(() => { for (const a of document.getAnimations()) a.finish(); });
  }
  // Hold the last cycle for two seconds.
  for (let i = 0; i < FPS * 2; i++) dup();
  meta.push({ title: tabs[k], dir, frames: n, cycles: last + 1 });
  console.log(`${tabs[k]}: ${last + 1} cycles, ${n} frames`);
}
fs.writeFileSync(path.join(outDir, "frames.json"), JSON.stringify({ fps: FPS, programs: meta }, null, 2));
await browser.close();
