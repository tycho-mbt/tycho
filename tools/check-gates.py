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


_L5_EXAMPLE_SCOPES = (
    "2d/",
    "3d/",
    "ui/",
    "geometry/",
    "nurbs/",
    "general/3d-hud",
)
_EXAMPLE_FORBIDDEN_L0_APIS = {
    "laplaceliu/tycho_vulkan",
    "laplaceliu/tycho_dx12",
    "laplaceliu/tycho_webgpu",
    "laplaceliu/tycho_webgpu/native",
    "laplaceliu/tycho_webgpu/js",
    "laplaceliu/tycho_metal",
    "laplaceliu/tycho_window",
    "laplaceliu/tycho_window/wsi",
}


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

    for pkg in sorted(walk(examples, "moon.pkg")):
        name = pkg.parent.relative_to(examples).as_posix()
        pkg_text = read(pkg)
        deps = _imports(pkg)
        is_thin_entry = name.endswith(("/native", "/js", "/android"))

        # L5 examples (and cross-target RHI scene libraries) must stay free of L0 graphics/window APIs.
        if name.startswith(_L5_EXAMPLE_SCOPES):
            for dep in deps:
                if dep in _EXAMPLE_FORBIDDEN_L0_APIS:
                    errors.append(
                        f"PURITY: L5 example {name} directly imports L0 API '{dep}'"
                    )
        if name.startswith("rhi/") and 'pkgtype(kind: "library")' in pkg_text:
            for dep in deps:
                if dep in _EXAMPLE_FORBIDDEN_L0_APIS or dep == "laplaceliu/tycho_shader":
                    errors.append(
                        f"PURITY: cross-target RHI scene {name} imports native/L0 dependency '{dep}'"
                    )

        if is_thin_entry or not name.startswith(_PURITY_SCOPE):
            continue

        if name != "general/3d-hud" and re.search(r"tycho_2d|tycho_ui", pkg_text):
            errors.append(f"PURITY: {name} imports a 2d/ui sibling")
        if "laplaceliu/tycho_3d" not in pkg_text:
            errors.append(f"PURITY: {name} does not import tycho_3d")

        for src_name in ("scene.mbt", "main.mbt"):
            src = pkg.parent / src_name
            if src.is_file():
                src_text = read(src)
                for raw in _RAW_RHI:
                    if raw in src_text:
                        errors.append(f"PURITY: {name}/{src_name} calls raw RHI '{raw}'")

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
    # The renderer reaches the RHI through the virtual core (`tycho/rhi`) and the
    # platform types through `tycho/plat`; the legacy monolith is not allowed.
    ("3d", "3d/moon.pkg",
     r"^(laplaceliu/tycho/rhi$|laplaceliu/tycho/rhi/types$|laplaceliu/tycho/plat$"
     r"|laplaceliu/tycho_math$|laplaceliu/tycho_geometry$"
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
        # Only the import block: `overrides` and `pkgtype` also carry quoted
        # strings, and an override path is not a dependency.
        for dep in _imports(path):
            if not re.search(allowed, dep):
                errors.append(f"LAYERING: {label} imports forbidden package '{dep}'")

    for module, pattern, message in _SOURCE_RULES:
        for path in (ROOT / module).glob("*.mbt"):
            if re.search(pattern, read(path)):
                errors.append(f"LAYERING: {module}/{path.name} {message}")

    return errors


# --------------------------------------------------------------------------- #
# rhi-layering (ADR-005 R1-R4, R6)
# --------------------------------------------------------------------------- #
#
# The module matrix in roadmap/adr-005-module-architecture.md only holds if the
# dependency edges hold. These are the edges that decide whether the browser
# target stays buildable, so they are checked structurally instead of by review.

# L5 renderers reach the RHI through `laplaceliu/tycho/rhi`; the legacy monolith
# (`laplaceliu/tycho`) is native-only and is being deleted.
_L5 = ("tycho/pool", "2d", "3d", "ui")
_LEGACY = "laplaceliu/tycho"

# L1 contracts are pure data and must not import anything above them.
_L1 = ("tycho/rhi/types", "shader/reflect")
_L1_ALLOWED = re.compile(
    r"^(laplaceliu/tycho_math|laplaceliu/tycho_shader/reflect|moonbitlang/core/)"
)

# L3 typed cores must not know a concrete graphics API.
_L3 = ("tycho/rhi", "tycho/plat", "tycho/app")
_GRAPHICS_API = {
    "laplaceliu/tycho_vulkan",
    "laplaceliu/tycho_dx12",
    "laplaceliu/tycho_webgpu",
    "laplaceliu/tycho_webgpu/native",
    "laplaceliu/tycho_webgpu/js",
    "laplaceliu/tycho_metal",
}

# A renderer branching on the OS instead of on a capability is how the platform
# matrix leaks into drawing code.
_OS_BRANCH = re.compile(r"@win\.platform\(\)|@win\.Platform|@tycho_plat\.Target::current")


def _pkg_file(rel: str) -> Path:
    return ROOT / rel / "moon.pkg"


def _imports(path: Path) -> list[str]:
    """Dependencies of a `moon.pkg`, i.e. only what is inside `import { ... }`.

    Scoping matters: `pkgtype(kind: "library")` and `overrides: [ ... ]` are also
    quoted strings, and a bare `findall` over the file picks them up.
    """
    if not path.is_file():
        return []
    block = re.search(r"import\s*\{(.*?)\}", read(path), re.S)
    return re.findall(r'"([^"]+)"', block.group(1)) if block else []


def gate_rhi_layering() -> list[str]:
    errors: list[str] = []

    # R1: no L5 package may import the legacy monolith.
    for pkg in _L5:
        for dep in _imports(_pkg_file(pkg)):
            if dep == _LEGACY:
                errors.append(
                    f"R1: {pkg} imports the legacy monolith '{_LEGACY}' "
                    f"(use laplaceliu/tycho/rhi)"
                )

    # R2: L1 stays pure data.
    for pkg in _L1:
        for dep in _imports(_pkg_file(pkg)):
            if not _L1_ALLOWED.search(dep):
                errors.append(f"R2: {pkg} (L1 contract) imports '{dep}'")

    # R3: L3 stays graphics-API free.
    for pkg in _L3:
        for dep in _imports(_pkg_file(pkg)):
            if dep in _GRAPHICS_API:
                errors.append(f"R3: {pkg} (L3 core) imports the graphics API '{dep}'")

    # R4: a foreign_library is C-backed for the whole package, so the build plan
    # has to be able to skip it on other targets.
    for path in walk(ROOT, "moon.pkg"):
        body = read(path)
        if 'kind: "foreign_library"' in body and "supported_targets" not in body:
            pkg = path.parent.relative_to(ROOT).as_posix()
            errors.append(
                f"R4: {pkg} is a foreign_library but does not declare supported_targets"
            )

    # R6: renderers ask for a capability, never for a platform.
    for pkg in _L5:
        for path in walk(ROOT / pkg, "*.mbt"):
            if path.name.endswith(("_test.mbt", "_wbtest.mbt", "_bench.mbt")):
                continue
            hit = _OS_BRANCH.search(read(path))
            if hit:
                rel = path.relative_to(ROOT).as_posix()
                errors.append(
                    f"R6: {rel} branches on the platform ({hit.group(0)}); "
                    f"ask DeviceCapabilities::supports instead"
                )

    return errors


# --------------------------------------------------------------------------- #
# example-overrides (ADR-005 R5)
# --------------------------------------------------------------------------- #
#
# A virtual package has exactly one implementation per build, chosen by the
# package being built. A library cannot choose it (that declaration is silently
# ignored), so every executable that *reaches* a virtual package has to name the
# implementation itself. This gate builds the real package graph and checks that.

_VIRTUAL = (
    "laplaceliu/tycho/rhi/backend",
    "laplaceliu/tycho/plat/backend",
)


def _package_graph() -> tuple[dict[str, list[str]], dict[Path, str]]:
    """package path -> imports, plus a directory -> package path map.

    Both are derived from the workspace itself rather than a hand-written list,
    so a new package is covered the moment it gets a `moon.pkg`.
    """
    graph: dict[str, list[str]] = {}
    dirs: dict[Path, str] = {}
    modules: list[tuple[Path, str]] = []
    for mod in walk(ROOT, "moon.mod"):
        name = re.search(r'^name\s*=\s*"([^"]+)"', read(mod), re.M)
        if name:
            modules.append((mod.parent, name.group(1)))

    for base, name in modules:
        for pkg in sorted(base.rglob("moon.pkg")):
            if SKIP_DIRS.intersection(pkg.parts):
                continue
            rel = pkg.parent.relative_to(base).as_posix()
            full = name if rel == "." else f"{name}/{rel}"
            # Only real imports, and only intra-workspace ones: the gate asks
            # which workspace packages an executable reaches.
            graph[full] = [d for d in _imports(pkg) if d.startswith("laplaceliu/")]
            dirs[pkg.parent] = full
    return graph, dirs


def gate_example_overrides() -> list[str]:
    errors: list[str] = []
    graph, dirs = _package_graph()

    def reachable(start: str) -> set[str]:
        seen: set[str] = set()
        stack = [start]
        while stack:
            node = stack.pop()
            if node in seen:
                continue
            seen.add(node)
            stack.extend(graph.get(node, ()))
        return seen

    for example in walk(ROOT / "examples", "moon.pkg"):
        pkg = dirs.get(example.parent)
        if pkg is None:
            continue
        body = read(example)
        rel = example.parent.relative_to(ROOT / "examples").as_posix()

        declared = re.search(r"overrides\s*:\s*\[(.*?)\]", body, re.S)
        chosen = re.findall(r'"([^"]+)"', declared.group(1)) if declared else []
        is_executable = 'pkgtype(kind: "executable")' in body

        # Only an executable can choose an implementation -- and only its choice
        # counts. A library that declares `overrides` is not just redundant but
        # actively misleading: the compiler ignores it (measured 2026-12-01: a
        # library pinned to `rhi/backend/native` still builds for js when the
        # consuming executable overrides it), so the declaration reads like a
        # constraint that does not exist. Examples used to carry such pins on
        # their shared hosts (`exwin_rhi`, `exwin_2d`), which made the js build
        # look impossible for reasons no reviewer could see in the build output.
        if not is_executable:
            if chosen:
                errors.append(
                    f"R5: examples/{rel} is a library but declares overrides "
                    f"{chosen}; a library cannot choose a backend (only the "
                    f"executable can), so move it to the examples that build it"
                )
            continue

        needed = {v for v in _VIRTUAL if v in reachable(pkg)}
        for virtual in sorted(needed):
            matches = [c for c in chosen if c.startswith(virtual + "/")]
            if len(matches) != 1:
                errors.append(
                    f"R5: examples/{rel} reaches '{virtual}' and must declare exactly "
                    f"one override for it (found {len(matches)})"
                )
    return errors


# --------------------------------------------------------------------------- #
# rhi-reexport (ADR-005 R2)
# --------------------------------------------------------------------------- #
#
# reexport.mbt claims to be kept in sync with rhi/types, but nothing checked it:
# BindingLayout was added there and not re-exported, so 2d could not name it as
# @rhi.BindingLayout and failed to compile one commit later. An empty parse is
# treated as a failure, because a gate that matches nothing passes vacuously --
# which is exactly how the first version of this check behaved.

_PUB_TYPE_RE = re.compile(r"^pub(?:\s*\(all\))?\s+(?:enum|struct)\s+(\w+)", re.M)
_REEXPORT_TYPE_RE = re.compile(r"\btype\s+(\w+)")


def gate_rhi_reexport() -> list[str]:
    types_mbti = ROOT / "tycho" / "rhi" / "types" / "pkg.generated.mbti"
    reexport = ROOT / "tycho" / "rhi" / "reexport.mbt"
    if not types_mbti.is_file() or not reexport.is_file():
        return ["R2: cannot find rhi/types/pkg.generated.mbti or rhi/reexport.mbt"]
    declared = set(_PUB_TYPE_RE.findall(read(types_mbti)))
    if not declared:
        return ["R2: parsed no public type out of rhi/types/pkg.generated.mbti"]
    exported = set(_REEXPORT_TYPE_RE.findall(read(reexport)))
    return [
        f"R2: rhi/types declares '{n}' but rhi/reexport.mbt does not re-export it"
        for n in sorted(declared - exported)
    ]




def parse_cells(text: str) -> list[dict]:
    """Just enough TOML for `matrix.toml`: `[[cell]]` tables of scalars and
    one-line string arrays.

    Python 3.10 has no `tomllib` and the toolchain does not ship `tomli`, so the
    gate parses the shape it owns instead of adding a dependency for it.
    """
    cells: list[dict] = []
    current: dict | None = None
    for raw in text.splitlines():
        line = raw.split("#", 1)[0].strip() if not raw.strip().startswith("#") else ""
        if not line:
            continue
        if line == "[[cell]]":
            current = {}
            cells.append(current)
            continue
        if current is None or "=" not in line:
            continue
        key, value = line.split("=", 1)
        key = key.strip()
        value = value.strip()
        if value.startswith("[") and value.endswith("]"):
            inner = value[1:-1].strip()
            current[key] = [
                item.strip().strip('"') for item in inner.split(",") if item.strip()
            ]
        else:
            current[key] = value.strip('"')
    return cells


def gate_matrix_cells() -> list[str]:
    """`matrix.toml` must describe cells that actually exist (ADR-005 D6).

    The file is the one place that says which (target, backend) pairs are real, so
    a row pointing at a package that was moved or deleted would quietly turn the
    document into fiction. Status values are restricted too: "verified" means a
    frame has been looked at, and the evidence field must say where.
    """
    path = ROOT / "matrix.toml"
    if not path.is_file():
        return ["matrix-cells: matrix.toml is missing"]
    cells = parse_cells(read(path))
    if not cells:
        return ["matrix-cells: no [[cell]] rows"]

    errors = []
    allowed_status = {"verified", "compiles", "planned"}
    seen = set()
    for index, cell in enumerate(cells, start=1):
        label = f"cell {index}"
        target = cell.get("target")
        backend = cell.get("backend")
        if target not in {"native", "js"}:
            errors.append(f"matrix-cells: {label} has target {target!r}, expected native or js")
        if backend not in {"Vulkan", "Dx12", "WebGpu", "Metal"}:
            errors.append(f"matrix-cells: {label} has backend {backend!r}")
        key = (target, backend)
        if key in seen:
            errors.append(f"matrix-cells: {label} repeats {target}/{backend}")
        seen.add(key)
        status = cell.get("status")
        if status not in allowed_status:
            errors.append(
                f"matrix-cells: {label} status {status!r} is not one of {sorted(allowed_status)}"
            )
        if status == "verified" and not cell.get("evidence"):
            errors.append(f"matrix-cells: {label} claims verified without evidence")
        if not cell.get("platforms"):
            errors.append(f"matrix-cells: {label} names no platform")
        for field in ("rhi_impl", "plat_impl"):
            rel = cell.get(field)
            if not rel:
                errors.append(f"matrix-cells: {label} has no {field}")
                continue
            if not (ROOT / rel / "moon.pkg").is_file():
                errors.append(f"matrix-cells: {label} {field} '{rel}' is not a package")
        driver_rel = cell.get("driver")
        if driver_rel and not (ROOT / driver_rel / "moon.pkg").is_file():
            errors.append(f"matrix-cells: {label} driver '{driver_rel}' is not a package")
    return errors


# --------------------------------------------------------------------------- #
# driver-isolation (Backend Matrix v2)
# --------------------------------------------------------------------------- #
#
# Enforces the structural boundary that keeps backends decoupled:
#   1. `tycho/rhi/driver` (L1.5 contract + DriverRouter) is target-agnostic and
#      must never import any concrete graphics API or native windowing package.
#   2. Thin virtual shims (`tycho/rhi/backend/{native,js}`) must only wire
#      drivers into `DriverRouter` and never import graphics APIs directly.
#   3. Every isolated driver package (`tycho/rhi/driver/*`) may only touch its
#      own graphics API — never a sibling backend's API bindings.

_ALL_API_DEPS = {
    "laplaceliu/tycho_vulkan",
    "laplaceliu/tycho_dx12",
    "laplaceliu/tycho_webgpu",
    "laplaceliu/tycho_webgpu/native",
    "laplaceliu/tycho_webgpu/js",
    "laplaceliu/tycho_metal",
    "laplaceliu/tycho_window",
    "laplaceliu/tycho_window/wsi",
}

_WGPU_API_DEPS = {
    "laplaceliu/tycho_webgpu",
    "laplaceliu/tycho_webgpu/native",
    "laplaceliu/tycho_webgpu/js",
}

_DRIVER_FORBIDDEN_APIS = {
    "tycho/rhi/driver/vulkan": {
        "laplaceliu/tycho_dx12",
        "laplaceliu/tycho_metal",
        *_WGPU_API_DEPS,
    },
    "tycho/rhi/driver/dx12": {
        "laplaceliu/tycho_vulkan",
        "laplaceliu/tycho_metal",
        *_WGPU_API_DEPS,
    },
    "tycho/rhi/driver/wgpu_common": _ALL_API_DEPS,
    "tycho/rhi/driver/wgpu_native": {
        "laplaceliu/tycho_vulkan",
        "laplaceliu/tycho_dx12",
        "laplaceliu/tycho_metal",
        "laplaceliu/tycho_webgpu/js",
    },
    "tycho/rhi/driver/wgpu_js": {
        "laplaceliu/tycho_vulkan",
        "laplaceliu/tycho_dx12",
        "laplaceliu/tycho_metal",
        "laplaceliu/tycho_webgpu",
        "laplaceliu/tycho_webgpu/native",
        "laplaceliu/tycho_window",
        "laplaceliu/tycho_window/wsi",
    },
    "tycho/rhi/driver/metal": {
        "laplaceliu/tycho_vulkan",
        "laplaceliu/tycho_dx12",
        *_WGPU_API_DEPS,
    },
}


def gate_driver_isolation() -> list[str]:
    errors: list[str] = []

    # 1. L1.5 driver contract + router stays graphics-API and target-agnostic.
    for dep in _imports(_pkg_file("tycho/rhi/driver")):
        if dep in _ALL_API_DEPS:
            errors.append(
                f"ISOLATION: tycho/rhi/driver must stay API-agnostic but imports '{dep}'"
            )

    # 2. Thin virtual shims only register isolated drivers into DriverRouter.
    for shim in ("tycho/rhi/backend/native", "tycho/rhi/backend/js"):
        for dep in _imports(_pkg_file(shim)):
            if dep in _ALL_API_DEPS:
                errors.append(
                    f"ISOLATION: {shim} is a thin router shim and must not directly import '{dep}'"
                )

    # 3. Each isolated driver never imports a sibling backend's API.
    for drv, forbidden in _DRIVER_FORBIDDEN_APIS.items():
        pkg = _pkg_file(drv)
        if not pkg.is_file():
            errors.append(f"ISOLATION: expected isolated driver package '{drv}' is missing")
            continue
        for dep in _imports(pkg):
            if dep in forbidden:
                errors.append(
                    f"ISOLATION: {drv} leaks sibling graphics API '{dep}'"
                )

    # 4. Target declarations for JS and native WebGPU packages.
    for rel, target in (
        ("tycho/rhi/driver/wgpu_js", "js"),
        ("webgpu/js", "js"),
        ("webgpu/native", "native"),
    ):
        pkg = _pkg_file(rel)
        if not pkg.is_file():
            errors.append(f"ISOLATION: expected package '{rel}' is missing")
        elif f'supported_targets = "{target}"' not in read(pkg):
            errors.append(f'ISOLATION: {rel} must declare supported_targets = "{target}"')

    # 5. Browser RHI driver must delegate all JS FFI to `laplaceliu/tycho_webgpu/js`.
    for path in (ROOT / "tycho/rhi/driver/wgpu_js").glob("*.mbt"):
        if 'extern "js"' in read(path):
            errors.append(
                f'ISOLATION: {path.relative_to(ROOT)} contains raw extern "js" (move L0 bindings into webgpu/js)'
            )

    return errors


# --------------------------------------------------------------------------- #
# runner
# --------------------------------------------------------------------------- #

GATES = {
    "examples-pure": gate_examples_pure,
    "math-layering": gate_math_layering,
    "3d-layering": gate_3d_layering,
    "rhi-layering": gate_rhi_layering,
    "driver-isolation": gate_driver_isolation,
    "example-overrides": gate_example_overrides,
    "rhi-reexport": gate_rhi_reexport,
    "matrix-cells": gate_matrix_cells,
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
