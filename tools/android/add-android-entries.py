#!/usr/bin/env python3
"""Generate `android/` entry packages for the cross-target scene examples.

Every example that has a target-agnostic `scene.mbt` plus a thin `native/`
executable gets an identical `android/` executable (same `@scene.run()` entry,
same overrides). The Android backend is the same `native + Vulkan` cell, so the
entry is byte-for-byte the native one; only the folder name differs.

    python3 tools/android/add-android-entries.py [--dry-run]

Idempotent: existing `android/` folders are left untouched.
"""

from __future__ import annotations

import argparse
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
EXAMPLES = ROOT / "examples"
SCOPES = ("rhi", "2d", "3d", "ui", "general", "geometry", "nurbs")


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args(argv)

    created = 0
    skipped = 0
    for scope in SCOPES:
        base = EXAMPLES / scope
        if not base.is_dir():
            continue
        for scene_dir in sorted(base.iterdir()):
            if not scene_dir.is_dir():
                continue
            native = scene_dir / "native"
            if not (scene_dir / "scene.mbt").is_file():
                continue
            if not (native / "main.mbt").is_file() or not (native / "moon.pkg").is_file():
                continue
            android = scene_dir / "android"
            rel = scene_dir.relative_to(EXAMPLES).as_posix()
            if android.exists():
                skipped += 1
                continue
            print(f"add {rel}/android")
            created += 1
            if args.dry_run:
                continue
            android.mkdir()
            shutil.copyfile(native / "main.mbt", android / "main.mbt")
            shutil.copyfile(native / "moon.pkg", android / "moon.pkg")
    print(f"created={created} skipped(existing)={skipped}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))