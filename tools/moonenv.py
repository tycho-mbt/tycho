#!/usr/bin/env python3
"""Shared MoonBit environment helpers for the scripts in tools/.

Every gate and generator runs the MoonBit CLI the same way: with the pinned
`.toolchain` directory (created by setup-unix.sh) and `~/.moon/bin` ahead of
PATH. That plumbing used to be copy-pasted into four scripts; it lives here now.

Import from a sibling script (`python tools/build.py` puts this directory on
sys.path):

    from moonenv import ROOT, build_env, moon
"""

from __future__ import annotations

import os
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def build_env() -> dict[str, str]:
    """Environment with the pinned toolchain and the MoonBit CLI on PATH."""
    env = os.environ.copy()
    extra = []
    toolchain = ROOT / ".toolchain"
    if toolchain.is_dir():
        extra.append(str(toolchain))
    moon_bin = Path.home() / ".moon" / "bin"
    if moon_bin.is_dir():
        extra.append(str(moon_bin))
    if extra:
        env["PATH"] = os.pathsep.join(extra + [env.get("PATH", "")])
    return env


def moon_exe() -> str:
    exe = shutil.which("moon", path=build_env()["PATH"])
    if exe is None:
        sys.exit("error: `moon` not found on PATH; run ./setup-unix.sh first")
    return exe


def moon(
    *args: str,
    cwd: Path | None = None,
    capture: bool = False,
    check: bool = False,
) -> subprocess.CompletedProcess:
    """Run `moon <args>` from the workspace root (or `cwd`)."""
    return subprocess.run(
        [moon_exe(), *args],
        cwd=str(cwd or ROOT),
        env=build_env(),
        capture_output=capture,
        text=capture,
        check=check,
    )
