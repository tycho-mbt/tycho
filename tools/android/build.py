#!/usr/bin/env python3
"""Cross-build MoonBit packages for Android with the NDK toolchain.

    python3 tools/android/build.py [packages...]     # default: tycho/plat/smoke
    python3 tools/android/build.py --all             # whole workspace (minus desktop-only)
    python3 tools/android/build.py --so <package>    # link a NativeActivity .so

`moon` picks the toolchain from PATH (`.toolchain-android` first); cc-wrap.py
rewrites the two prebuilt host runtime objects at link time. After the build,
the mimalloc reference-parity gate runs and artifacts are reported with their
ELF architecture.
"""

from __future__ import annotations

import argparse
import os
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from moonenv import ROOT, build_env, moon_exe  # noqa: E402

SKIP_DIRS = {"_build", "target", ".mooncakes", ".toolchain", ".toolchain-android", ".git"}
# Desktop-only packages that cannot link on Android (Win32 interop etc.).
ANDROID_SKIP = (
    "examples/vulkan/win32-interop",
    "examples/dx12/vulkan-interop",
    "examples/window",
)


def workspace_packages() -> list[str]:
    packages = []
    for pkg in ROOT.rglob("moon.pkg"):
        rel = pkg.parent.relative_to(ROOT)
        if SKIP_DIRS.intersection(rel.parts):
            continue
        packages.append(rel.as_posix())
    return sorted(packages)


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("packages", nargs="*")
    ap.add_argument("--all", action="store_true")
    ap.add_argument("--so", action="store_true",
                    help="link the artifact as a NativeActivity shared library")
    ap.add_argument("--release", action="store_true")
    args, extra = ap.parse_known_args(argv)

    setup = subprocess.run(["bash", str(ROOT / "tools/android/setup-toolchain.sh")],
                           cwd=str(ROOT))
    if setup.returncode != 0:
        return setup.returncode

    env = build_env()
    env["PATH"] = str(ROOT / ".toolchain-android") + os.pathsep + env["PATH"]
    env["TYCHO_ANDROID_SO"] = "1" if args.so else "0"

    if args.all:
        selected = [p for p in workspace_packages()
                    if not any(p == s or p.startswith(s + "/") for s in ANDROID_SKIP)]
    else:
        selected = args.packages or ["tycho/plat/smoke"]

    mode = "--release" if args.release else "-g"
    print(f"android packages: {len(selected)}")
    rc = subprocess.run(
        [moon_exe(), "build", "--target", native_target(), mode, *extra, *selected],
        cwd=str(ROOT), env=env,
    ).returncode
    if rc != 0:
        return rc

    parity = subprocess.run(
        [sys.executable, str(ROOT / "tools/android/check-runtime-parity.py")],
        cwd=str(ROOT),
    ).returncode
    if parity != 0:
        return parity

    profile = "release" if args.release else "debug"
    build = ROOT / "_build/native" / profile / "build"
    for art in sorted(build.glob("*.exe")):
        kind = subprocess.run(["file", "-b", str(art)], capture_output=True,
                              text=True).stdout.strip()
        print(f"artifact: {art.relative_to(ROOT)}\n  {kind}")
    return 0


def native_target() -> str:
    return "native"


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))