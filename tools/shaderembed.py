#!/usr/bin/env python3
"""Shared helpers for the shader -> MoonBit byte-array generators.

SPIR-V and DXIL bytes are not reproducible across compiler releases: the same
source compiled by two `dxc` / `slangc` builds produces different bytes. A plain
byte comparison therefore cannot tell "the source changed and the artifact is
stale" from "a different compiler built the same source", and the second case is
not something a developer can fix.

The generated header records a digest of the source plus the target list, and
the compiler that produced the artifact. `--check` only fails when the digest
moved; a digest match with a different compiler is reported as a warning.
"""

from __future__ import annotations

import hashlib
import re
import subprocess
from pathlib import Path

_DIGEST = re.compile(r"^// source-sha256: (\S+)$", re.M)
_COMPILER = re.compile(r"^// compiler: (.+)$", re.M)


def source_digest(source: Path, targets: list[str]) -> str:
    """Digest of the shader source *and* the entry points it is built for."""
    digest = hashlib.sha256()
    digest.update(source.read_bytes())
    digest.update(b"\0")
    digest.update("\n".join(targets).encode("utf-8"))
    return digest.hexdigest()[:16]


def compiler_version(exe: str, *flags: str) -> str:
    """First non-empty line of `<exe> <flags>`, e.g. the compiler version."""
    try:
        run = subprocess.run(
            [exe, *flags], capture_output=True, text=True, timeout=60
        )
    except (OSError, subprocess.SubprocessError):
        return "unknown"
    for line in ((run.stdout or "") + (run.stderr or "")).splitlines():
        if line.strip():
            return line.strip()
    return "unknown"


def meta_lines(digest: str, compiler: str) -> list[str]:
    return [f"// source-sha256: {digest}", f"// compiler: {compiler}"]


def classify(output: Path, rendered: str, digest: str) -> tuple[str, str]:
    """Compare a committed artifact with freshly generated output.

    Returns one of:
      ("sync", "")             -- byte identical
      ("compiler-drift", who)  -- same source, different compiler; not a failure
      ("stale", detail)        -- the source or the target list changed
    """
    current = output.read_text(encoding="utf-8") if output.is_file() else ""
    if current == rendered:
        return "sync", ""

    recorded = _DIGEST.search(current)
    if recorded is None:
        return "stale", "no source digest recorded"
    if recorded.group(1) != digest:
        return "stale", f"source digest {recorded.group(1)} -> {digest}"

    who = _COMPILER.search(current)
    return "compiler-drift", who.group(1) if who else "unknown"
