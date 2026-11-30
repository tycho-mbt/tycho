#!/usr/bin/env python3
"""Static gates for the Tycho workspace.

One script replaces the three shell files that used to carry these rules
(`check-examples-pure.sh` at the repo root, `tools/check-examples-pure.sh` --
a *different* set of rules under the same name -- and
`check-math-layering.sh` / `tools/check-3d-layering.sh`), so the same rules run
unchanged on Linux, macOS and Windows.

Usage:
    python tools/check-gates.py                 # every gate
    python tools/check-gates.py examples-pure   # one gate
    python tools/check-gates.py math-layering 3d-layering

Exit status is 0 only when every selected gate passes.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

# Directories that never take part in a gate.
SKIP_DIRS = {"_build", "target", ".mooncakes", ".toolchain", ".git"}


def read(path: Path) -> str:
    return path.read_text(encoding="utf-8", errors="replace")


def walk(dirpath: Path, pattern: str):
    """`dirpath.rglob(pattern)` minus build directories."""
    for path in dirpath.rglob(pattern):
        if SKIP_DIRS.intersection(path.parts):
            continue
        yield path


# --------------------------------------------------------------------------- #
# examples-pure
# --------------------------------------------------------------------------- #

# Examples must stay pure MoonBit: no C stubs, no native-stub declarations.
_C_SUFFIXES = {".c", ".cc", ".cpp"}

# The typed 3D examples go through @t3d/@tgeo and must not drop to raw RHI
# drawing commands. general/3d-hud composes 2D + 3D on purpose, so only the
# 2d/ui ban is waived for it; the raw-RHI ban still applies.
_PURITY_SCOPE = ("3d/", "geometry/", "general/3d-hud")
_RAW_RHI = (
    "create_graphics_pipeline",
    "create_compute_pipeline",
    "begin_render_pass",
    "bind_vertex",
    "bind_index",
    "draw_indexed",
    "upload_floats",
    "create_buffer_with",
)


def gate_examples_pure() -> list[str]:
    errors: list[str] = []
    examples = ROOT / "examples"

    for path in walk(examples, "*"):
        if path.is_file() and path.suffix in _C_SUFFIXES:
            errors.append(f"PURITY: C stub in examples: {path.relative_to(ROOT)}")

    for pkg in walk(examples, "moon.pkg"):
        if "native-stub" in read(pkg):
            errors.append(
                f"PURITY: native-stub declared in an example moon.pkg: {pkg.relative_to(ROOT)}"
            )

    for pkg in sorted(examples.glob("*/*/moon.pkg")):
        name = pkg.parent.relative_to(examples).as_posix()
        if not name.startswith(_PURITY_SCOPE):
            continue

        pkg_text = read(pkg)
        if name != "general/3d-hud" and re.search(r"tycho_2d|tycho_ui", pkg_text):
            errors.append(f"PURITY: {name} imports a 2d/ui sibling")
        if "laplaceliu/tycho_3d" not in pkg_text:
            errors.append(f"PURITY: {name} does not import tycho_3d")

        main = pkg.parent / "main.mbt"
        if main.is_file():
            main_text = read(main)
            for raw in _RAW_RHI:
                if raw in main_text:
                    errors.append(f"PURITY: {name} calls raw RHI '{raw}'")

    return errors


# --------------------------------------------------------------------------- #
# math-layering (ADR-002)
# --------------------------------------------------------------------------- #

def gate_math_layering() -> list[str]:
    errors: list[str] = []
    math = ROOT / "math"

    # 1. The math module depends on nothing from laplaceliu/*.
    for name in ("moon.mod", "moon.pkg"):
        path = math / name
        if path.is_file() and re.search(r'^\s*"laplaceliu/', read(path), re.M):
            errors.append(f"LAYERING: math/{name} must not depend on laplaceliu/* packages")

    # 2. No upward references from the math sources.
    sources = list(math.glob("*.mbt")) + list((math / "f64").glob("*.mbt"))
    for path in sources:
        hit = re.search(r"@(tycho|g2d|vk|shader|win)\b", read(path))
        if hit:
            errors.append(
                f"LAYERING: math/{path.name} references the RHI/2D/UI/bindings ({hit.group(0)})"
            )

    # 3. @tmath only in the RHI facade (tests and benchmarks are exempt).
    exempt = {"rhi.mbt", "types.mbt"}
    for path in (ROOT / "tycho").glob("*.mbt"):
        if path.name in exempt or path.name.endswith(
            ("_test.mbt", "_wbtest.mbt", "_bench.mbt")
        ):
            continue
        if "@tmath" in read(path):
            errors.append(f"LAYERING: @tmath used outside the RHI facade: tycho/{path.name}")

    return errors


# --------------------------------------------------------------------------- #
# 3d-layering
# --------------------------------------------------------------------------- #

# module -> (moon.pkg path, allowed import pattern)
_LAYERS = (
    ("geometry", "geometry/moon.pkg",
     r"^(laplaceliu/tycho_math$|moonbitlang/core/)"),
    # nurbs core is math-only; the optional mesh adapter is a separate module.
    ("nurbs", "nurbs/moon.pkg",
     r"^(laplaceliu/tycho_math|moonbitlang/core/)"),
    ("nurbs_mesh", "nurbs_mesh/moon.pkg",
     r"^(laplaceliu/tycho_nurbs$|laplaceliu/tycho_geometry$|laplaceliu/tycho_math|moonbitlang/core/)"),
    # tycho_image is a leaf decoder used to upload embedded glTF textures.
    ("3d", "3d/moon.pkg",
     r"^(laplaceliu/tycho$|laplaceliu/tycho_math$|laplaceliu/tycho_geometry$"
     r"|laplaceliu/tycho_image$|laplaceliu/tycho/pool$|moonbitlang/core/)"),
)

_SOURCE_RULES = (
    ("3d", r"@g2d|@ui\b|tycho_2d|tycho_ui", "references 2d/ui"),
    ("geometry", r"@tycho\b|@g2d|@ui\b|create_buffer|create_texture|PipelineDesc",
     "touches GPU/RHI concepts"),
    ("nurbs",
     r"@tgeo|@tycho\b|@t3d|@g2d|@ui\b|@vk|@shader|tycho_geometry"
     r"|create_buffer|create_texture|PipelineDesc",
     "touches geometry/RHI/2d/ui (nurbs core must be math-only)"),
)


def gate_3d_layering() -> list[str]:
    errors: list[str] = []

    for label, pkg_path, allowed in _LAYERS:
        path = ROOT / pkg_path
        if not path.is_file():
            continue
        for dep in re.findall(r'"([^"]+)"', read(path)):
            if not re.search(allowed, dep):
                errors.append(f"LAYERING: {label} imports forbidden package '{dep}'")

    for module, pattern, message in _SOURCE_RULES:
        for path in (ROOT / module).glob("*.mbt"):
            if re.search(pattern, read(path)):
                errors.append(f"LAYERING: {module}/{path.name} {message}")

    return errors


# --------------------------------------------------------------------------- #
# runner
# --------------------------------------------------------------------------- #

GATES = {
    "examples-pure": gate_examples_pure,
    "math-layering": gate_math_layering,
    "3d-layering": gate_3d_layering,
}


def main(argv: list[str]) -> int:
    names = argv[1:] or list(GATES)
    unknown = [n for n in names if n not in GATES]
    if unknown:
        print(f"unknown gate(s): {', '.join(unknown)}", file=sys.stderr)
        print(f"available: {', '.join(GATES)}", file=sys.stderr)
        return 2

    failed = []
    for name in names:
        errors = GATES[name]()
        if errors:
            failed.append(name)
            for line in errors:
                print(line, file=sys.stderr)
            print(f"{name}: FAILED", file=sys.stderr)
        else:
            print(f"{name}: OK")

    if failed:
        print(f"\ngates failed: {', '.join(failed)}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
