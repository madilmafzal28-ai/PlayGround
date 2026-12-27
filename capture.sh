#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
: "${CAPTURE_URL:?Set CAPTURE_URL to the exact preview URL}"
: "${CAPTURE_DIR:?Set CAPTURE_DIR to the evidence directory}"

run() { /usr/bin/time -p "$@"; }
run mkdir -p "$CAPTURE_DIR"
run node --input-type=module <<'NODE'
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
const url = process.env.CAPTURE_URL;
const output = process.env.CAPTURE_DIR;
const runtime = join(process.env.HOME, '.local/share/omgithub-playwright');
let browser;
let exitCode = 1;
const temporary = error => Object.assign(error, { exitCode: 75 });
try {
  let chromium, config;
  try {
    const require = createRequire(join(runtime, 'package.json'));
    ({ chromium } = require('playwright'));
    config = JSON.parse(readFileSync(join(runtime, process.platform === 'darwin' ? 'metal.json' : 'linux.json'), 'utf8'));
  } catch (error) {
    throw temporary(new Error(`Browser setup unavailable: ${error.message}`));
  }
  if (process.platform === 'linux') process.env.DISPLAY ||= ':' + readFileSync(join(runtime, 'display'), 'utf8').trim();
  try { browser = await chromium.launch({ ...config.browser.launchOptions, timeout: 30000 }); }
  catch (error) { throw temporary(new Error(`Browser launch failed: ${error.message}`)); }
  for (const [name, width, height] of [['desktop', 1280, 800], ['mobile', 390, 844]]) {
    const page = await browser.newPage({ viewport: { width, height }, deviceScaleFactor: 1, isMobile: name === 'mobile', hasTouch: name === 'mobile' });
    page.setDefaultTimeout(30000);
    const pageErrors = [];
    page.on('pageerror', error => pageErrors.push(error.message));
    let response;
    try { response = await page.goto(url, { waitUntil: 'domcontentloaded', timeout: 45000 }); }
    catch (error) {
      await page.close().catch(() => {});
      throw temporary(new Error(`Navigation failed for ${name}: ${error.message}`));
    }
    if (!response?.ok()) {
      const status = response?.status();
      await page.close().catch(() => {});
      throw Object.assign(new Error(`Preview returned HTTP ${status ?? 'no response'} for ${name}`), { exitCode: !status || [408, 429, 500, 502, 503, 504].includes(status) ? 75 : 1 });
    }
    try {
      await page.locator('h1').waitFor({ state: 'visible', timeout: 15000 });
      await page.locator('#scene').waitFor({ state: 'visible', timeout: 15000 });
      await page.waitForFunction(() => {
        const c = document.querySelector('#scene');
        return c && c.width > 0 && c.height > 0 && document.querySelector('#play')?.textContent.trim() === 'PLAY';
      }, { timeout: 15000 });
      // Start a short run so the evidence shows active gameplay rather than a loading/empty scene.
      const play = page.locator('#play');
      if (await play.isVisible()) await play.click();
      await page.waitForTimeout(1200);
      if (pageErrors.length) throw new Error(`JavaScript rendering error: ${pageErrors.join('; ')}`);
      const title = await page.locator('h1').innerText();
      const canvasSize = await page.locator('#scene').evaluate(c => ({ width: c.width, height: c.height }));
      if (!title.includes('JHOTA') || !canvasSize.width || !canvasSize.height) throw new Error(`Game content is not rendered for ${name}.`);
      await page.screenshot({ path: join(output, `final-${name}.png`), timeout: 30000 });
      await page.screenshot({ path: join(output, `final-${name}.jpg`), type: 'jpeg', quality: 82, timeout: 30000 });
      console.log(`Captured ${name}: ${width}x${height}, ${url}`);
    } catch (error) {
      await page.close().catch(() => {});
      throw error;
    }
    await page.close();
  }
  exitCode = 0;
} catch (error) {
  console.error(error);
  exitCode = error.exitCode || 1;
} finally {
  if (browser) {
    try { await browser.close(); }
    catch (error) { console.error(`Could not close capture browser: ${error.message}`); if (!exitCode) exitCode = 75; }
  }
  process.exitCode = exitCode;
}
NODE
