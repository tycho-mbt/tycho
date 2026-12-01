#!/usr/bin/env python3
"""Declare the backend overrides a package needs, so it can be linked.

A virtual package has exactly one implementation per build, and the choice is
made by the package being *built*. A library therefore cannot make it for its
consumers (that declaration is silently ignored), which means every executable
-- and every library's own test executable -- has to name the implementation
itself.

That is easy to forget and only shows up at link time, so this tool walks the
real package graph (the same one `tools/check-gates.py` checks with R5) and
writes the missing `options(overrides: [...])` blocks for the native target.

Usage:
    python3 tools/fix-overrides.py            # report what is missing
    python3 tools/fix-overrides.py --write    # write the overrides
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SKIP_DIRS = {"_build", "target", ".mooncakes", ".toolchain", ".git"}

# virtual package -> the implementation to select on a native build
VIRTUAL = {
    "laplaceliu/tycho/rhi/backend": "laplaceliu/tycho/rhi/backend/native",
    "laplaceliu/tycho/plat/backend": "laplaceliu/tycho/plat/backend/native",
}


def read(path: Path) -> str:
    return path.read_text(encoding="utf-8", errors="replace")


def imports(path: Path) -> list[str]:
    block = re.search(r"import\s*\{(.*?)\}", read(path), re.S)
    return re.findall(r'"([^"]+)"', block.group(1)) if block else []


def build_graph() -> tuple[dict[str, list[str]], dict[Path, str]]:
    graph: dict[str, list[str]] = {}
    dirs: dict[Path, str] = {}
    for mod in ROOT.rglob("moon.mod"):
        if SKIP_DIRS.intersection(mod.parts):
            continue
        name = re.search(r'^name\s*=\s*"([^"]+)"', read(mod), re.M)
        if not name:
            continue
        base, modname = mod.parent, name.group(1)
        for pkg in sorted(base.rglob("moon.pkg")):
            if SKIP_DIRS.intersection(pkg.parts):
                continue
            rel = pkg.parent.relative_to(base).as_posix()
            full = modname if rel == "." else f"{modname}/{rel}"
            graph[full] = [d for d in imports(pkg) if d.startswith("laplaceliu/")]
            dirs[pkg.parent] = full
    return graph, dirs


def needed(graph: dict[str, list[str]], start: str) -> list[str]:
    seen: set[str] = set()
    stack = [start]
    while stack:
        node = stack.pop()
        if node in seen:
            continue
        seen.add(node)
        stack.extend(graph.get(node, ()))
    return [v for v in VIRTUAL if v in seen]


def existing_overrides(text: str) -> list[str]:
    block = re.search(r"overrides\s*:\s*\[(.*?)\]", text, re.S)
    return re.findall(r'"([^"]+)"', block.group(1)) if block else []


def main(argv: list[str]) -> int:
    write = "--write" in argv
    graph, dirs = build_graph()
    missing = 0

    for pkg_dir, pkg in sorted(dirs.items(), key=lambda kv: kv[1]):
        want = needed(graph, pkg)
        if not want:
            continue
        body = read(pkg_dir / "moon.pkg")
        # A virtual package cannot override itself, and an implementation package
        # must not name another implementation (that would point a js build at
        # native stubs). Both are skipped rather than "fixed".
        if re.search(r"^virtual\(", body, re.M):
            continue
        have = existing_overrides(body)
        absent = [VIRTUAL[v] for v in want if not any(h.startswith(v + "/") for h in have)]
        if not absent:
            continue
        missing += 1
        rel = pkg_dir.relative_to(ROOT).as_posix()
        print(f"{rel}: needs {len(absent)} override(s)")
        if not write:
            continue
        entries = "\n".join(f'  "{p}",' for p in absent)
        block = f"\noptions(overrides: [\n{entries}\n])\n"
        if "options(" in body:
            # an existing options block (e.g. `targets`) is left alone: merging
            # two option blocks by text is not safe, so this is reported loudly.
            print(f"  !! {rel}/moon.pkg already has an options() block -- add the override by hand")
            continue
        (pkg_dir / "moon.pkg").write_text(body.rstrip() + "\n" + block)

    print(f"\n{missing} package(s) need overrides")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
