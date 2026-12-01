#!/usr/bin/env python3
"""Runtime-object parity gates for the Android cross-build.

Two checks:

* `--setup`: informational diff of the host `libmoonbitrun.o` (mimalloc) public
  symbol set against the Android rebuild. Hidden/internal symbols (e.g. the
  TLS `_mi_heap_default`, emutls-renamed on Android) are excluded: they are not
  part of the link interface.

* default (post-build): the correctness gate. Every mimalloc symbol referenced
  (undefined) by the Android-built `libruntime.a` and link-core objects must be
  defined by the Android mimalloc object. This is what the linker needs, and it
  is immune to internal-symbol drift between mimalloc build flags.
"""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
HOME = Path.home()


def nm_defined(obj: str) -> set[str]:
    out = subprocess.run(["nm", "-g", "--defined-only", obj],
                         capture_output=True, text=True, check=True).stdout
    return {line.split()[-1] for line in out.splitlines() if line.strip()}


def nm_undefined(obj: str) -> set[str]:
    out = subprocess.run(["nm", "-u", obj],
                         capture_output=True, text=True, check=True).stdout
    return {line.split()[-1] for line in out.splitlines() if line.strip()}


def public_mi(obj: str) -> set[str]:
    # readelf visibility: keep only DEFAULT visibility symbols (the link face).
    out = subprocess.run(["readelf", "-s", obj],
                         capture_output=True, text=True, check=True).stdout
    syms: set[str] = set()
    for line in out.splitlines():
        parts = line.split()
        # readelf -s columns: Num Value Size Type Bind Vis Ndx Name.
        # HIDDEN globals still resolve at static link time (the host object is
        # built with -fvisibility=hidden); only LOCAL symbols are out of scope.
        if len(parts) >= 8 and parts[4] == "GLOBAL" and parts[5] in ("DEFAULT", "HIDDEN"):
            name = parts[7]
            # TLS internals (e.g. _mi_heap_default) are emutls-renamed on
            # Android and never part of the static link interface.
            if parts[3] == "TLS":
                continue
            if re.match(r"^_?mi_", name):
                syms.add(name)
    return syms


def setup_check() -> int:
    host = HOME / ".moon/lib/libmoonbitrun.o"
    android = ROOT / ".toolchain-android/lib/libmoonbitrun-android.o"
    if not host.is_file() or not android.is_file():
        print("parity: missing objects, skip")
        return 0
    h, a = public_mi(str(host)), public_mi(str(android))
    missing = h - a
    if missing:
        print(f"parity: WARNING {len(missing)} host public symbols missing on android:")
        for s in sorted(missing)[:20]:
            print(f"  {s}")
        return 1
    print(f"parity: OK ({len(h)} host public mimalloc symbols covered)")
    return 0


def build_check() -> int:
    build = ROOT / "_build/native/debug/build"
    android = ROOT / ".toolchain-android/lib/libmoonbitrun-android.o"
    if not android.is_file():
        print("parity: android mimalloc object missing; run setup-toolchain.sh")
        return 1
    defined = nm_defined(str(android))
    refs: set[str] = set()
    targets = [build / "libruntime.a"]
    targets += sorted((build / "__moonbit_link_core__").glob("*.o"))
    for t in targets:
        if t.is_file():
            refs |= {s for s in nm_undefined(str(t)) if re.match(r"^_?mi_", s)}
    missing = refs - defined
    if missing:
        print(f"parity: FAIL unresolved mimalloc refs: {sorted(missing)}")
        return 1
    print(f"parity: OK ({len(refs)} referenced mimalloc symbols resolved)")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--setup", action="store_true")
    args = ap.parse_args()
    return setup_check() if args.setup else build_check()


if __name__ == "__main__":
    raise SystemExit(main())