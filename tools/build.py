#!/usr/bin/env python3
"""Build every package in the workspace for the native target.

`moon build` has no --exclude, and one package that cannot link on the current
platform fails the whole run. The two Win32 Vulkan interop examples are the only
such packages: they call accessors that `vulkan/structs_stub.c` emits only when
`VK_USE_PLATFORM_WIN32_KHR` is defined, which happens on Windows and nowhere
else. They are therefore dropped from the path list everywhere else.

Works on Linux, macOS and Windows.

Usage:
    python tools/build.py [extra `moon build` arguments...]
"""

from __future__ import annotations

import subprocess
import sys
from pathlib import Path

from moonenv import ROOT, build_env, moon_exe

SKIP_DIRS = {"_build", "target", ".mooncakes", ".toolchain", ".git"}

# Only link on Windows; see the module docstring.
WIN32_ONLY = (
    "examples/vulkan/win32-interop",
    "examples/dx12/vulkan-interop",
)


def platform_name() -> str:
    if sys.platform == "win32":
        return "windows"
    if sys.platform == "darwin":
        return "macos"
    if sys.platform.startswith("linux"):
        return "linux"
    return sys.platform


def workspace_packages() -> list[str]:
    """Every package directory, relative to the workspace root, POSIX-style."""
    packages = []
    for pkg in ROOT.rglob("moon.pkg"):
        rel = pkg.parent.relative_to(ROOT)
        if SKIP_DIRS.intersection(rel.parts):
            continue
        packages.append(rel.as_posix())
    return sorted(packages)


def main(argv: list[str]) -> int:
    # Keep our own progress lines in order with `moon`'s output when piped.
    sys.stdout.reconfigure(line_buffering=True)

    platform = platform_name()
    moons = () if platform == "windows" else WIN32_ONLY

    selected, skipped = [], []
    for rel in workspace_packages():
        if any(rel == moon or rel.startswith(moon + "/") for moon in moons):
            skipped.append(rel)
        else:
            selected.append(rel)

    print(f"platform: {platform}")
    print(f"packages: {len(selected)} to build, {len(skipped)} skipped")
    for rel in skipped:
        print(f"  skip {rel} (only links on Windows)")

    return subprocess.run(
        [moon_exe(), "build", "--target", "native", *argv[1:], *selected],
        cwd=str(ROOT),
        env=build_env(),
    ).returncode


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
