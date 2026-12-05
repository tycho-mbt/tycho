#!/usr/bin/env python3
"""Golden gates for the 2D/UI and 3D example families.

Merges what used to be `run-2d-gates.sh` and `run-3d-gates.sh`, which duplicated
the same driver probe / build / run-and-check loop:

* unit tests and the wasm-gc check for the math-side modules
* the static gates from `tools/check-gates.py`
* every example in the family, on every Vulkan ICD that is actually installed
* the 2D perf thresholds and the shaping corpus comparison
* an Xvfb window/IME smoke test (2D only)

Every example is a *library* (`<name>/scene.mbt`) plus one thin entry package per
target (`<name>/native`, `<name>/js`, `<name>/android`), so the same scene can be
built for the browser and for a phone. That means the runnable artifact of
`2d/perf` is `2d/perf/native/native.exe`, not `2d/perf/perf.exe`: the build
target is the entry package and the binary is named after the *last package
segment*. A handful of standalone tools (`rhi/pbr-showcase`, `shape-dump`) are
executables in their own directory and follow the same rule.
`entry_pkg()` / `exe_for()` encode that so a new example only has to be added to
the family tuple.

The GPU bits need a Linux machine with Vulkan ICDs; on other platforms the
driver matrix is simply empty and the gate reports that instead of failing.

Usage:
    python tools/run-gates.py           # both families
    python tools/run-gates.py 2d
    python tools/run-gates.py 3d
"""

from __future__ import annotations

import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from moonenv import ROOT, build_env, moon

EXAMPLES_ROOT = ROOT / "examples"
BUILD_DIR = ROOT / "_build/native/debug/build/laplaceliu/tycho_examples"

EXAMPLES_2D = (
    "2d/showcase",
    "ui/gallery",
    "2d/text-stress",
    "2d/perf",
    "2d/svg-icons",
    "2d/emoji",
    "2d/i18n-text",
    "2d/msdf",
    "2d/clip-stress",
    "2d/damage-rect",
    "2d/path-effects",
    "2d/pathops-torture",
    "2d/color-space",
    "2d/blend-modes",
    "2d/shaders-gallery",
    "2d/runtime-effect",
)

EXAMPLES_3D = (
    "3d/showcase",
    "3d/hello",
    "3d/transmission",
    "3d/ssao",
    "3d/taa",
    "3d/iridescence",
    "geometry/primitives",
    "3d/instances",
    "3d/textures",
    "3d/transparency",
    "3d/debug-lines",
    "3d/env-quality",
    "3d/msaa",
    "3d/gltf",
    "3d/gpu-driven",
    "general/3d-hud",
    "3d/hdr-ibl",
    "3d/brdf-fallback",
    "3d/shadow-atlas",
    "3d/animation",
    "3d/gltf-viewer",
    "3d/gltf-animation",
    "3d/skinning",
    "3d/lod",
    "3d/batch-lod-bvh",
    "3d/iridescence-lamp",
    "3d/clearcoat",
    "3d/morph",
    "3d/point-shadow",
    "3d/ray-shadow",
)

# ICD manifests probed under the conventional Linux locations.
ICD_CANDIDATES = (
    "/usr/share/vulkan/icd.d/{name}_icd.x86_64.json",
    "/usr/share/vulkan/icd.d/{name}_icd.json",
)


def find_icds() -> list[tuple[str, str]]:
    drivers = []
    for name in ("lvp", "nvidia"):
        for pattern in ICD_CANDIDATES:
            candidate = Path(pattern.format(name=name))
            if candidate.is_file():
                drivers.append((name, str(candidate)))
                break
    return drivers


def entry_pkg(name: str) -> str:
    """The package that produces `name`'s runnable binary.

    Almost every example is a library with a thin `<name>/native` entry so the
    same scene can also be built for js/android; a few standalone tools are
    executables themselves. Both cases put the binary under the package path.
    """
    if (EXAMPLES_ROOT / name / "native" / "moon.pkg").is_file():
        return f"{name}/native"
    return name


def exe_for(name: str) -> Path:
    entry = entry_pkg(name)
    return BUILD_DIR / entry / f"{entry.rsplit('/', 1)[-1]}.exe"


def run_example(
    exe: Path, icd: str | None = None, timeout: int = 300
) -> tuple[int, str]:
    env = build_env()
    if icd is not None:
        env["VK_DRIVER_FILES"] = icd
    else:
        env.pop("VK_DRIVER_FILES", None)
    try:
        proc = subprocess.run(
            [str(exe)],
            cwd=str(ROOT),
            env=env,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            errors="replace",
            timeout=timeout,
        )
        return proc.returncode, proc.stdout or ""
    except subprocess.TimeoutExpired as exc:
        return -1, (exc.stdout or "") + f"\nTIMEOUT after {timeout}s"


def gate_3d() -> bool:
    ok = True

    print("== unit tests ==")
    for module in ("geometry", "3d"):
        if moon("test", "--target", "native", cwd=ROOT / module).returncode != 0:
            ok = False

    print("\n== geometry wasm ==")
    if moon("check", "--target", "wasm-gc", ".", cwd=ROOT / "geometry").returncode != 0:
        ok = False

    print("\n== layering + examples purity ==")
    if subprocess.run(
        [sys.executable, str(ROOT / "tools/check-gates.py"), "3d-layering", "examples-pure"],
        cwd=str(ROOT),
    ).returncode != 0:
        ok = False

    print("\n== build examples ==")
    if moon(
        "build", "--target", "native",
        *[entry_pkg(e) for e in EXAMPLES_3D],
        entry_pkg("rhi/pbr-showcase"),
        cwd=ROOT / "examples",
    ).returncode != 0:
        return False

    drivers = find_icds()
    if not drivers:
        print("3D GATE: no Vulkan ICDs found; unit tests only")
        return ok

    for name, icd in drivers:
        print(f"\n== driver: {name} ==")
        for example in EXAMPLES_3D:
            exe = exe_for(example)
            if not exe.is_file():
                print(f"3D GATE FAILED: {example} was not built ({exe})", file=sys.stderr)
                ok = False
                continue
            _rc, out = run_example(exe, icd)
            for line in out.splitlines()[-2:]:
                print(line)
            if "validation=0" not in out:
                print(
                    f"3D GATE FAILED: {example} on {name} reported validation errors",
                    file=sys.stderr,
                )
                ok = False
            elif "] OK" not in out:
                print(
                    f"3D GATE FAILED: {example} on {name} did not report OK",
                    file=sys.stderr,
                )
                ok = False
            elif "LEAK" in out:
                print(
                    f"3D GATE FAILED: {example} on {name} reported an allocator leak",
                    file=sys.stderr,
                )
                ok = False

        print(f"== driver: {name} raw RHI regression (49) ==")
        regression = exe_for("rhi/pbr-showcase")
        if not regression.is_file():
            print("3D GATE FAILED: rhi/pbr-showcase was not built", file=sys.stderr)
            ok = False
            continue
        _rc, out = run_example(regression, icd)
        for line in out.splitlines()[-1:]:
            print(line)
        if "] OK" not in out or "0 validation errors" not in out:
            print(f"3D GATE FAILED: 49 regression on {name}", file=sys.stderr)
            ok = False

    if ok:
        print(
            f"3D GATE OK: {len(drivers)} driver(s), {len(EXAMPLES_3D)} examples, "
            "unit tests green"
        )
    return ok


def perf_value(payload: str, key: str) -> int | None:
    match = re.search(r'"%s"\s*:\s*(\d+)' % re.escape(key), payload)
    return int(match.group(1)) if match else None


def xvfb_smoke() -> bool:
    if shutil.which("xvfb-run") is None:
        print("note: xvfb-run not found, skipping the window/IME smoke test")
        return True

    ok = True
    for example in ("2d/showcase", "2d/i18n-text"):
        exe = exe_for(example)
        if not exe.is_file():
            print(f"2D GATE FAILED: {example} was not built", file=sys.stderr)
            ok = False
            continue
        with tempfile.TemporaryDirectory() as tmp:
            log_path = Path(tmp) / "smoke.log"
            with open(log_path, "wb") as log:
                try:
                    subprocess.run(
                        [
                            "xvfb-run", "-a", "-s", "-screen 0 1280x800x24",
                            str(exe), "--window",
                        ],
                        cwd=str(ROOT),
                        env=build_env(),
                        stdout=log,
                        stderr=subprocess.STDOUT,
                        timeout=12,
                        check=False,
                    )
                except subprocess.TimeoutExpired:
                    # A windowed example runs until it is killed, which is exactly
                    # what the shell version's `timeout 12 ... || true` tolerated.
                    pass
            content = log_path.read_text(encoding="utf-8", errors="replace")
        if "VALIDATION ERROR" in content:
            print(
                f"2D GATE FAILED: {example} validation error under Xvfb",
                file=sys.stderr,
            )
            sys.stderr.write(content)
            ok = False
    return ok


def gate_2d() -> bool:
    ok = True

    # The 2D renderer is cross-target: the library has to type-check for the
    # browser as well as native, and its unit tests are the only place the
    # DisplayList encoder / R-Tree / clip stack are exercised without a GPU.
    print("== unit tests ==")
    for module in ("2d", "ui"):
        if moon("test", module, "--target", "native", cwd=ROOT).returncode != 0:
            ok = False

    print("\n== 2d/ui js check ==")
    if moon("check", "2d", "ui", "--target", "js", cwd=ROOT).returncode != 0:
        ok = False

    print("\n== build examples ==")
    if moon(
        "build", "--target", "native",
        *[entry_pkg(e) for e in EXAMPLES_2D],
        cwd=ROOT / "examples",
    ).returncode != 0:
        return False

    for example in EXAMPLES_2D:
        exe = exe_for(example)
        if not exe.is_file():
            print(f"2D GATE FAILED: {example} was not built ({exe})", file=sys.stderr)
            ok = False
            continue
        _rc, out = run_example(exe)
        print(out)
        if "] OK" not in out:
            print(f"2D GATE FAILED: {example}", file=sys.stderr)
            ok = False

    # Perf harness thresholds: draws must stay well below the primitive count
    # (the scheduler batches them), path passes stay bounded, and something has
    # to have been uploaded. `path_passes` was 30 before the EntityPass graph
    # started sharing MSAA targets; 10 is what non-overlapping path batching
    # reaches on this scene, and it cannot go much lower without letting
    # overlapping paths share a pass, which `2d/svg-icons` asserts against.
    _rc, perf_out = run_example(exe_for("2d/perf"))
    payload = ""
    for line in perf_out.splitlines():
        if line.startswith("{"):
            payload = line
            break
    draws = perf_value(payload, "draws")
    passes = perf_value(payload, "path_passes")
    prims = perf_value(payload, "prims")
    uploads = perf_value(payload, "uploads")
    if None in (draws, passes, prims, uploads):
        print(f"2D GATE FAILED: could not parse perf JSON: {payload}", file=sys.stderr)
        return False
    if draws >= prims:
        print(f"2D GATE FAILED: draws={draws} prims={prims}", file=sys.stderr)
        ok = False
    if draws * 20 > prims:
        print(
            f"2D GATE FAILED: draws/prims={draws}/{prims} exceeds the 0.05 budget",
            file=sys.stderr,
        )
        ok = False
    if passes > 32:
        print(f"2D GATE FAILED: path_passes={passes}", file=sys.stderr)
        ok = False
    if uploads <= 0:
        print(f"2D GATE FAILED: uploads={uploads}", file=sys.stderr)
        ok = False

    print("== shaping corpus vs HarfBuzz ==")
    if moon("build", "--target", "native", "shape-dump", cwd=ROOT / "examples").returncode != 0:
        ok = False
    else:
        shape_dump = exe_for("shape-dump")
        if subprocess.run(
            [
                sys.executable, str(ROOT / "tools/shape-corpus.py"),
                str(shape_dump), "--extended",
            ],
            cwd=str(ROOT),
            env=build_env(),
        ).returncode != 0:
            ok = False

    print("\n== window/IME smoke (Xvfb) ==")
    if not xvfb_smoke():
        ok = False

    if ok:
        print(
            f"2D GATE OK: prims={prims} draws={draws} passes={passes} uploads={uploads}"
        )
    return ok


FAMILIES = {"2d": gate_2d, "3d": gate_3d}


def main(argv: list[str]) -> int:
    sys.stdout.reconfigure(line_buffering=True)
    if len(argv) > 1 and argv[1] in ("-h", "--help"):
        print(__doc__.strip())
        return 0
    names = argv[1:] or list(FAMILIES)
    unknown = [n for n in names if n not in FAMILIES]
    if unknown:
        print(f"unknown family: {', '.join(unknown)}", file=sys.stderr)
        print(f"available: {', '.join(FAMILIES)}", file=sys.stderr)
        return 2

    failed = []
    for name in names:
        if not FAMILIES[name]():
            failed.append(name)
    if failed:
        print(f"gates failed: {', '.join(failed)}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
