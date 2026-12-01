#!/usr/bin/env python3
"""Generate the RHI backend ABI from the public RHI interface.

The roadmap splits the RHI into a concrete core (`laplaceliu/tycho/rhi`, which
owns every type and method) and a virtual backend package that can only carry
abstract types and free functions. This script turns

    pub fn Device::create_pipeline(Self, PipelineDesc) -> Pipeline raise RhiError

into

    pub fn backend_device_create_pipeline(UInt64, @types.PipelineDesc) -> UInt64

Mapping rules (see roadmap/spikes/m0-v1-virtual-package-boundary.md in the
boundary is primitive-only):

  * `Self` and every opaque handle become `UInt64`.
  * Plain data types stay, qualified as `@types.<Name>` (they will live in
    `laplaceliu/tycho/rhi/types`, importable by both core and backend).
  * A method that `raise`s and returns a handle maps to `-> UInt64` with `0`
    meaning failure; the core raises using `backend_last_error()`.
  * A method that `raise`s and returns `Unit` maps to `-> Int32` (`0` = ok).
  * Anything else that cannot cross the boundary (closure parameters, a raising
    method returning a value) is reported, not silently guessed.

Usage:
    python tools/gen-rhi-backend.py --report ../roadmap/spikes/m2-rhi-backend-surface.md
    python tools/gen-rhi-backend.py --out tycho/rhi/backend/pkg.mbti
    python tools/gen-rhi-backend.py --check tycho/rhi/backend/pkg.mbti
"""

from __future__ import annotations

import argparse
import re
import sys
from dataclasses import dataclass, field
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_INTERFACE = ROOT / "tycho" / "pkg.generated.mbti"

# Opaque handle types: the backend only ever sees them as ids.
HANDLES = {
    "Device",
    "Swapchain",
    "Pipeline",
    "Buffer",
    "Texture",
    "Sampler",
    "CommandBuffer",
    "TimestampPool",
    "AccelStruct",
    "BindlessHeap",
    "ComputePass",
    "RenderPass",
    "Fence",
}

# Types the core owns end-to-end: it expands them into primitive backend calls
# before anything crosses the boundary (e.g. a `BindGroup` replays its recorded
# `bind_*` operations). Methods mentioning them stay in the core.
CORE_ONLY_TYPES = {"BindGroup"}

PRIMITIVES = {
    "Int",
    "Int8",
    "Int16",
    "Int32",
    "Int64",
    "UInt",
    "UInt8",
    "UInt16",
    "UInt32",
    "UInt64",
    "Double",
    "Float",
    "Bool",
    "String",
    "Unit",
    "Byte",
    "Char",
    "Bytes",
}

CONTAINERS = {"Array", "FixedArray", "Option"}

# Window handles from other modules are opaque to the backend too. The RHI's
# public API uses `tycho_window.Window` today and `tycho_plat.Window` once the
# platform split lands; both collapse to an id.
QUALIFIED_HANDLES = {
    "@tycho_window.Window",
    "@tycho_plat.Window",
}

# Input and platform types move from `tycho_window` to `tycho_plat` in M1, so the
# generated ABI refers to their future home.
MODULE_REWRITES = {"@tycho_window.": "@tycho_plat."}


@dataclass
class Method:
    owner: str
    name: str
    params: list[str]
    ret: str
    raises: bool


@dataclass
class Report:
    total_methods: int = 0
    mapped: list[tuple[Method, list[str]]] = field(default_factory=list)
    core_only: list[tuple[Method, str]] = field(default_factory=list)
    skipped: list[tuple[Method, str]] = field(default_factory=list)


def split_top_level(text: str, sep: str = ",") -> list[str]:
    """Split on `sep` while ignoring separators inside (), [] and {}."""
    out, depth, current = [], 0, []
    for ch in text:
        if ch in "([{":
            depth += 1
        elif ch in ")]}":
            depth -= 1
        if ch == sep and depth == 0:
            out.append("".join(current).strip())
            current = []
        else:
            current.append(ch)
    if current:
        tail = "".join(current).strip()
        if tail:
            out.append(tail)
    return out


METHOD_RE = re.compile(r"^pub fn ([A-Z][A-Za-z0-9_]*)::([a-z][A-Za-z0-9_]*)\((.*)\)\s*->\s*(.+)$")


def parse_method(line: str) -> Method | None:
    match = METHOD_RE.match(line.strip())
    if not match:
        return None
    owner, name, raw_params, raw_ret = match.groups()
    raises = False
    ret = raw_ret.strip()
    if " raise" in ret:
        ret, _, _ = ret.partition(" raise")
        raises = True
    # A trailing bare `raise` (no error type) is still a raising method.
    if ret.endswith(" raise"):
        ret = ret[: -len(" raise")].strip()
        raises = True
    params = []
    for param in split_top_level(raw_params):
        body = param
        # Drop labels (`depth? : X`) but keep the type: the backend ABI has no
        # default arguments.
        head, sep, tail = body.partition(":")
        if sep:
            body = tail.strip()
        params.append(body)
    return Method(owner=owner, name=name, params=params, ret=ret.strip(), raises=raises)


def map_type(text: str, core: bool = False) -> str | None:
    """Map one type to its ABI form, or None when it cannot cross the boundary.

    `core=True` produces the core-side spelling, where handles are the opaque
    structs from `@types` rather than ids.
    """
    t = text.strip()
    if not t:
        return None
    if "->" in t or t.startswith("("):
        return None
    if t.endswith("?"):
        inner = map_type(t[:-1], core=core)
        return None if inner is None else inner + "?"
    if t == "Self":
        return None if core else "UInt64"
    if t in HANDLES:
        return t if core else "UInt64"
    if t in QUALIFIED_HANDLES:
        return "UInt64" if not core else "@tycho_plat.Window"
    if t in PRIMITIVES:
        return t
    if t.startswith("@"):
        for prefix, replacement in MODULE_REWRITES.items():
            if t.startswith(prefix):
                return replacement + t[len(prefix) :]
        return t
    for container in CONTAINERS:
        prefix = container + "["
        if t.startswith(prefix) and t.endswith("]"):
            inner = map_type(t[len(prefix) : -1], core=core)
            return None if inner is None else f"{container}[{inner}]"
    if re.fullmatch(r"[A-Z][A-Za-z0-9_]*", t):
        return f"@types.{t}"
    return None


def snake(name: str) -> str:
    return re.sub(r"(?<!^)(?=[A-Z])", "_", name).lower()


def split_tuple(text: str) -> list[str] | None:
    """Split `(A, B, ...)` into its elements, or None when it is not a tuple."""
    t = text.strip()
    if not (t.startswith("(") and t.endswith(")")) or "->" in t:
        return None
    parts = split_top_level(t[1:-1])
    return parts if len(parts) >= 2 else None


def convert(method: Method) -> tuple[list[str] | None, str]:
    """Return (backend signatures, reason) — None when nothing can be emitted."""
    if method.owner in CORE_ONLY_TYPES:
        return None, f"core-only type (`{method.owner}` never reaches the backend)"
    for param in method.params + [method.ret]:
        if param in CORE_ONLY_TYPES:
            return None, f"core-only type (`{param}` is expanded by the core)"

    mapped_params = []
    for param in method.params:
        mapped = map_type(param)
        if mapped is None:
            return None, f"parameter type `{param}` cannot cross the boundary"
        mapped_params.append(mapped)
    params = ", ".join(mapped_params)
    name = f"backend_{snake(method.owner)}_{method.name}"

    # Tuples cannot cross the boundary, so they become one function per element.
    tuple_ret = split_tuple(method.ret)
    if tuple_ret is not None:
        signatures = []
        for index, element in enumerate(tuple_ret):
            mapped = map_type(element)
            if mapped is None:
                return None, f"tuple element `{element}` cannot cross the boundary"
            signatures.append(f"pub fn {name}_{chr(ord('a') + index)}({params}) -> {mapped}")
        return signatures, ""

    ret = map_type(method.ret)
    if ret is None:
        return None, f"return type `{method.ret}` cannot cross the boundary"
    if method.raises:
        if ret == "UInt64":
            pass  # 0 = failure, core raises from backend_last_error()
        elif ret == "Unit":
            ret = "Int32"  # 0 = ok
        else:
            # Value-returning failures use a caller-allocated one-element slot.
            # mbti signatures carry no parameter names, so the slot is positional.
            slot = f"FixedArray[{ret}]"
            joined = f"{params}, {slot}" if params else slot
            return [f"pub fn {name}({joined}) -> Int32"], ""
    return [f"pub fn {name}({params}) -> {ret}"], ""


def generate(interface: Path) -> tuple[Report, str]:
    report = Report()
    signatures: list[str] = []
    for line in interface.read_text(encoding="utf-8").splitlines():
        method = parse_method(line)
        if method is None:
            continue
        report.total_methods += 1
        emitted, reason = convert(method)
        if emitted is not None and method.owner not in HANDLES:
            # Value types (BufferUsage, TextureUsage, *Desc, ClearColor, ...) are
            # implemented in rhi/types, so a backend entry point would never be
            # called. Emitting one only produced silent zero-returning stubs, so
            # keep them off the virtual surface entirely.
            report.core_only.append(
                (method, f"`{method.owner}` is not an opaque handle")
            )
            emitted = None
        if emitted is None:
            if "core-only" in reason or method.owner not in HANDLES:
                if not any(m is method for m, _ in report.core_only):
                    report.core_only.append((method, reason))
            else:
                report.skipped.append((method, reason))
        else:
            report.mapped.append((method, emitted))
            signatures.extend(emitted)

    lines = [
        "package \"laplaceliu/tycho/rhi/backend\"",
        "",
        "// GENERATED by tools/gen-rhi-backend.py — DO NOT EDIT.",
        "//",
        "// The virtual backend ABI. Every function is a free function over primitive",
        "// handles; the typed API and RhiError live in laplaceliu/tycho/rhi.",
        "",
        "// Values",
    ]
    lines.extend(signatures)
    lines.append("pub fn backend_last_error() -> String")
    lines.append("")
    return report, "\n".join(lines)


def render_report(report: Report) -> str:
    mapped_count = len(report.mapped)
    core_only_count = len(report.core_only)
    skipped_count = len(report.skipped)
    total = report.total_methods or 1
    lines = [
        "# M2 — RHI backend ABI coverage",
        "",
        "Generated by `tools/gen-rhi-backend.py` from `tycho/pkg.generated.mbti`.",
        "",
        f"- public methods parsed: **{report.total_methods}**",
        f"- mapped to backend functions: **{mapped_count}** ({mapped_count * 100 // total}%)",
        f"- core-only wrappers: **{core_only_count}**",
        f"- not yet expressible across the boundary: **{skipped_count}**",
        "",
        "## Not yet expressible",
        "",
    ]
    if report.skipped:
        lines.append("| method | reason |")
        lines.append("|---|---|")
        for method, reason in report.skipped:
            lines.append(f"| `{method.owner}::{method.name}` | {reason} |")
    else:
        lines.append("_None._")
    core_ok = 0
    core_gaps: list[tuple[Method, str]] = []
    for method, _ in report.mapped:
        code, reason = emit_core_method(method)
        if code is None:
            core_gaps.append((method, reason))
        else:
            core_ok += 1
    lines.extend(
        [
            "",
            "## Core forwarding layer",
            "",
            f"- generated `rhi/core_generated.mbt` methods: **{core_ok}** / {len(report.mapped)}",
            f"- not generated: **{len(core_gaps)}**",
            "",
        ]
    )
    if core_gaps:
        lines.append("| method | reason |")
        lines.append("|---|---|")
        for method, reason in core_gaps:
            lines.append(f"| `{method.owner}::{method.name}` | {reason} |")
        lines.append("")
    lines.extend(["", "## Core-only wrappers", ""])
    if report.core_only:
        lines.append("| method | reason |")
        lines.append("|---|---|")
        for method, reason in report.core_only:
            lines.append(f"| `{method.owner}::{method.name}` | {reason} |")
    else:
        lines.append("_None._")
    lines.extend(
        [
            "",
            "## Mapping rules",
            "",
            "| source shape | backend ABI |",
            "|---|---|",
            "| `Self`, opaque handles, `Window` | `UInt64` |",
            "| plain data types | `@types.<Name>` (imported, not redefined) |",
            "| `raise` + returns a handle | `-> UInt64`, `0` = failure |",
            "| `raise` + returns `Unit` | `-> Int32`, `0` = ok |",
            "| `raise` + returns a value | `-> Int32` + trailing `FixedArray[T]` slot |",
            "| returns `(A, B)` | two functions, `<name>_a` / `<name>_b` |",
            "| `@tycho_window.<Input>` | rewritten to `@tycho_plat.<Input>` |",
            "",
            "## Remaining gaps",
            "",
            "Closure parameters (`render_pass`, `compute_pass`, `swapchain_pass`) cannot",
            "cross the boundary, so the core rewrites them into the existing",
            "`begin_*_pass` / `end_*_pass` backend calls. `upload_subregions` takes an",
            "array of tuples and needs either a flat struct or a core-side loop.",
            "",
            "## Wiring an executable",
            "",
            "An executable needs **one override per virtual dependency**, and the RHI",
            "backend pulls in the platform backend transitively:",
            "",
            "```moonbit",
            "options(overrides: [",
            '  "laplaceliu/tycho/rhi/backend/skeleton",',
            '  "laplaceliu/tycho/plat/backend/native",',
            "])",
            "```",
            "",
            "## Verification",
            "",
            "```sh",
            "python3 tools/gen-rhi-backend.py --report <this file> \\",
            "  --out tycho/rhi/backend/pkg.mbti --stub-out tycho/rhi/backend/skeleton/impl.mbt --self-check",
            "moon run --target native tycho/rhi/smoke",
            "```",
            "",
            "`--self-check` type-checks the generated `pkg.mbti` in a throw-away module",
            "with stub `@types` / `@tycho_plat` / `@tycho_math` packages, so an invalid",
            "signature fails here instead of halfway through the M2 migration.",
            "",
            "`--stub-out` emits a compiling skeleton implementation (neutral returns,",
            "`abort` elsewhere) so a backend can start from a complete file instead of",
            "236 missing symbols; `tycho/rhi/smoke` builds and runs against it.",
            "",
        ]
    )
    return "\n".join(lines)


ZERO_VALUES = {
    "UInt64": "0",
    "UInt32": "0",
    "UInt16": "0",
    "UInt8": "0",
    "UInt": "0",
    "Int64": "0",
    "Int32": "0",
    "Int16": "0",
    "Int8": "0",
    "Int": "0",
    "Double": "0.0",
    "Float": "0.0",
    "Bool": "false",
    "String": '""',
    "Byte": "0",
    "Unit": "()",
}

SIGNATURE_RE = re.compile(r"^pub fn (\w+)\((.*)\) -> (.+)$")


CORE_DEFAULTS = {
    "Int32": "0",
    "Int": "0",
    "Int64": "0",
    "UInt32": "0",
    "UInt64": "0",
    "Double": "0.0",
    "Float": "0.0",
    "Bool": "false",
    "String": '""',
    "Bytes": 'b""',
    "Byte": "(0 : Byte)",
}


def zero_value(type_text: str) -> str | None:
    """A zero value usable as the initial element of an out-slot array."""
    if type_text in CORE_DEFAULTS:
        return CORE_DEFAULTS[type_text]
    match = re.fullmatch(r"FixedArray\[(.+)\]", type_text)
    if match:
        inner = zero_value(match.group(1))
        if inner is not None:
            return f"FixedArray::make(0, {inner})"
    return None


def emit_core_method(method: Method) -> tuple[str | None, str]:
    """Emit the core-side forwarding method for one backend method."""
    if method.owner not in HANDLES:
        return None, f"`{method.owner}` is not an opaque handle"
    for param in method.params + [method.ret]:
        if "Window" in param:
            return None, "window handles are created by tycho_plat, not by the backend"

    # Associated constructors (`Device::new`, `Device::new_desc`) have no Self
    # parameter but still return a handle, so they are forwarded the same way.
    has_self = bool(method.params) and method.params[0] == "Self"

    backend_name = f"backend_{snake(method.owner)}_{method.name}"
    params_text = []
    args = []
    if has_self:
        params_text.append(f"self : {method.owner}")
        args.append("self.id")
        rest = method.params[1:]
    else:
        rest = method.params
    for index, param in enumerate(rest, start=1):
        mapped = map_type(param, core=True)
        if mapped is None:
            return None, f"parameter type `{param}` cannot be forwarded"
        params_text.append(f"arg{index} : {mapped}")
        args.append(f"arg{index}.id" if param.strip() in HANDLES else f"arg{index}")

    # Return type: handles are the opaque structs from @types, data types become
    # @types.X as well.
    is_handle = False
    tuple_ret = split_tuple(method.ret)
    if method.ret == "Self":
        ret_text, is_handle = method.owner, True
    elif method.ret in HANDLES:
        ret_text, is_handle = method.ret, True
    elif method.ret in QUALIFIED_HANDLES:
        return None, "window handles are created by tycho_plat"
    elif tuple_ret is not None:
        mapped_elements = [map_type(element, core=True) for element in tuple_ret]
        if any(element is None for element in mapped_elements):
            return None, f"tuple return `{method.ret}` has an unmappable element"
        ret_text = "(" + ", ".join(mapped_elements) + ")"
    else:
        ret_text = map_type(method.ret, core=True)
        if ret_text is None:
            return None, f"return type `{method.ret}` cannot be forwarded"

    raise_suffix = " raise RhiError" if method.raises else ""
    signature = f"pub fn {method.owner}::{method.name}({', '.join(params_text)}) -> {ret_text}{raise_suffix}"
    call = f"@be.{backend_name}({', '.join(args)})"

    if tuple_ret is not None:
        joined = ", ".join(args)
        parts = [
            f"@be.{backend_name}_{chr(ord('a') + index)}({joined})"
            for index in range(len(tuple_ret))
        ]
        return signature + " {\n  (" + ", ".join(parts) + ")\n}", ""
    if is_handle:
        if method.raises:
            body = [
                f"  let id = {call}",
                "  if id == (0 : UInt64) {",
                "    raise backend_error()",
                "  }",
                f"  {{ id, }}",
            ]
        else:
            body = [f"  {{ id: {call} }}"]
    elif ret_text == "Unit":
        body = [f"  check({call})"] if method.raises else [f"  {call}"]
    elif method.raises:
        default = zero_value(ret_text)
        if default is None:
            return None, f"raises and returns `{ret_text}`, which needs an out-slot default"
        body = [
            f"  let slot : FixedArray[{ret_text}] = FixedArray::make(1, {default})",
            f"  check(@be.{backend_name}({', '.join(args + ['slot'])}))",
            "  slot[0]",
        ]
    else:
        body = [f"  {call}"]

    return signature + " {\n" + "\n".join(body) + "\n}", ""


def render_core(report: Report) -> tuple[str, list[tuple[Method, str]]]:
    lines = [
        "// GENERATED by tools/gen-rhi-backend.py — DO NOT EDIT.",
        "//",
        "// Core-side forwarding methods. Each one turns a typed call into a backend",
        "// request and converts the primitive result back into a handle, a value or a",
        "// RhiError.",
        "//",
        "// Known limitation: mbti does not carry optional-parameter defaults, and in",
        "// MoonBit `x? : T` means `T?` rather than a labeled argument, so labeled",
        "// parameters are emitted as positional `argN`. Defaults are restored by hand",
        "// when call sites migrate.",
        "",
    ]
    skipped: list[tuple[Method, str]] = []
    for method, _ in report.mapped:
        code, reason = emit_core_method(method)
        if code is None:
            skipped.append((method, reason))
        else:
            lines.append(code)
            lines.append("")
    return "\n".join(lines), skipped


def render_stub(signatures: list[str]) -> str:
    """Emit a compiling implementation of the ABI that aborts when called.

    It exists so the backend package can be built and type-checked before any
    real backend lands, and so vk / dx12 / wgpu start from a complete skeleton
    instead of an empty file with 236 missing symbols.
    """
    lines = [
        "// GENERATED by tools/gen-rhi-backend.py — DO NOT EDIT.",
        "//",
        "// Skeleton implementation of the RHI backend ABI. Every entry point aborts",
        "// except the ones that can return a neutral value, so the package type-checks",
        "// and each backend can replace functions one at a time.",
        "",
        "pub fn backend_last_error() -> String {",
        '  "tycho_rhi backend skeleton"',
        "}",
        "",
    ]
    for signature in signatures:
        match = SIGNATURE_RE.match(signature)
        if not match:
            continue
        name, raw_params, ret = match.groups()
        params = split_top_level(raw_params)
        named = ", ".join(f"_{index} : {param}" for index, param in enumerate(params))
        zero = ZERO_VALUES.get(ret)
        body = zero if zero is not None else f'abort("tycho_rhi backend skeleton: {name} is not implemented")'
        lines.append(f"pub fn {name}({named}) -> {ret} {{")
        lines.append(f"  {body}")
        lines.append("}")
        lines.append("")
    return "\n".join(lines)


def self_check(generated: str) -> int:
    """Type-check the generated pkg.mbti in a throw-away module.

    The generated file references @types / @tycho_plat / @tycho_math, so the
    harness stubs each of them with `pub type X` declarations and runs
    `moon check` on the virtual package. Without this, a typo or an unmappable
    type only surfaces halfway through the M2 migration.
    """
    import shutil
    import subprocess
    import tempfile

    moon = shutil.which("moon") or str(Path.home() / ".moon" / "bin" / "moon")
    if not Path(moon).exists():
        print("error: `moon` not found; cannot self-check", file=sys.stderr)
        return 2

    def stub(prefix: str) -> list[str]:
        names = sorted({m.split(".", 1)[1] for m in re.findall(rf"@{prefix}\.[A-Za-z0-9_]+", generated)})
        return [f"pub type {name}" for name in names]

    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        (root / "moon.mod").write_text('name = "test/rhib"\nversion = "0.1.0"\n', encoding="utf-8")
        layout = {
            "types": ("@types.", "types.mbt"),
            "platstub": ("@tycho_plat.", "plat.mbt"),
            "mathstub": ("@tycho_math.", "math.mbt"),
        }
        for directory, (prefix, filename) in layout.items():
            (root / directory).mkdir()
            (root / directory / "moon.pkg").write_text('pkgtype(kind: "library")\n', encoding="utf-8")
            (root / directory / filename).write_text("\n".join(stub(prefix.strip(".@"))) + "\n", encoding="utf-8")
        (root / "backend").mkdir()
        (root / "backend" / "moon.pkg").write_text(
            'import {\n  "test/rhib/types" @types,\n'
            '  "test/rhib/platstub" @tycho_plat,\n'
            '  "test/rhib/mathstub" @tycho_math,\n}\n\nvirtual(has_default: false)\n',
            encoding="utf-8",
        )
        (root / "backend" / "pkg.mbti").write_text(
            generated.replace('package "laplaceliu/tycho/rhi/backend"', 'package "test/rhib/backend"'),
            encoding="utf-8",
        )
        result = subprocess.run(
            [moon, "check", "--target", "native"],
            cwd=tmp,
            capture_output=True,
            text=True,
        )
        if result.returncode != 0:
            print(result.stdout, file=sys.stderr)
            print(result.stderr, file=sys.stderr)
            print("error: generated backend ABI does not type-check", file=sys.stderr)
            return 1
    print("self-check: generated backend ABI type-checks")
    return 0


def render_abi_router(mbti_text: str) -> str:
    """Emit a thin virtual-backend ABI shim delegating every entry point to `g_router`."""
    lines = [
        "// GENERATED by tools/gen-rhi-backend.py --abi-router-out — DO NOT EDIT.",
        "//",
        "// Thin virtual-package ABI shim. Every entry point forwards directly to the",
        "// target's `g_router : @driver.DriverRouter` defined in `router.mbt`.",
        "",
    ]
    for raw in mbti_text.splitlines():
        match = SIGNATURE_RE.match(raw.strip())
        if not match:
            continue
        name, raw_params, ret = match.groups()
        params = split_top_level(raw_params)
        named = ", ".join(f"a{i} : {p}" for i, p in enumerate(params))
        args = [f"a{i}" for i in range(len(params))]
        if name == "backend_last_error":
            target = "g_router.last_error()"
        elif name == "backend_render_pass_push_constants_mat4":
            target = (
                "g_router.command_buffer_push_constants_mat4("
                + ", ".join(args + ["(0 : Int32)"])
                + ")"
            )
        elif name.startswith("backend_render_pass_"):
            method = "command_buffer_" + name[len("backend_render_pass_") :]
            target = f"g_router.{method}({', '.join(args)})"
        elif name.startswith("backend_compute_pass_"):
            method = "command_buffer_" + name[len("backend_compute_pass_") :]
            target = f"g_router.{method}({', '.join(args)})"
        elif name.startswith("backend_"):
            method = name[len("backend_") :]
            target = f"g_router.{method}({', '.join(args)})"
        else:
            continue
        lines.append("///|")
        lines.append(f"pub fn {name}({named}) -> {ret} {{")
        lines.append(f"  {target}")
        lines.append("}")
        lines.append("")
    return "\n".join(lines)


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--interface", default=str(DEFAULT_INTERFACE))
    parser.add_argument("--out", help="write the generated pkg.mbti here")
    parser.add_argument("--report", help="write the coverage report here")
    parser.add_argument("--check", metavar="PATH", help="fail if PATH differs from the generated file")
    parser.add_argument("--self-check", action="store_true", help="type-check the generated mbti in a temp module")
    parser.add_argument("--stub-out", help="write a skeleton implementation of the ABI here")
    parser.add_argument("--core-out", help="write the core forwarding methods here")
    parser.add_argument(
        "--abi-from-mbti",
        default=str(ROOT / "tycho" / "rhi" / "backend" / "pkg.mbti"),
        help="source pkg.mbti for --abi-router-out",
    )
    parser.add_argument(
        "--abi-router-out",
        action="append",
        default=[],
        help="write a thin DriverRouter ABI shim here (may be passed multiple times)",
    )
    args = parser.parse_args(argv[1:])

    if args.abi_router_out:
        mbti_path = Path(args.abi_from_mbti)
        if not mbti_path.is_file():
            print(f"error: {mbti_path} not found", file=sys.stderr)
            return 2
        rendered = render_abi_router(mbti_path.read_text(encoding="utf-8"))
        for dest in args.abi_router_out:
            Path(dest).write_text(rendered, encoding="utf-8")
            print(f"wrote {dest}")
        if not (args.out or args.report or args.check or args.self_check or args.stub_out or args.core_out):
            return 0

    interface = Path(args.interface)
    if not interface.is_file():
        print(f"error: {interface} not found", file=sys.stderr)
        return 2

    report, generated = generate(interface)

    if args.out:
        Path(args.out).write_text(generated, encoding="utf-8")
        print(f"wrote {args.out}")
    if args.report:
        Path(args.report).write_text(render_report(report), encoding="utf-8")
        print(f"wrote {args.report}")
    if args.stub_out:
        all_signatures = [signature for _, signatures in report.mapped for signature in signatures]
        Path(args.stub_out).write_text(render_stub(all_signatures), encoding="utf-8")
        print(f"wrote {args.stub_out}")
    if args.core_out:
        core, core_skipped = render_core(report)
        Path(args.core_out).write_text(core, encoding="utf-8")
        print(
            f"wrote {args.core_out} "
            f"({len(report.mapped) - len(core_skipped)} methods, {len(core_skipped)} skipped)"
        )
    if args.check:
        existing = Path(args.check)
        if not existing.is_file():
            print(f"error: {existing} does not exist", file=sys.stderr)
            return 1
        if existing.read_text(encoding="utf-8") != generated:
            print(f"error: {existing} is out of date; rerun with --out {existing}", file=sys.stderr)
            return 1
        print(f"{existing} is up to date")

    if not (args.out or args.report or args.check or args.self_check):
        sys.stdout.write(generated)

    print(
        f"methods={report.total_methods} mapped={len(report.mapped)} "
        f"core_only={len(report.core_only)} skipped={len(report.skipped)}",
        file=sys.stderr,
    )
    if args.self_check:
        return self_check(generated)
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
