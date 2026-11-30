#!/usr/bin/env python3
"""Run any Tycho example under Wayland with one command.

Wayland is Linux-only by nature; this lives in Python so the whole `tools/`
directory stays one language.

Usage:
    python tools/run-wayland.py [--nvidia|--lavapipe] <module/name> [args...]

Examples:
    python tools/run-wayland.py rhi/pbr-showcase --window
    python tools/run-wayland.py window/wayland
"""

from __future__ import annotations

import os
import shutil
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BUILD_DIR = ROOT / "_build/native/debug/build/laplaceliu/tycho_vulkan_examples"
LAVAPIPE_ICDS = (
    "/usr/share/vulkan/icd.d/lvp_icd.x86_64.json",
    "/usr/share/vulkan/icd.d/lvp_icd.json",
)

USAGE = "Usage: run-wayland.py [--nvidia|--lavapipe] <example-name> [args...]"


def main(argv: list[str]) -> int:
    args = argv[1:]
    driver = "auto"
    while args:
        if args[0] == "--nvidia":
            driver = "nvidia"
            args = args[1:]
        elif args[0] == "--lavapipe":
            driver = "lavapipe"
            args = args[1:]
        elif args[0] in ("-h", "--help"):
            print(USAGE)
            return 0
        else:
            break

    if not args:
        print(USAGE, file=sys.stderr)
        return 1

    name = args[0]
    extra = args[1:]

    exe = BUILD_DIR / name / f"{name.rsplit('/', 1)[-1]}.exe"
    if not exe.is_file():
        print(f"ERROR: {exe} not found — run python3 tools/build.py first.", file=sys.stderr)
        return 1

    env = os.environ.copy()
    env.setdefault("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}")
    env["TYCHO_WINDOW_BACKEND"] = "wayland"
    runtime_dir = Path(env["XDG_RUNTIME_DIR"])

    weston = None
    nested = False
    display = env.get("WAYLAND_DISPLAY", "")
    if display and (runtime_dir / display).is_socket():
        pass
    elif (runtime_dir / "wl-preview").is_socket():
        env["WAYLAND_DISPLAY"] = "wl-preview"
        nested = True
    elif shutil.which("weston") and env.get("DISPLAY"):
        env["WAYLAND_DISPLAY"] = "wl-preview"
        nested = True
        log = open("/tmp/tycho-weston.log", "w")
        weston = subprocess.Popen(
            [
                "weston", "--backend=x11-backend.so", "--socket=wl-preview",
                "--width=1024", "--height=768",
            ],
            stdout=log,
            stderr=subprocess.STDOUT,
        )
        try:
            for _ in range(50):
                if (runtime_dir / "wl-preview").is_socket():
                    break
                time.sleep(0.1)
            if not (runtime_dir / "wl-preview").is_socket():
                print(
                    f"ERROR: weston failed to create {runtime_dir / 'wl-preview'} "
                    "(see /tmp/tycho-weston.log)",
                    file=sys.stderr,
                )
                return 1
        finally:
            log.close()
    else:
        print(
            "ERROR: No Wayland compositor running and weston/DISPLAY not available.",
            file=sys.stderr,
        )
        return 1

    # Nested Weston on X11 exposes Mesa/llvmpipe buffers rather than NVIDIA DRM,
    # so default to lavapipe unless the caller asked for --nvidia or set
    # VK_DRIVER_FILES.
    if driver == "lavapipe" or (
        driver == "auto" and nested and not env.get("VK_DRIVER_FILES")
    ):
        for candidate in LAVAPIPE_ICDS:
            if Path(candidate).is_file():
                env["VK_DRIVER_FILES"] = candidate
                break

    try:
        return subprocess.run([str(exe), *extra], cwd=str(ROOT), env=env).returncode
    finally:
        if weston is not None:
            weston.terminate()
            try:
                weston.wait(timeout=5)
            except subprocess.TimeoutExpired:
                weston.kill()


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
