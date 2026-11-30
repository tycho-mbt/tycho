#!/usr/bin/env node
// Runs the browser smoke and checks the pixels it rendered.
//
// Why this exists: the smoke can only assert that a frame was *accepted* (WebGPU
// validates on submit), not that the triangle came out the right colour. Reading
// the canvas is the only way to see the result, and it has to happen from outside
// the page -- an in-page read of a WebGPU canvas returns transparent black because
// the swapchain image is not retained after present.
//
// Headless is not enough. In headless Chrome the WebGPU canvas is not composited
// into screenshots at all (verified: a red div in the same page captures fine, the
// canvas captures as solid black). With a display attached -- this machine has
// DISPLAY=:0 -- the same check passes. So: headed by default, and `--headless`
// exists only to show the difference.
//
//   node tools/smoke-js.js [--headless] [--keep]
//
// Requires playwright-core and a Chrome for Testing build; both are resolved from
// the environment (see `resolvePlaywright` / `resolveChrome`).

const http = require('http');
const fs = require('fs');
const path = require('path');
const zlib = require('zlib');

const BUILD_DIR = path.resolve(
  __dirname,
  '../_build/js/debug/build/laplaceliu/tycho/rhi/smoke_js',
);
const PAGE = `<!doctype html><html><head><meta charset="utf-8"><title>rhi js smoke</title></head>
<body style="margin:0;font-family:monospace;background:#fff;color:#111">
<h3>tycho rhi — js backend smoke</h3>
<pre id="out"></pre>
<script src="smoke_js.js"></script>
</body></html>`;

function resolvePlaywright() {
  const candidates = [
    'playwright-core',
    'playwright',
    process.env.PLAYWRIGHT_CORE,
  ].filter(Boolean);
  for (const name of candidates) {
    try {
      return require(name);
    } catch {}
  }
  throw new Error(
    'playwright-core not found; install it or set PLAYWRIGHT_CORE to its path',
  );
}

function resolveChrome() {
  if (process.env.CHROME_PATH) return process.env.CHROME_PATH;
  const root = path.join(process.env.HOME, '.cache/ms-playwright');
  if (!fs.existsSync(root)) {
    throw new Error('no browser under ~/.cache/ms-playwright; run playwright install chromium');
  }
  const dirs = fs
    .readdirSync(root)
    .filter((d) => d.startsWith('chromium-'))
    .sort();
  for (const dir of dirs.reverse()) {
    for (const sub of ['chrome-linux64/chrome', 'chrome-linux/chrome']) {
      const p = path.join(root, dir, sub);
      if (fs.existsSync(p)) return p;
    }
  }
  throw new Error('no chrome binary under ~/.cache/ms-playwright');
}

// Minimal PNG reader: 8-bit RGB/RGBA, non-interlaced, which is what Chrome emits.
function decodePng(buf) {
  let pos = 8;
  let width = 0;
  let height = 0;
  let colorType = 0;
  let bitDepth = 0;
  const idat = [];
  while (pos < buf.length) {
    const len = buf.readUInt32BE(pos);
    const type = buf.toString('ascii', pos + 4, pos + 8);
    const data = buf.subarray(pos + 8, pos + 8 + len);
    if (type === 'IHDR') {
      width = data.readUInt32BE(0);
      height = data.readUInt32BE(4);
      bitDepth = data[8];
      colorType = data[9];
    } else if (type === 'IDAT') {
      idat.push(data);
    } else if (type === 'IEND') {
      break;
    }
    pos += 12 + len;
  }
  if (bitDepth !== 8 || (colorType !== 6 && colorType !== 2)) {
    throw new Error(`unsupported png: depth=${bitDepth} colour=${colorType}`);
  }
  const bpp = colorType === 6 ? 4 : 3;
  const stride = width * bpp;
  const raw = zlib.inflateSync(Buffer.concat(idat));
  const out = Buffer.alloc(width * height * bpp);
  let prev = Buffer.alloc(stride);
  for (let y = 0; y < height; y++) {
    const filter = raw[y * (stride + 1)];
    const line = raw.subarray(y * (stride + 1) + 1, (y + 1) * (stride + 1));
    const cur = Buffer.alloc(stride);
    for (let x = 0; x < stride; x++) {
      const a = x >= bpp ? cur[x - bpp] : 0;
      const b = prev[x];
      const c = x >= bpp ? prev[x - bpp] : 0;
      let v = line[x];
      if (filter === 1) v += a;
      else if (filter === 2) v += b;
      else if (filter === 3) v += (a + b) >> 1;
      else if (filter === 4) {
        const p = a + b - c;
        const pa = Math.abs(p - a);
        const pb = Math.abs(p - b);
        const pc = Math.abs(p - c);
        v += pa <= pb && pa <= pc ? a : pb <= pc ? b : c;
      }
      cur[x] = v & 0xff;
    }
    cur.copy(out, y * stride);
    prev = cur;
  }
  return { width, height, bpp, data: out };
}

function serve() {
  const server = http.createServer((req, res) => {
    const url = req.url.split('?')[0];
    if (url === '/' || url === '/index.html') {
      res.writeHead(200, { 'content-type': 'text/html' });
      res.end(PAGE);
      return;
    }
    const file = path.join(BUILD_DIR, path.basename(url));
    if (!fs.existsSync(file)) {
      res.writeHead(404);
      res.end('not found');
      return;
    }
    res.writeHead(200, { 'content-type': 'text/javascript' });
    res.end(fs.readFileSync(file));
  });
  return new Promise((resolve) => server.listen(0, () => resolve(server)));
}

(async () => {
  const headless = process.argv.includes('--headless');
  const keep = process.argv.includes('--keep');
  if (!fs.existsSync(path.join(BUILD_DIR, 'smoke_js.js'))) {
    throw new Error(`build the smoke first: moon build --target js tycho/rhi/smoke_js`);
  }
  const { chromium } = resolvePlaywright();
  const server = await serve();
  const url = `http://localhost:${server.address().port}/index.html`;
  const browser = await chromium.launch({
    executablePath: resolveChrome(),
    headless,
    args: [
      '--no-sandbox',
      '--enable-unsafe-webgpu',
      '--enable-unsafe-swiftshader',
      '--use-angle=swiftshader',
      '--use-gl=angle',
      '--enable-features=Vulkan',
      '--disable-gpu-sandbox',
    ],
  });
  let failed = false;
  try {
    const page = await browser.newPage({ viewport: { width: 800, height: 600 } });
    page.on('console', (m) => console.log('  ' + m.text()));
    page.on('pageerror', (e) => console.log('  [pageerror] ' + e.message));
    await page.goto(url, { waitUntil: 'load' });
    // The smoke holds the drawn frame on screen until it is captured; tearing the
    // swapchain down earlier removes the canvas from the DOM.
    await page.waitForFunction(() => /holding for capture/.test(document.title), null, {
      timeout: 120000,
    });
    const box = await page.locator('canvas').first().boundingBox();
    if (!box) throw new Error('the swapchain canvas is not on screen');
    const img = decodePng(await page.screenshot({ clip: box }));
    const at = (x, y) => {
      const i = (y * img.width + x) * img.bpp;
      return [img.data[i], img.data[i + 1], img.data[i + 2]];
    };
    const centre = at(img.width >> 1, img.height >> 1);
    const corner = at(4, 4);
    // The fragment colour comes from a uniform, so green proves both the raster and
    // that bind_uniform matched the binding the shader declared.
    const green = centre[0] === 0 && centre[1] === 255 && centre[2] === 0;
    const clear = corner[0] === 0 && corner[1] === 0 && corner[2] === 64;
    console.log(`canvas ${img.width}x${img.height}`);
    console.log(`centre ${centre.join(',')} green=${green}`);
    console.log(`corner ${corner.join(',')} clear=${clear}`);
    if (headless) {
      console.log('note: headless does not composite the WebGPU canvas, so these values are unreliable');
    }
    if (!green || !clear) failed = true;
    if (keep) await page.waitForTimeout(60000);
  } finally {
    await browser.close();
    server.close();
  }
  console.log(failed ? 'smoke: FAIL' : 'smoke: OK');
  process.exit(failed ? 1 : 0);
})().catch((e) => {
  console.error('smoke: ' + e.message.split('\n')[0]);
  process.exit(1);
});
