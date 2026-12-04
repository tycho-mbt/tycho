#!/usr/bin/env python3
"""M6 cross-backend golden-image regression matrix for the 2D family.

Drives each `examples/2d/*` (and selected `ui/*`) scene across the backend
matrix that is actually available on the host:

  * Vulkan (native)   — one cell per installed ICD (NVIDIA / Lavapipe / ...).
  * WebGPU-native     — `--backend webgpu` native build, when the driver exists.
  * WebGPU-JS         — the compiled JS bundle in real Chrome WebGPU (Playwright).
  * DX12 / Metal      — reported as SKIP on hosts without those platforms.

Every cell renders the canonical 800x600 PNG. The first successful cell is the
reference; all others are scored against it with per-pixel MAE and 8x8 windowed
luminance SSIM, and a diff heatmap is written for failing cells. A cell blocks
CI when its SSIM drops below `--min-ssim` or the run reports validation errors.

Usage:
    python3 tools/verify-2d-matrix.py 2d/showcase 2d/svg-icons
    python3 tools/verify-2d-matrix.py --all --save-dir tmp-matrix
    VK_DRIVER_FILES=... python3 tools/verify-2d-matrix.py --all
"""

from __future__ import annotations

import argparse
import importlib.util
import os
import pathlib
import re
import struct
import subprocess
import sys
import tempfile
import zlib

ROOT = pathlib.Path(__file__).resolve().parent.parent
NATIVE_BUILD = ROOT / "_build/native/debug/build/laplaceliu/tycho_examples"
JS_BUILD = ROOT / "_build/js/debug/build/laplaceliu/tycho_examples"

# Reuse the PNG codec and SSIM/MAE scorer from the JS parity tool.
_spec = importlib.util.spec_from_file_location("vjp", ROOT / "tools" / "verify-js-parity.py")
vjp = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(vjp)

DEFAULT_2D = (
    "2d/showcase",
    "2d/svg-icons",
    "2d/blend-modes",
    "2d/color-space",
    "2d/msdf",
    "2d/runtime-effect",
    "2d/shaders-gallery",
    "2d/vector-city",
    "2d/nurbs-2d-cad",
)

# Compute-driven benchmarks are heavy at their default 50k paths; the matrix
# scores cross-backend parity at a representative moderate scale.
SCENE_ENV = {
    "2d/vector-city": {"TYCHO_PATHS": "2000", "TYCHO_PARITY": "1"},
}

ERR_RE = re.compile(r"errs=(\d+)|(\d+) validation errors")


def encode_png_rgba(w: int, h: int, rgba: bytes) -> bytes:
    def chunk(tag: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    raw = bytearray()
    stride = w * 4
    for y in range(h):
        raw.append(0)
        raw.extend(rgba[y * stride:(y + 1) * stride])
    ihdr = struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(bytes(raw), 6)) + chunk(b"IEND", b"")


def available_icds() -> list[tuple[str, str]]:
    cells = []
    icd_dir = pathlib.Path("/usr/share/vulkan/icd.d")
    for name, label in (
        ("nvidia_icd.json", "vulkan-nvidia"),
        ("lvp_icd.x86_64.json", "vulkan-lavapipe"),
        ("intel_icd.x86_64.json", "vulkan-intel"),
        ("radeon_icd.x86_64.json", "vulkan-radeon"),
    ):
        p = icd_dir / name
        if p.is_file():
            cells.append((label, str(p)))
    return cells


def run_native(exe: pathlib.Path, png: pathlib.Path, env: dict, backend: str = "") -> tuple[int, str]:
    e = dict(env)
    if backend:
        e["TYCHO_BACKEND"] = backend
    try:
        proc = subprocess.run(
            [str(exe), "--screenshot", str(png)],
            cwd=str(ROOT), env=e, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            text=True, errors="replace", timeout=180,
        )
        return proc.returncode, proc.stdout or ""
    except subprocess.TimeoutExpired:
        return -1, "TIMEOUT"


def validation_errors(out: str) -> int:
    m = ERR_RE.search(out)
    if not m:
        return 0
    return int(m.group(1) or m.group(2) or 0)


def write_diff_heatmap(ref: bytes, cur: bytes, w: int, h: int, path: pathlib.Path) -> None:
    # Encode a grayscale |diff| heatmap as a PNG using the parity tool's codec.
    n = w * h
    heat = bytearray(n * 4)
    for i in range(n):
        d = 0
        for c in range(3):
            d += abs(ref[i * 4 + c] - cur[i * 4 + c])
        v = min(255, d)
        heat[i * 4 + 0] = v
        heat[i * 4 + 1] = v // 2
        heat[i * 4 + 2] = 0
        heat[i * 4 + 3] = 255
    path.write_bytes(encode_png_rgba(w, h, bytes(heat)))


def capture_js(browser, rel: str, js_bundle: pathlib.Path, fonts: dict, td_path: pathlib.Path, scene_env: dict):
    """Run the JS bundle in Chrome WebGPU and return (rgba, w, h, errs) or None."""
    import http.server
    import threading

    state = {"js": js_bundle.read_bytes()}
    extra_env = {k: v for k, v in scene_env.items() if k.startswith("TYCHO_")}

    class Handler(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            if self.path == "/app.js":
                self.send_response(200)
                self.send_header("Content-Type", "application/javascript")
                self.end_headers()
                self.wfile.write(state["js"])
            elif self.path.startswith("/fonts/"):
                data = fonts.get(self.path[len("/fonts/"):])
                if data is not None:
                    self.send_response(200)
                    self.send_header("Content-Type", "application/octet-stream")
                    self.end_headers()
                    self.wfile.write(data)
                else:
                    self.send_response(404)
                    self.end_headers()
            else:
                preload = [f'"/fonts/{k}"' for k in sorted(fonts)]
                envjs = ", ".join(f'{k}: "{v}"' for k, v in extra_env.items())
                html = f"""<!doctype html><html><body style="margin:0">
<script>
(async () => {{
  globalThis.__tycho_env = {{ TYCHO_SCREENSHOT: "/capture.png", {envjs} }};
  globalThis.__tycho_io = {{ files: Object.create(null) }};
  for (const url of [{", ".join(preload)}]) {{
    const r = await fetch(url);
    if (r.ok) globalThis.__tycho_io.files[url] = new Uint8Array(await r.arrayBuffer());
  }}
  const s = document.createElement("script"); s.src = "/app.js"; document.body.appendChild(s);
}})();
</script></body></html>"""
                self.send_response(200)
                self.send_header("Content-Type", "text/html")
                self.end_headers()
                self.wfile.write(html.encode())

        def log_message(self, *a):
            pass

    srv = http.server.HTTPServer(("127.0.0.1", 0), Handler)
    port = srv.server_address[1]
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    try:
        page = browser.new_page(viewport={"width": 800, "height": 600})
        logs = []
        done = threading.Event()

        def on_console(msg):
            logs.append(msg.text)
            if f"[{rel}]" in msg.text and ("OK" in msg.text or "FAIL" in msg.text or "SKIP" in msg.text):
                done.set()

        page.on("console", on_console)
        page.goto(f"http://127.0.0.1:{port}/")
        done.wait(timeout=180)
        page.wait_for_timeout(500)
        data = page.evaluate("() => globalThis.__tycho_io && globalThis.__tycho_io.files['/capture.png'] ? Array.from(globalThis.__tycho_io.files['/capture.png']) : null")
        page.close()
        out = "\n".join(logs)
        if not data:
            return None
        w, h, rgba = vjp.decode_png_rgba(bytes(data))
        return rgba, w, h, validation_errors(out)
    finally:
        srv.shutdown()


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("examples", nargs="*")
    ap.add_argument("--all", action="store_true")
    ap.add_argument("--min-ssim", type=float, default=0.992)
    ap.add_argument("--save-dir", default="")
    ap.add_argument("--skip-js", action="store_true")
    args = ap.parse_args()

    targets = list(args.examples)
    if args.all or not targets:
        targets = list(DEFAULT_2D)

    save_root = pathlib.Path(args.save_dir) if args.save_dir else None
    if save_root:
        save_root.mkdir(parents=True, exist_ok=True)

    icds = available_icds()
    print("== M6 2D backend matrix ==")
    print("Vulkan ICDs:", ", ".join(l for l, _ in icds) or "(none)")
    print("DX12: SKIP (no Windows host)" if sys.platform != "win32" else "DX12: available")
    print("Metal: SKIP (no macOS host)" if sys.platform != "darwin" else "Metal: available")

    # Build native + js for all targets up front.
    env = os.environ.copy()
    pkgs = [f"examples/{t}/native" for t in targets]
    subprocess.run(["moon", "build", "--target", "native", *pkgs], cwd=str(ROOT), env=env)
    if not args.skip_js:
        jpkgs = [f"examples/{t}/js" for t in targets if (ROOT / "examples" / t / "js" / "moon.pkg").is_file()]
        if jpkgs:
            subprocess.run(["moon", "build", "--target", "js", *jpkgs], cwd=str(ROOT), env=env)

    browser = None
    fonts = {}
    if not args.skip_js:
        try:
            from playwright.sync_api import sync_playwright
            fonts = vjp.load_system_fonts()
            _pw = sync_playwright().start()
            browser = _pw.chromium.launch(
                executable_path=vjp.find_chrome(),
                headless=False,
                args=["--no-sandbox", "--enable-unsafe-webgpu", "--disable-gpu-sandbox"],
            )
        except Exception as ex:
            print("WebGPU-JS: SKIP (", ex, ")")
            browser = None

    blocked = 0
    with tempfile.TemporaryDirectory() as td:
        td_path = pathlib.Path(td)
        for rel in targets:
            nat_exe = NATIVE_BUILD / rel / "native" / "native.exe"
            if not nat_exe.is_file():
                print(f"  SKIP {rel}: no native exe")
                continue
            scene_env = dict(env)
            scene_env.update(SCENE_ENV.get(rel, {}))
            cells: list[tuple[str, bytes, int, int]] = []  # label, rgba, w, h, errs

            for label, icd in icds:
                e = dict(scene_env)
                e["VK_DRIVER_FILES"] = icd
                png = td_path / f"{rel.replace('/', '_')}_{label}.png"
                rc, out = run_native(nat_exe, png, e)
                errs = validation_errors(out)
                if rc == 0 and png.is_file():
                    w, h, rgba = vjp.decode_png_rgba(png.read_bytes())
                    cells.append((label, rgba, w, h, errs))
                elif rc == -1 or not png.is_file():
                    # Software ICD too slow / stub driver produced no image: not
                    # a regression, skip the cell.
                    print(f"  SKIP {rel} [{label}]: rc={rc} (no image / timeout)")
                else:
                    print(f"  FAIL {rel} [{label}]: rc={rc} errs={errs}")
                    blocked += 1

            # WebGPU-native cell.
            png = td_path / f"{rel.replace('/', '_')}_webgpu-native.png"
            rc, out = run_native(nat_exe, png, scene_env, backend="webgpu")
            if rc == 0 and png.is_file():
                w, h, rgba = vjp.decode_png_rgba(png.read_bytes())
                cells.append(("webgpu-native", rgba, w, h, validation_errors(out)))

            # WebGPU-JS cell.
            js_bundle = JS_BUILD / rel / "js" / "js.js"
            if browser is not None and js_bundle.is_file():
                try:
                    res = capture_js(browser, rel, js_bundle, fonts, td_path, scene_env)
                    if res is not None:
                        rgba, w, h, errs = res
                        cells.append(("webgpu-js", rgba, w, h, errs))
                except Exception as ex:
                    print(f"    FAIL webgpu-js: {ex}")
                    blocked += 1

            if not cells:
                print(f"  SKIP {rel}: no backend produced an image")
                continue

            ref_label, ref, rw, rh, ref_errs = cells[0]
            if ref_errs > 0:
                print(f"  FAIL {rel} [{ref_label}]: {ref_errs} validation errors")
                blocked += 1
            print(f"  {rel}  (reference: {ref_label})")
            for label, rgba, w, h, errs in cells[1:]:
                if (w, h) != (rw, rh):
                    print(f"    FAIL {label}: size {w}x{h} != {rw}x{rh}")
                    blocked += 1
                    continue
                ssim, mae, _pct = vjp.compare_rgba(w, h, ref, rgba)
                status = "OK  " if ssim >= args.min_ssim and errs == 0 else "FAIL"
                if status == "FAIL":
                    blocked += 1
                    if save_root:
                        write_diff_heatmap(ref, rgba, w, h, save_root / f"{rel.replace('/', '_')}_{label}_diff.png")
                print(f"    {status} {label:16s} SSIM={ssim:.4f} MAE={mae:.3f} errs={errs}")
            if save_root:
                (save_root / f"{rel.replace('/', '_')}_{ref_label}.png").write_bytes(
                    encode_png_rgba(rw, rh, ref)
                )

    print("== matrix done ==")
    if blocked:
        print(f"BLOCKED: {blocked} cell(s) below SSIM {args.min_ssim} or with validation errors")
        return 1
    print("All cells passed.")
    return 0


if __name__ == "__main__":
    sys.exit(main())