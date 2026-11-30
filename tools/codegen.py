#!/usr/bin/env python3
"""Regenerate the Vulkan/DX12 bindings and verify the committed output.

Replaces `generate.sh` and `check-generated.sh` with one cross-platform entry
point, so the same code path runs on Linux, macOS and Windows.

Usage:
    python tools/codegen.py generate [extra codegen args...]
    python tools/codegen.py check
"""

from __future__ import annotations

import os
import shutil
import subprocess
import sys
from pathlib import Path

from moonenv import ROOT, build_env, moon

CODEGEN_BIN_DIR = ROOT / "_build/native/debug/build/laplaceliu/tycho_codegen"

# Every file codegen/main.mbt writes. Keep this in sync when it grows a new
# output; the untracked-file probe below catches the case where we forget.
VULKAN_GENERATED = (
    "enums.mbt",
    "types.mbt",
    "dispatch.mbt",
    "dispatch_stub.c",
    "structs.mbt",
    "structs_stub.c",
)
DX12_GENERATED = ("dispatch_generated.c", "dispatch_generated.mbt")


def git_in(subdir: str, *args: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        ["git", "-C", str(ROOT / subdir), *args],
        capture_output=True,
        text=True,
    )


def codegen_exe() -> Path:
    for name in ("tycho_codegen.exe", "tycho_codegen"):
        candidate = CODEGEN_BIN_DIR / name
        if candidate.is_file():
            return candidate
    sys.exit(f"error: codegen binary not found under {CODEGEN_BIN_DIR}")


def generate(extra: list[str]) -> None:
    # Build codegen first so broken generated output cannot block regeneration.
    moon("build", "--target", "native", "codegen", check=True)
    subprocess.run(
        [str(codegen_exe()), *extra], cwd=str(ROOT), env=build_env(), check=True
    )
    moon("build", "--target", "native", "vulkan", check=True)
    print("regenerated and rebuilt laplaceliu/tycho_vulkan OK")


def tool_available(name: str) -> bool:
    return shutil.which(name, path=build_env()["PATH"]) is not None


def windows_sdk_d3d12() -> Path | None:
    """The d3d12.h this repo pins, if the Windows SDK is installed."""
    roots = []
    for var in ("ProgramFiles(x86)", "ProgramFiles"):
        value = os.environ.get(var)
        if value:
            roots.append(Path(value) / "Windows Kits" / "10" / "Include")
    # Git Bash / WSL style mounts, for the shell habits this repo grew up with.
    roots += [
        Path("/c/Program Files (x86)/Windows Kits/10/Include"),
        Path("/mnt/c/Program Files (x86)/Windows Kits/10/Include"),
    ]
    for root in roots:
        if not root.is_dir():
            continue
        for version in sorted(root.iterdir(), reverse=True):
            header = version / "um" / "d3d12.h"
            if header.is_file():
                return header
    return None


def check() -> int:
    generate([])

    dirty = False

    if git_in("vulkan", "diff", "--quiet", "--", *VULKAN_GENERATED).returncode:
        dirty = True
    if git_in("dx12", "diff", "--quiet", "--", *DX12_GENERATED).returncode:
        dirty = True

    # A brand-new generated file would be untracked rather than modified, so the
    # diff above stays quiet and drift would slip through unnoticed.
    untracked = []
    for subdir, patterns in (
        ("vulkan", ("*.mbt", "*.c")),
        ("dx12", DX12_GENERATED),
    ):
        listed = git_in(subdir, "ls-files", "--others", "--exclude-standard", "--", *patterns)
        for line in listed.stdout.splitlines():
            if line.strip():
                untracked.append(f"{subdir}/{line.strip()}")

    # DX12: the COM ABI manifest is committed, so this runs without the SDK.
    if subprocess.run(
        [sys.executable, str(ROOT / "tools/gen-dx12-bindings.py"), "--check"],
        cwd=ROOT,
        stdout=subprocess.DEVNULL,
    ).returncode:
        dirty = True

    # Committed shader bytecode. Each generator needs its compiler; skip (loudly)
    # where it is absent. A compiler-version mismatch is reported but is not
    # drift: the generators compare a source digest, not raw bytes.
    for label, script, tool, env_flag in (
        ("DXIL", "gen-hlsl-shaders.py", "dxc", "TYCHO_DXC"),
        ("dual-target (SPIR-V + DXIL)", "gen-slang-shaders.py", "slangc", "TYCHO_SLANGC"),
    ):
        if not (tool_available(tool) or os.environ.get(env_flag)):
            print(
                f"WARNING: {tool} not found, skipping the {label} shader check",
                file=sys.stderr,
            )
            continue
        run = subprocess.run(
            [sys.executable, str(ROOT / "tools" / script), "--check"],
            cwd=str(ROOT),
            capture_output=True,
            text=True,
        )
        for line in run.stdout.splitlines():
            if line.startswith("WARN"):
                print(line)
        if run.returncode != 0:
            sys.stderr.write(run.stderr)
            dirty = True

    if untracked:
        dirty = True

    if not dirty:
        print("generated code in sync (zero diff)")
    else:
        print(
            "ERROR: generated code differs from committed — "
            "run `python tools/codegen.py generate` and commit",
            file=sys.stderr,
        )
        for subdir, files in (("vulkan", VULKAN_GENERATED), ("dx12", DX12_GENERATED)):
            stat = git_in(subdir, "diff", "--stat", "--", *files)
            if stat.stdout:
                sys.stderr.write(stat.stdout)
        if untracked:
            print("unexpected untracked generated files:", file=sys.stderr)
            for line in untracked:
                print(f"  {line}", file=sys.stderr)

    # DX12 surface completeness. Needs the Windows SDK headers, so it only runs
    # where they exist; the manifest and the dispatch layer themselves are
    # committed.
    header = windows_sdk_d3d12()
    if header is not None:
        if subprocess.run(
            [sys.executable, str(ROOT / "tools/dx12-coverage.py"), "--check"],
            cwd=ROOT,
        ).returncode:
            return 1
    else:
        print(
            "note: Windows SDK headers not found, skipping the DX12 completeness check",
            file=sys.stderr,
        )

    return 1 if dirty else 0


def main(argv: list[str]) -> int:
    command = argv[1] if len(argv) > 1 else "generate"
    if command == "generate":
        generate(argv[2:])
        return 0
    if command == "check":
        return check()
    print(f"unknown command: {command}", file=sys.stderr)
    print("usage: codegen.py [generate|check] [args...]", file=sys.stderr)
    return 2


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
