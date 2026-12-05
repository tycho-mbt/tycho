#!/usr/bin/env python3
"""Fast verification gate: `moon check`, every module's unit tests, and the
headless examples that must report zero validation errors.

Replaces `verify.sh` so the same gate runs on Linux, macOS and Windows. The
example list is the part worth having: `moon test` cannot tell you whether a
GPU example actually validated its commands.

Usage:
    python tools/verify.py
"""

from __future__ import annotations

import sys

from moonenv import moon

MODULES = (
    "tycho",
    "shader",
    "geometry",
    "2d",
    "3d",
    "ui",
    "image",
    "window",
    "dx12",
)

# Cross-target examples are split into `scene.mbt` plus thin `native/`, `js/` and
# `android/` executables, so the runnable entry is the `<name>/native` subpackage
# (same convention as run-ci-suite.py). 2-level main packages keep bare paths.
HEADLESS_EXAMPLES = (
    "examples/rhi/triangle/native",
    "examples/rhi/texture/native",
    "examples/rhi/mrt-postprocess",
    "examples/2d/showcase/native",
    "examples/3d/showcase/native",
    "examples/3d/skinning/native",
    "examples/3d/morph/native",
    "examples/3d/gltf/native",
    "examples/general/3d-hud/native",
    "examples/ui/gallery/native",
)

# Only buildable and runnable where the Win32 Vulkan structs exist.
WINDOWS_ONLY_EXAMPLES = (
    "examples/vulkan/win32-interop",
    "examples/dx12/vulkan-interop",
)


def totals_line(output: str) -> str:
    for line in output.splitlines():
        if line.startswith("Total tests"):
            return line.strip()
    return "no test summary"


def main() -> int:
    # Keep our own progress lines in order with `moon`'s output when piped.
    sys.stdout.reconfigure(line_buffering=True)

    failed = False

    print("== moon check")
    checked = moon("check", capture=True)
    if checked.returncode != 0:
        sys.stdout.write(checked.stdout)
        sys.stderr.write(checked.stderr)
        print("verify: moon check FAILED", file=sys.stderr)
        return 1

    print("\n== moon test")
    for module in MODULES:
        # Path filtering (not `-p`) keeps `moon` from building the blackbox test
        # executables of unrelated example packages.
        result = moon("test", "--target", "native", module, capture=True)
        summary = totals_line(result.stdout)
        status = "ok  " if result.returncode == 0 else "FAIL"
        print(f"{status} {module:<10} {summary}")
        if result.returncode != 0:
            failed = True
            sys.stderr.write(result.stderr)

    examples = list(HEADLESS_EXAMPLES)
    if sys.platform == "win32":
        examples += list(WINDOWS_ONLY_EXAMPLES)

    print("\n== headless examples")
    for example in examples:
        result = moon("run", "--target", "native", example, capture=True)
        output = result.stdout + result.stderr
        detail = ""
        for line in output.splitlines():
            if "OK" in line or "validation" in line:
                detail = line.strip()
        if result.returncode == 0 and "OK" in output:
            print(f"ok   {example}")
            if detail:
                print(f"       {detail}")
        else:
            failed = True
            reason = "non-zero exit" if result.returncode != 0 else "no OK in output"
            print(f"FAIL {example} ({reason})", file=sys.stderr)
            for line in output.splitlines()[-20:]:
                print(f"       {line}", file=sys.stderr)

    print()
    if failed:
        print("verify: FAILED", file=sys.stderr)
        return 1
    print("verify: all checks passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
