#!/usr/bin/env python3
"""Build and run one cross-target scene example on an Android device.

    python3 tools/android/run-example.py 3d/showcase            # headless over adb
    python3 tools/android/run-example.py 3d/showcase --apk      # on-screen APK
    python3 tools/android/run-example.py rhi/triangle --skip-build

Headless mode cross-builds the example's `android/` executable, pushes it and
asserts the `OK` contract line. APK mode builds a shared library, packages a
per-example NativeActivity APK (io.tycho.<slug>), launches it and reads the
scene's stdout log. Reports SKIP when no device is attached.
"""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from moonenv import ROOT, build_env, moon_exe  # noqa: E402


def sh(cmd: list[str]) -> subprocess.CompletedProcess:
    return subprocess.run([str(c) for c in cmd], capture_output=True, text=True,
                          stdin=subprocess.DEVNULL)


def adb(*args: str) -> str:
    return sh(["adb", *args]).stdout


def device_present() -> bool:
    out = adb("devices")
    return any(l.strip() and "device" in l for l in out.splitlines()[1:])


def entry_pkg(cat_name: str) -> tuple[str, str]:
    """Resolve the built package and executable name for an example.

    Cross-target scenes have a thin `android/` entry package (whose last segment
    is therefore "android"); top-level `examples/android/<name>` examples (and
    the RHI probes) are a single package built under their own name.
    """
    std = ROOT / "examples" / cat_name / "android"
    if (std / "moon.pkg").is_file():
        return f"examples/{cat_name}/android", "android"
    top = ROOT / "examples" / cat_name
    if (top / "moon.pkg").is_file():
        return f"examples/{cat_name}", Path(cat_name).name
    raise SystemExit(f"error: no moon.pkg for example '{cat_name}'")


def artifact(cat_name: str) -> Path:
    pkg, exe = entry_pkg(cat_name)
    sub = pkg[len("examples/"):]
    return (ROOT / f"_build/native/debug/build/laplaceliu/tycho_examples/{sub}/{exe}.exe")


# Per-example APK screen orientation (default: leave it to the system). Wide,
# pond-style scenes read best locked to landscape.
APK_ORIENTATION = {
    "android/frog-ferry": "sensorLandscape",
}


FONT_SOURCES = {
    "DejaVuSans.ttf": ["/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
                       "/usr/share/fonts/TTF/DejaVuSans.ttf"],
    "NotoColorEmoji.ttf": ["/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf"],
    "DroidSansFallbackFull.ttf": ["/usr/share/fonts/truetype/droid/DroidSansFallbackFull.ttf",
                                  "/usr/share/fonts/google-droid/DroidSansFallbackFull.ttf"],
}


def ensure_device_assets() -> None:
    """Push scene assets + fonts so asset/font-dependent examples can run.

    tycho_io resolves `examples/assets/...` by walking up from the executable
    directory, so placing the tree under /data/local/tmp (where the pushed
    binaries live) makes the relative paths resolve. Fonts are exposed through
    TYCHO_FONT_DIR with the canonical Linux names.
    """
    have = adb("shell", "[ -d /data/local/tmp/examples/assets ] && echo yes").strip()
    if have != "yes":
        adb("push", str(ROOT / "examples/assets"), "/data/local/tmp/examples/assets")
    adb("shell", "mkdir -p /data/local/tmp/fonts")
    for name, candidates in FONT_SOURCES.items():
        present = adb("shell", f"[ -f /data/local/tmp/fonts/{name} ] && echo yes").strip()
        if present == "yes":
            continue
        for src in candidates:
            if Path(src).is_file():
                adb("push", src, f"/data/local/tmp/fonts/{name}")
                break


def pull_screenshot(remote: str, local: Path, package: str | None = None) -> None:
    """Fetch a screenshot PNG. With `package`, read it from the app's internal
    storage via run-as (binary-safe exec-out); otherwise adb pull from tmp."""
    local.parent.mkdir(parents=True, exist_ok=True)
    if package is None:
        r = sh(["adb", "pull", remote, str(local)])
        if r.returncode != 0:
            return
    else:
        r = subprocess.run(
            ["adb", "exec-out", "run-as", package, "cat", remote],
            capture_output=True, stdin=subprocess.DEVNULL)
        if r.returncode != 0 or not r.stdout.startswith(b"\x89PNG"):
            return
        local.write_bytes(r.stdout)
    if local.is_file():
        print(f"screenshot: {local}")


def build(cat_name: str, so: bool) -> Path:
    env = build_env()
    env["PATH"] = str(ROOT / ".toolchain-android") + ":" + env["PATH"]
    # Normalize explicitly: a leaked TYCHO_ANDROID_SO=1 in the parent shell would
    # otherwise link a headless executable as a shared object (entry point 0).
    env["TYCHO_ANDROID_SO"] = "1" if so else "0"
    pkg, _exe = entry_pkg(cat_name)
    # moon names the artifact after the package's last segment.
    out = artifact(cat_name)
    # The link mode (executable vs shared object) is env-driven, so moon's cache
    # cannot see it change; drop the artifact to force a relink in the right mode.
    if out.exists():
        out.unlink()
    r = subprocess.run([moon_exe(), "build", "--target", "native", "-g", pkg],
                       cwd=str(ROOT), env=env)
    if r.returncode != 0:
        raise RuntimeError(f"android build failed: {pkg}")
    return out


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("example", help="category/name, e.g. 3d/showcase")
    ap.add_argument("--apk", action="store_true")
    ap.add_argument("--skip-build", action="store_true")
    args = ap.parse_args(argv)

    if not device_present():
        print("SKIP: no adb device attached")
        return 0
    subprocess.run(["bash", str(ROOT / "tools/android/setup-toolchain.sh")],
                   cwd=str(ROOT), capture_output=True)

    cat_name = args.example.strip("/")
    slug = re.sub(r"[^a-z0-9]+", "_", cat_name.lower()).strip("_")
    so = artifact(cat_name) if args.skip_build else build(cat_name, so=args.apk)

    shots = ROOT / "_build/screenshots"
    shots.mkdir(parents=True, exist_ok=True)

    if not args.apk:
        ensure_device_assets()
        remote = f"/data/local/tmp/tycho-{slug}"
        remote_png = f"/data/local/tmp/tycho-{slug}.png"
        adb("push", str(so), remote)
        adb("shell", "chmod", "755", remote)
        # exec-out gives a clean stdout pipe (no PTY), unlike `adb shell`.
        # TYCHO_FONT_DIR lets font-dependent scenes find the pushed fonts.
        out = sh(["adb", "exec-out",
                  f"TYCHO_FONT_DIR=/data/local/tmp/fonts TYCHO_ANDROID=1 "
                  f"TYCHO_SCREENSHOT={remote_png} {remote}"]).stdout
        print(out.strip())
        pull_screenshot(remote_png, shots / f"{slug}.png")
        ok = "] OK" in out
        print(f"[{cat_name}] headless:", "PASS" if ok else "FAIL")
        return 0 if ok else 1

    # Android package segments must start with a letter; prefix the slug.
    package = f"io.tycho.x{slug}"
    apk = ROOT / f"_build/tycho-{slug}.apk"
    pkg_cmd = [sys.executable, str(ROOT / "tools/android/package-apk.py"),
               str(so), "-o", str(apk), "--package", package,
               "--label", cat_name]
    if cat_name in APK_ORIENTATION:
        pkg_cmd += ["--orientation", APK_ORIENTATION[cat_name]]
    r = subprocess.run(pkg_cmd, cwd=str(ROOT))
    if r.returncode != 0:
        print(f"[{cat_name}] apk: FAIL (packaging)")
        return 1
    adb("install", "-r", str(apk))
    adb("logcat", "-c")
    adb("shell", "am", "start", "-n", f"{package}/android.app.NativeActivity")
    time.sleep(8)
    out = adb("shell", "run-as", package, "cat", "files/stdout.log")
    pull_screenshot("files/screenshot.png", shots / f"{slug}.png", package=package)
    log = adb("logcat", "-d", "-s", "tycho:*", "AndroidRuntime:E")
    pid = adb("shell", "pidof", package).strip()
    adb("shell", "am", "force-stop", package)
    print(out.strip())
    # Windowed scenes loop interactively and only print `OK` on the headless
    # branch, so the APK pass criterion is: a surface was created, the process
    # is alive, and nothing failed/crashed.
    surface = "surface created" in log
    crashed = "FATAL" in log or "] FAIL" in out
    ok = surface and bool(pid) and not crashed
    print(f"[{cat_name}] apk: surface={surface} alive={bool(pid)} crashed={crashed}")
    print(f"[{cat_name}] apk:", "PASS" if ok else "FAIL")
    return 0 if ok else 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))