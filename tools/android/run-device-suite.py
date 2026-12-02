#!/usr/bin/env python3
"""On-device verification suite for the Android backend (design L2 + L3).

    python3 tools/android/run-device-suite.py [--skip-build]

L2  headless: push the cross-built `android/headless-smoke` executable and run
    it via adb shell; assert the `OK` contract line (offscreen clear+triangle
    pixel assertion, 0 validation errors).
L3  on-screen: package `android/window-smoke` as a NativeActivity APK, install,
    launch; assert the readback pixel check, touch interaction (screencap diff),
    and the HOME/background -> resume lifecycle (surface recreated, process
    alive, rendering resumed).

Reports SKIP when no device is attached (CI semantics match run-ci-suite.py).
"""

from __future__ import annotations

import argparse
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from moonenv import ROOT, build_env, moon_exe  # noqa: E402

PKG = "io.tycho.smoke"
ACT = f"{PKG}/android.app.NativeActivity"
HEADLESS = "examples/android/headless-smoke"
WINDOW = "examples/android/window-smoke"


def sh(cmd: list[str], **kw) -> subprocess.CompletedProcess:
    kw.setdefault("stdin", subprocess.DEVNULL)
    return subprocess.run(cmd, capture_output=True, text=True, **kw)


def adb(*args: str) -> str:
    return sh(["adb", *args]).stdout


def device_present() -> bool:
    out = adb("devices")
    lines = [l for l in out.splitlines()[1:] if l.strip() and "device" in l]
    return bool(lines)


def android_build(pkg: str, so: bool = False) -> Path:
    env = build_env()
    env["PATH"] = str(ROOT / ".toolchain-android") + ":" + env["PATH"]
    # Normalize the link mode: a leaked TYCHO_ANDROID_SO=1 in the parent shell
    # would otherwise build an executable request as a shared object (entry 0).
    env["TYCHO_ANDROID_SO"] = "1" if so else "0"
    name = pkg.rsplit("/", 1)[-1]
    out = ROOT / f"_build/native/debug/build/laplaceliu/tycho_examples/android/{name}/{name}.exe"
    # moon's cache cannot see TYCHO_ANDROID_SO change; drop the artifact so it
    # relinks in the requested mode instead of reusing a stale .so/exe.
    if out.exists():
        out.unlink()
    r = subprocess.run([moon_exe(), "build", "--target", "native", "-g", pkg],
                       cwd=str(ROOT), env=env)
    if r.returncode != 0:
        raise RuntimeError(f"android build failed: {pkg}")
    return out


def l2_headless(skip_build: bool) -> bool:
    print("== L2 headless (adb executable) ==")
    exe = android_build(HEADLESS) if not skip_build else \
        ROOT / "_build/native/debug/build/laplaceliu/tycho_examples/android/headless-smoke/headless-smoke.exe"
    adb("push", str(exe), "/data/local/tmp/tycho-smoke")
    adb("shell", "chmod", "755", "/data/local/tmp/tycho-smoke")
    out = sh(["adb", "exec-out",
              "TYCHO_SCREENSHOT=/data/local/tmp/tycho-smoke.png "
              "/data/local/tmp/tycho-smoke"]).stdout
    print(out.strip())
    shots = ROOT / "_build/screenshots"
    shots.mkdir(parents=True, exist_ok=True)
    sh(["adb", "pull", "/data/local/tmp/tycho-smoke.png",
        str(shots / "android-headless-smoke.png")])
    ok = "[android/headless-smoke] OK" in out
    print("L2:", "PASS" if ok else "FAIL")
    return ok


def screencap_centre(x: int | None = None, y: int | None = None) -> tuple[int, int, int]:
    import struct
    import zlib
    adb("shell", "screencap", "-p", "/data/local/tmp/tycho-cap.png")
    sh(["adb", "pull", "/data/local/tmp/tycho-cap.png", "/tmp/tycho-cap.png"])
    d = Path("/tmp/tycho-cap.png").read_bytes()
    pos, idat, w, h, ct = 8, b"", 0, 0, 6
    while pos < len(d):
        ln = struct.unpack(">I", d[pos:pos + 4])[0]
        typ = d[pos + 4:pos + 8]
        if typ == b"IHDR":
            w, h, _, ct = struct.unpack(">IIBB", d[pos + 8:pos + 18])[:4]
        if typ == b"IDAT":
            idat += d[pos + 8:pos + 8 + ln]
        pos += 12 + ln
    raw = zlib.decompress(idat)
    ch = 4 if ct == 6 else 3
    stride = w * ch + 1
    out = bytearray()
    prev = bytearray(w * ch)
    for yy in range(h):
        f = raw[yy * stride]
        line = bytearray(raw[yy * stride + 1:(yy + 1) * stride])
        for i in range(len(line)):
            a = line[i - ch] if i >= ch else 0
            b = prev[i]
            c = prev[i - ch] if i >= ch else 0
            if f == 1:
                line[i] = (line[i] + a) & 255
            elif f == 2:
                line[i] = (line[i] + b) & 255
            elif f == 3:
                line[i] = (line[i] + (a + b) // 2) & 255
            elif f == 4:
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                line[i] = (line[i] + pr) & 255
        out += line
        prev = line
    # Default to the real centre of whatever orientation this capture is
    # (portrait vs landscape), not a fixed portrait coordinate.
    if x is None:
        x = w // 2
    if y is None:
        y = h // 2
    o = (y * w + x) * ch
    return (out[o], out[o + 1], out[o + 2])


def screen_size() -> tuple[int, int]:
    """Current display size from a screencap IHDR (honours rotation)."""
    import struct
    adb("shell", "screencap", "-p", "/data/local/tmp/tycho-size.png")
    sh(["adb", "pull", "/data/local/tmp/tycho-size.png", "/tmp/tycho-size.png"])
    d = Path("/tmp/tycho-size.png").read_bytes()
    w, h = struct.unpack(">II", d[16:24])
    return w, h


def near(px: tuple, want: tuple, tol: int = 4) -> bool:
    return all(abs(a - b) <= tol for a, b in zip(px, want))


def l3_onscreen(skip_build: bool) -> bool:
    print("== L3 on-screen (NativeActivity APK) ==")
    so = android_build(WINDOW, so=True) if not skip_build else \
        ROOT / "_build/native/debug/build/laplaceliu/tycho_examples/android/window-smoke/window-smoke.exe"
    r = subprocess.run([sys.executable, str(ROOT / "tools/android/package-apk.py"), str(so)],
                       cwd=str(ROOT))
    if r.returncode != 0:
        print("L3: FAIL (apk packaging)")
        return False
    adb("install", "-r", str(ROOT / "_build/tycho-smoke.apk"))
    adb("logcat", "-c")
    adb("shell", "am", "start", "-n", ACT)
    time.sleep(6)
    stdout = adb("shell", "run-as", PKG, "cat", "files/stdout.log")
    print(stdout.strip())
    # Pull the on-screen screenshot the bridge asked the scene to write.
    shots = ROOT / "_build/screenshots"
    shots.mkdir(parents=True, exist_ok=True)
    png = subprocess.run(["adb", "exec-out", "run-as", PKG, "cat",
                          "files/screenshot.png"],
                         capture_output=True, stdin=subprocess.DEVNULL)
    if png.stdout.startswith(b"\x89PNG"):
        (shots / "android-window-smoke.png").write_bytes(png.stdout)
        print("screenshot:", shots / "android-window-smoke.png")
    pixel_ok = "pixel_check=true" in stdout
    # Touch: colour must change. Swipe across the mid-line of the current
    # orientation (portrait or landscape) so the drag stays on screen.
    sw, sh_ = screen_size()
    before = screencap_centre()
    adb("shell", "input", "swipe", str(sw // 5), str(sh_ // 2),
        str(sw * 4 // 5), str(sh_ // 2), "300")
    time.sleep(2)
    after = screencap_centre()
    touch_ok = before != after
    print(f"touch: before={before} after={after} changed={touch_ok}")
    # Lifecycle: HOME -> resume; process must survive and render the triangle.
    adb("shell", "input", "keyevent", "KEYCODE_HOME")
    time.sleep(3)
    adb("shell", "am", "start", "-n", ACT)
    time.sleep(5)
    pid = adb("shell", "pidof", PKG).strip()
    resumed = screencap_centre()
    # After resume the colour is whatever the last touch set; just assert the
    # process lived and the screen is not the clear colour / black.
    alive = bool(pid)
    rendering = alive and resumed != (0, 0, 0) and not near(resumed, (13, 13, 26), 6)
    log = adb("logcat", "-d", "-s", "tycho:*")
    recreated = log.count("surface created") >= 2 and "surface destroyed" in log
    print(f"lifecycle: alive={alive} surface_recreated={recreated} pixel={resumed}")
    adb("shell", "am", "force-stop", PKG)
    ok = pixel_ok and touch_ok and alive and recreated and rendering
    print("L3:", "PASS" if ok else "FAIL")
    return ok


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--skip-build", action="store_true")
    args = ap.parse_args(argv)
    if not device_present():
        print("SKIP: no adb device attached")
        return 0
    setup = subprocess.run(["bash", str(ROOT / "tools/android/setup-toolchain.sh")],
                           cwd=str(ROOT), capture_output=True)
    if setup.returncode != 0:
        print(setup.stdout + setup.stderr)
        return 1
    results = [l2_headless(args.skip_build), l3_onscreen(args.skip_build)]
    print("== summary:", "ALL PASS" if all(results) else "FAILURES", "==")
    return 0 if all(results) else 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))