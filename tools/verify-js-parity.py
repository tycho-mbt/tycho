#!/usr/bin/env python3
"""Verify native vs JS (browser WebGPU) runtime & exported PNG image parity.

For each cross-target example (`examples/<cat>/<name>` with `native/` and `js/`):
  1. Runs the native binary with `--screenshot <tmp>/native.png` (under Vulkan/Lavapipe
     or `--backend <name>`).
  2. Runs the compiled JS bundle inside real Chrome WebGPU via Playwright over a
     local HTTP server, preloading the exact same system TTF fonts into
     `globalThis.__tycho_io.files["/fonts/<canonical>"]` and setting
     `globalThis.__tycho_env = { TYCHO_SCREENSHOT: "/capture.png" }`.
  3. Extracts the MoonBit-encoded PNG from `globalThis.__tycho_io.files["/capture.png"]`
     and compares it against the native PNG (dimensions, MAE, pixel match %, and
     8x8 windowed luminance SSIM).

Usage:
    VK_DRIVER_FILES=/usr/share/vulkan/icd.d/lvp_icd.json xvfb-run -a \\
        python3 tools/verify-js-parity.py rhi/triangle rhi/3d-cube 2d/svg-icons
    VK_DRIVER_FILES=/usr/share/vulkan/icd.d/lvp_icd.json xvfb-run -a \\
        python3 tools/verify-js-parity.py --all-runnable
"""

from __future__ import annotations

import argparse
import base64
import http.server
import math
import os
import pathlib
import re
import struct
import subprocess
import sys
import tempfile
import threading
import zlib

ROOT = pathlib.Path(__file__).resolve().parent.parent
NATIVE_BUILD = ROOT / "_build/native/debug/build/laplaceliu/tycho_examples"
JS_BUILD = ROOT / "_build/js/debug/build/laplaceliu/tycho_examples"

FONT_CANDIDATES = {
    "DejaVuSans.ttf": [
        "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
        "/usr/share/fonts/TTF/DejaVuSans.ttf",
        "/usr/share/fonts/dejavu/DejaVuSans.ttf",
    ],
    "DroidSansFallbackFull.ttf": [
        "/usr/share/fonts/truetype/droid/DroidSansFallbackFull.ttf",
        "/usr/share/fonts/google-droid/DroidSansFallbackFull.ttf",
        "/usr/share/fonts/truetype/noto/DroidSansFallbackFull.ttf",
    ],
    "NotoColorEmoji.ttf": [
        "/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf",
        "/usr/share/fonts/noto/NotoColorEmoji.ttf",
    ],
    "NotoSansDevanagari-Regular.ttf": [
        "/usr/share/fonts/truetype/noto/NotoSansDevanagari-Regular.ttf",
        "/usr/share/fonts/noto/NotoSansDevanagari-Regular.ttf",
    ],
}

WORD_FAIL = re.compile(r"\bFAIL\b")
WORD_OK = re.compile(r"\bOK\b")


def decode_png_rgba(data: bytes) -> tuple[int, int, bytes]:
    """Pure-Python 8-bit RGB/RGBA non-interlaced PNG decoder."""
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("not a PNG")
    pos = 8
    w = h = depth = ctype = 0
    idat = bytearray()
    while pos < len(data):
        length = struct.unpack(">I", data[pos : pos + 4])[0]
        tag = data[pos + 4 : pos + 8]
        chunk = data[pos + 8 : pos + 8 + length]
        pos += 12 + length
        if tag == b"IHDR":
            w, h, depth, ctype = struct.unpack(">IIBB", chunk[:10])
        elif tag == b"IDAT":
            idat.extend(chunk)
        elif tag == b"IEND":
            break
    if depth != 8 or ctype not in (2, 6):
        raise ValueError(f"unsupported PNG depth={depth} color_type={ctype}")
    bpp = 4 if ctype == 6 else 3
    stride = w * bpp
    raw = zlib.decompress(bytes(idat))
    out = bytearray(w * h * 4)
    prev = bytearray(stride)
    for y in range(h):
        flt = raw[y * (stride + 1)]
        row = raw[y * (stride + 1) + 1 : (y + 1) * (stride + 1)]
        cur = bytearray(stride)
        for x in range(stride):
            a = cur[x - bpp] if x >= bpp else 0
            b = prev[x]
            c = prev[x - bpp] if x >= bpp else 0
            v = row[x]
            if flt == 1:
                v = (v + a) & 0xFF
            elif flt == 2:
                v = (v + b) & 0xFF
            elif flt == 3:
                v = (v + ((a + b) >> 1)) & 0xFF
            elif flt == 4:
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                v = (v + pr) & 0xFF
            cur[x] = v
        prev = cur
        base = y * w * 4
        if bpp == 4:
            out[base : base + w * 4] = cur
        else:
            for x in range(w):
                out[base + x * 4 : base + x * 4 + 3] = cur[x * 3 : x * 3 + 3]
                out[base + x * 4 + 3] = 255
    return w, h, bytes(out)


def compare_rgba(
    w: int, h: int, a: bytes, b: bytes, tol: int = 6
) -> tuple[float, float, float]:
    """Return (ssim, mae_rgb, pct_within_tol)."""
    n_pix = w * h
    total_abs = 0
    within = 0
    for i in range(0, n_pix * 4, 4):
        dr = abs(a[i] - b[i])
        dg = abs(a[i + 1] - b[i + 1])
        db = abs(a[i + 2] - b[i + 2])
        total_abs += dr + dg + db
        if dr <= tol and dg <= tol and db <= tol:
            within += 1
    mae = total_abs / (n_pix * 3.0)
    pct = 100.0 * within / n_pix

    # 8x8 windowed luminance SSIM
    c1 = 2.55 * 2.55
    c2 = 7.65 * 7.65
    ws = 8
    n = float(ws * ws)
    total_ssim = 0.0
    windows = 0
    for y0 in range(0, h - ws + 1, ws):
        for x0 in range(0, w - ws + 1, ws):
            sx = sy = sxx = syy = sxy = 0.0
            for dy in range(ws):
                row_off = (y0 + dy) * w + x0
                for dx in range(ws):
                    idx = (row_off + dx) * 4
                    lx = a[idx] * 0.299 + a[idx + 1] * 0.587 + a[idx + 2] * 0.114
                    ly = b[idx] * 0.299 + b[idx + 1] * 0.587 + b[idx + 2] * 0.114
                    sx += lx
                    sy += ly
                    sxx += lx * lx
                    syy += ly * ly
                    sxy += lx * ly
            mux = sx / n
            muy = sy / n
            vx = max(0.0, sxx / n - mux * mux)
            vy = max(0.0, syy / n - muy * muy)
            cov = sxy / n - mux * mux if False else sxy / n - mux * muy
            num = (2.0 * mux * muy + c1) * (2.0 * cov + c2)
            den = (mux * mux + muy * muy + c1) * (vx + vy + c2)
            total_ssim += num / den if den > 0.0 else 1.0
            windows += 1
    ssim = total_ssim / windows if windows else 1.0
    return ssim, mae, pct


def load_system_fonts() -> dict[str, bytes]:
    fonts: dict[str, bytes] = {}
    font_dir = os.environ.get("TYCHO_FONT_DIR", "")
    for name, paths in FONT_CANDIDATES.items():
        cands = ([os.path.join(font_dir, name)] if font_dir else []) + paths
        for p in cands:
            if os.path.isfile(p):
                fonts[name] = pathlib.Path(p).read_bytes()
                break
    return fonts


def find_chrome() -> str:
    if os.environ.get("CHROME_PATH"):
        return os.environ["CHROME_PATH"]
    for p in ("/usr/bin/google-chrome", "/usr/bin/chromium", "/usr/bin/chromium-browser"):
        if os.path.isfile(p):
            return p
    raise RuntimeError("No Chrome/Chromium binary found")


def discover_cross_examples(prefixes: tuple[str, ...]) -> list[str]:
    out = []
    for js_pkg in sorted((ROOT / "examples").glob("*/*/js/moon.pkg")):
        rel = js_pkg.parent.parent.relative_to(ROOT / "examples").as_posix()
        if any(rel.startswith(p) for p in prefixes):
            out.append(rel)
    return out


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("examples", nargs="*", help="Example paths like rhi/triangle 2d/svg-icons")
    ap.add_argument("--all-runnable", action="store_true", help="Run all rhi/*, 2d/*, ui/* JS examples")
    ap.add_argument("--backend", default="", help="Native backend override (e.g. vulkan, webgpu)")
    ap.add_argument("--min-ssim", type=float, default=0.98)
    # Generous ceiling: heavy 2D scenes (e.g. 2d/blend-modes' 29-mode grid)
    # compile many pipeline variants on first draw under a software WebGPU
    # renderer (SwiftShader), which can take ~2 minutes. Real GPUs finish in
    # milliseconds, so the large default only matters on software renderers.
    ap.add_argument("--timeout-ms", type=int, default=200000)
    ap.add_argument("--save-dir", default="", help="Optional directory to save native/js PNG pairs")
    args = ap.parse_args()

    targets = list(args.examples)
    if args.all_runnable:
        targets = discover_cross_examples(("rhi/", "2d/", "ui/"))
    if not targets:
        print("No targets specified. Pass example names or --all-runnable.", file=sys.stderr)
        return 2

    from playwright.sync_api import sync_playwright

    fonts = load_system_fonts()
    state = {"js_bytes": b""}

    class Handler(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            if self.path == "/app.js":
                self.send_response(200)
                self.send_header("Content-Type", "application/javascript")
                self.end_headers()
                self.wfile.write(state["js_bytes"])
            elif self.path.startswith("/fonts/"):
                fname = self.path[len("/fonts/"):]
                data = fonts.get(fname)
                if data is not None:
                    self.send_response(200)
                    self.send_header("Content-Type", "application/octet-stream")
                    self.end_headers()
                    self.wfile.write(data)
                else:
                    self.send_response(404)
                    self.end_headers()
            else:
                preload = [f'"/fonts/{k}"' for k in sorted(fonts.keys())]
                html = f"""<!doctype html><html><head><meta charset="utf-8"></head>
<body style="margin:0;background:#000">
<script>
(async () => {{
  globalThis.__tycho_env = {{ TYCHO_SCREENSHOT: "/capture.png" }};
  globalThis.__tycho_io = {{ files: Object.create(null) }};
  for (const url of [{", ".join(preload)}]) {{
    const resp = await fetch(url);
    if (resp.ok) {{
      globalThis.__tycho_io.files[url] = new Uint8Array(await resp.arrayBuffer());
    }}
  }}
  const s = document.createElement("script");
  s.src = "/app.js";
  document.body.appendChild(s);
}})();
</script>
</body></html>"""
                self.send_response(200)
                self.send_header("Content-Type", "text/html")
                self.end_headers()
                self.wfile.write(html.encode("utf-8"))

        def log_message(self, *_a):
            pass

    srv = http.server.HTTPServer(("127.0.0.1", 0), Handler)
    port = srv.server_address[1]
    threading.Thread(target=srv.serve_forever, daemon=True).start()

    save_root = pathlib.Path(args.save_dir) if args.save_dir else None
    if save_root:
        save_root.mkdir(parents=True, exist_ok=True)

    passed = 0
    failed = 0

    with tempfile.TemporaryDirectory() as td, sync_playwright() as p:
        td_path = pathlib.Path(td)
        browser = p.chromium.launch(
            executable_path=find_chrome(),
            headless=False,
            args=["--no-sandbox", "--enable-unsafe-webgpu", "--disable-gpu-sandbox"],
        )
        try:
            for rel in targets:
                nat_exe = NATIVE_BUILD / rel / "native" / "native.exe"
                js_bundle = JS_BUILD / rel / "js" / "js.js"
                if not nat_exe.is_file():
                    print(f"  FAIL     {rel:22s} missing native exe: {nat_exe}")
                    failed += 1
                    continue
                if not js_bundle.is_file():
                    print(f"  FAIL     {rel:22s} missing js bundle: {js_bundle}")
                    failed += 1
                    continue

                nat_png = td_path / (rel.replace("/", "_") + "_native.png")
                env = os.environ.copy()
                if args.backend:
                    env["TYCHO_BACKEND"] = args.backend
                proc = subprocess.run(
                    [str(nat_exe), "--screenshot", str(nat_png)],
                    cwd=str(ROOT),
                    env=env,
                    stdout=subprocess.PIPE,
                    stderr=subprocess.STDOUT,
                    text=True,
                    errors="replace",
                    timeout=90,
                )
                nat_out = proc.stdout or ""
                if proc.returncode != 0 or WORD_FAIL.search(nat_out):
                    print(f"  FAIL     {rel:22s} native failed (rc={proc.returncode}): {nat_out.strip().splitlines()[-1] if nat_out.strip() else ''}")
                    failed += 1
                    continue

                # Run JS in Chrome WebGPU
                state["js_bytes"] = js_bundle.read_bytes()
                page = browser.new_page(viewport={"width": 800, "height": 600})
                logs: list[str] = []
                done_ev = threading.Event()

                def on_console(msg):
                    txt = msg.text
                    logs.append(txt)
                    if f"[{rel}] OK" in txt or f"[{rel}] FAIL" in txt or f"[{rel}] SKIP" in txt:
                        done_ev.set()

                page.on("console", on_console)
                page.on("pageerror", lambda e: logs.append(f"PAGEERROR: {e}"))
                page.goto(f"http://127.0.0.1:{port}/")

                # Poll until console reports completion or timeout
                waited = 0
                step = 100
                while waited < args.timeout_ms and not done_ev.is_set():
                    page.wait_for_timeout(step)
                    waited += step
                # Brief grace settle
                page.wait_for_timeout(100)

                js_out = "\n".join(logs)
                js_b64 = page.evaluate("""() => {
                    const g = globalThis.__tycho_io;
                    if (!g || !g.files || !g.files['/capture.png']) return null;
                    const u8 = g.files['/capture.png'];
                    let s = '';
                    const chunk = 0x8000;
                    for (let i = 0; i < u8.length; i += chunk) {
                        s += String.fromCharCode.apply(null, u8.subarray(i, i + chunk));
                    }
                    return btoa(s);
                }""")
                page.close()

                if WORD_FAIL.search(js_out) or not done_ev.is_set():
                    tail = logs[-1] if logs else "(timeout/no output)"
                    print(f"  FAIL     {rel:22s} js failed: {tail}")
                    failed += 1
                    continue

                # Compute-only examples (like rhi/compute) have no screenshot on either side
                if not nat_png.is_file() and js_b64 is None:
                    print(f"  OK       {rel:22s} (non-visual compute/logic verified on native & js)")
                    passed += 1
                    continue

                if not nat_png.is_file() or js_b64 is None:
                    print(f"  FAIL     {rel:22s} screenshot mismatch (native={nat_png.is_file()}, js={js_b64 is not None})")
                    failed += 1
                    continue

                js_png_bytes = base64.b64decode(js_b64)
                nat_png_bytes = nat_png.read_bytes()
                if save_root:
                    slug = rel.replace("/", "_")
                    (save_root / f"{slug}_native.png").write_bytes(nat_png_bytes)
                    (save_root / f"{slug}_js.png").write_bytes(js_png_bytes)

                nw, nh, nrgba = decode_png_rgba(nat_png_bytes)
                jw, jh, jrgba = decode_png_rgba(js_png_bytes)
                if (nw, nh) != (jw, jh):
                    print(f"  FAIL     {rel:22s} size mismatch native={nw}x{nh} js={jw}x{jh}")
                    failed += 1
                    continue

                ssim, mae, pct = compare_rgba(nw, nh, nrgba, jrgba)
                if ssim >= args.min_ssim:
                    print(
                        f"  OK       {rel:22s} {nw}x{nh}  SSIM={ssim:.5f}  MAE={mae:.3f}  match(<=6)={pct:.2f}%"
                    )
                    passed += 1
                else:
                    print(
                        f"  FAIL     {rel:22s} {nw}x{nh}  SSIM={ssim:.5f} (< {args.min_ssim})  MAE={mae:.3f}  match(<=6)={pct:.2f}%"
                    )
                    failed += 1
        finally:
            browser.close()
    srv.shutdown()

    print(f"[parity] passed={passed} failed={failed}")
    return 0 if failed == 0 and passed > 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
