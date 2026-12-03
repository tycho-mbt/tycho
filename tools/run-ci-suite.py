#!/usr/bin/env python3
"""Cross-platform Tycho example test runner for CI (Linux, Windows, macOS).

Runs built MoonBit example binaries (.exe on all native targets) and enforces
strict PASS / SKIP / FAIL / non-vacuous-coverage rules. Supports both 2-level
native-only examples (`examples/<cat>/<name>`) and 3-level cross-target native
entry points (`examples/<cat>/<name>/native`), plus `--backend` selection.
"""

from __future__ import annotations

import argparse
import os
import pathlib
import re
import subprocess
import sys

RHI_EXAMPLES = [
    "rhi/triangle/native",
    "rhi/uniform/native",
    "rhi/vertex/native",
    "rhi/texture/native",
    "rhi/depth/native",
    "rhi/push-constant/native",
    "rhi/msaa-offscreen/native",
    "rhi/2d-vertices/native",
    "rhi/window/native",
    "rhi/sampler/native",
    "rhi/compute/native",
    "rhi/3d-cube/native",
    "rhi/reflection-mipmaps",
    "rhi/compute-storage-image",
    "rhi/mrt-postprocess",
    "rhi/hardening",
    "rhi/pipeline-instancing",
    "rhi/textures-samplers",
    "rhi/indirect-bindless",
    "rhi/mesh",
    "rhi/shadow-hdr",
    "rhi/pbr-showcase",
    "rhi/bench",
    "rhi/rayquery-stencil",
    "rhi/2d-sdf-batch",
    "2d/showcase/native",
    "2d/svg-icons/native",
    "2d/path-effects/native",
    "2d/pathops-torture/native",
    "2d/aa-probe",
    "ui/gallery/native",
]

DX12_RHI_EXAMPLES = [
    "rhi/triangle/native",
    "rhi/uniform/native",
    "rhi/vertex/native",
    "rhi/texture/native",
    "rhi/depth/native",
    "rhi/push-constant/native",
    "rhi/msaa-offscreen/native",
    "rhi/2d-vertices/native",
    "rhi/window/native",
    "rhi/sampler/native",
    "rhi/compute/native",
    "rhi/3d-cube/native",
    "2d/svg-icons/native",
    "2d/showcase/native",
    "2d/path-effects/native",
    "2d/pathops-torture/native",
    "ui/touch-controls/native",
    "ui/gallery/native",
    "3d/hello/native",
    "3d/textures/native",
    "3d/msaa/native",
    "3d/hdr-ibl/native",
    "3d/shadow-atlas/native",
    "3d/ssao/native",
    "3d/taa/native",
    "3d/skinning/native",
    "3d/morph/native",
    "3d/clearcoat/native",
    "3d/transmission/native",
    "3d/transparency/native",
    "3d/gpu-driven/native",
    "3d/ray-shadow/native",
    "3d/custom-shader/native",
    "3d/debug-lines/native",
    "3d/point-shadow/native",
    "3d/brdf-fallback/native",
    "3d/showcase/native",
]

METAL_RHI_EXAMPLES = [
    "metal/smoke",
    *DX12_RHI_EXAMPLES,
]

WEBGPU_RHI_EXAMPLES = [
    "webgpu/smoke",
    *DX12_RHI_EXAMPLES,
]

WORD_FAIL = re.compile(r"\bFAIL\b")
WORD_SKIP = re.compile(r"\bSKIP\b")
VACUOUS_OK = re.compile(r"OK — 0 |commands=0 ")

# Only link on Windows (same list as tools/build.py): these examples call
# Vulkan accessors that `vulkan/structs_stub.c` emits only when
# VK_USE_PLATFORM_WIN32_KHR is defined, which happens on Windows and nowhere
# else. On other platforms build.py does not produce their binaries, so they
# are skipped rather than counted as MISSING failures.
WIN32_ONLY = (
    "vulkan/win32-interop",
    "dx12/vulkan-interop",
)


def discover_examples(root: pathlib.Path, mode: str) -> list[str]:
    if mode == "rhi":
        return [
            name
            for name in RHI_EXAMPLES
            if (root / "examples" / name / "moon.pkg").is_file()
        ]
    if mode == "dx12":
        return [
            name
            for name in DX12_RHI_EXAMPLES
            if (root / "examples" / name / "moon.pkg").is_file()
        ]
    if mode == "metal":
        return [
            name
            for name in METAL_RHI_EXAMPLES
            if (root / "examples" / name / "moon.pkg").is_file()
        ]
    if mode == "webgpu":
        return [
            name
            for name in WEBGPU_RHI_EXAMPLES
            if (root / "examples" / name / "moon.pkg").is_file()
        ]
    names = []
    ex_root = root / "examples"
    for pkg in sorted(ex_root.rglob("moon.pkg")):
        text = pkg.read_text(encoding="utf-8")
        if 'pkgtype(kind: "executable")' not in text:
            continue
        if 'supported_targets = "js"' in text:
            continue
        names.append(pkg.parent.relative_to(ex_root).as_posix())
    return names


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--build-dir",
        default="_build/native/debug/build/laplaceliu/tycho_examples",
    )
    parser.add_argument(
        "--mode",
        choices=("rhi", "dx12", "metal", "webgpu", "all"),
        default="rhi",
    )
    parser.add_argument("--backend", default="", help="Forward TYCHO_BACKEND=<name>")
    parser.add_argument("--skip", default="")
    parser.add_argument("--timeout", type=int, default=90)
    parser.add_argument("--require-pass", type=int, default=1)
    args = parser.parse_args()

    root = pathlib.Path(__file__).resolve().parent.parent
    build_dir = pathlib.Path(args.build_dir)
    if not build_dir.is_absolute():
        build_dir = root / build_dir
    if not build_dir.is_dir():
        print(f"ERROR: build dir not found: {build_dir}", file=sys.stderr)
        return 1

    skip_set = {s.strip() for s in args.skip.split(",") if s.strip()}
    examples = discover_examples(root, args.mode)

    env = os.environ.copy()
    if args.backend:
        env["TYCHO_BACKEND"] = args.backend

    passed = 0
    failed = 0
    skipped = 0
    links_on_windows = sys.platform == "win32"

    for name in examples:
        short = name[:-len("/native")] if name.endswith("/native") else name
        if name in skip_set or short in skip_set or short.rsplit("/", 1)[-1] in skip_set:
            print(f"  SKIP     {name} (--skip)")
            skipped += 1
            continue
        if not links_on_windows and (name in WIN32_ONLY or short in WIN32_ONLY):
            print(f"  SKIP     {name} (win32-only: links only on Windows)")
            skipped += 1
            continue
        exe = build_dir / name / f"{name.rsplit('/', 1)[-1]}.exe"
        if not exe.is_file():
            print(f"  MISSING  {name} ({exe})")
            failed += 1
            continue
        try:
            proc = subprocess.run(
                [str(exe)],
                cwd=str(root),
                env=env,
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                text=True,
                errors="replace",
                timeout=args.timeout,
            )
            rc = proc.returncode
            out = proc.stdout or ""
        except subprocess.TimeoutExpired as exc:
            rc = -1
            out = (exc.stdout or "") + f"\nTIMEOUT after {args.timeout}s"

        lines = [ln for ln in out.splitlines() if ln.strip()]
        tail = lines[-1] if lines else "(no output)"

        if rc != 0 or WORD_FAIL.search(out):
            print(f"  FAIL     {name} (rc={rc})")
            for ln in lines[-10:]:
                print(f"           {ln}")
            failed += 1
        elif WORD_SKIP.search(out):
            skip_lines = [ln for ln in lines if WORD_SKIP.search(ln)]
            summary = skip_lines[-1] if skip_lines else tail
            print(f"  SKIP     {name}  |  {summary}")
            skipped += 1
        elif VACUOUS_OK.search(out):
            print(f"  FAIL     {name} (empty coverage: OK with 0 commands)")
            for ln in lines[-10:]:
                print(f"           {ln}")
            failed += 1
        else:
            print(f"  OK       {name}  |  {tail}")
            passed += 1

    print(f"[summary] passed={passed} failed={failed} skipped={skipped}")
    if failed > 0:
        return 1
    if passed < args.require_pass:
        print(
            f"ERROR: passed={passed} < --require-pass={args.require_pass}",
            file=sys.stderr,
        )
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
