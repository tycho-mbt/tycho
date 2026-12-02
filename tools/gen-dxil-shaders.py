#!/usr/bin/env python3
"""Compile GLSL shaders into embedded MoonBit FixedArray[UInt32] DXIL constants.

Pipeline: GLSL -> glslangValidator (SPIR-V) -> spirv-cross (HLSL SM 6.0/6.5) -> dxc (DXIL).

Push-constant cbuffers (emitted by spirv-cross without a register qualifier) are
pinned to `register(b15, space0)` to match the Tycho DX12 root-signature convention.

Neither spirv-cross nor dxc is a runtime/build dependency: generated `.mbt` files
are committed alongside `shaders_spv.mbt`.
"""

from __future__ import annotations

import os
import pathlib
import re
import shutil
import struct
import subprocess
import sys
import tempfile


def find_tool(name: str, extra_paths: list[str] = ()) -> str:
    env_key = name.upper().replace("-", "_")
    env_val = os.environ.get(env_key)
    if env_val and pathlib.Path(env_val).is_file():
        return env_val
    found = shutil.which(name)
    if found:
        return found
    for cand in extra_paths:
        if pathlib.Path(cand).is_file():
            return cand
    sdk = os.environ.get("VULKAN_SDK")
    if sdk:
        cand = pathlib.Path(sdk) / "bin" / name
        if cand.is_file():
            return str(cand)
    raise FileNotFoundError(f"{name} not found in PATH")


# Extra DXIL variants: (defines, identifier, shader_model) keyed by source file name.
VARIANTS: dict[str, list[tuple[tuple[str, ...], str | None, str]]] = {
    "pbr.frag": [
        ((), None, "60"),
        (("-DTYCHO_NO_BINDLESS",), "dxil_pbr_frag_nobindless", "60"),
        (("-DTYCHO_RAY_SHADOW",), "dxil_pbr_frag_rt", "65"),
        (("-DTYCHO_TRANSMISSION",), "dxil_pbr_frag_transmission", "60"),
        (
            ("-DTYCHO_TRANSMISSION", "-DTYCHO_NO_BINDLESS"),
            "dxil_pbr_frag_transmission_nobindless",
            "60",
        ),
    ],
}

PUSH_CBUFFER_RE = re.compile(r"^(cbuffer\s+\w+)\s*$", re.M)
INST_SEMANTIC_RE = re.compile(r":\s*SV_InstanceID\s*;")
BASE_INST_ADD_RE = re.compile(r"\s*\+\s*(?:uint\()?SPIRV_Cross_BaseInstance\)?")


def stage_prefix(suffix: str) -> str:
    if suffix == ".vert":
        return "vs"
    if suffix == ".frag":
        return "ps"
    if suffix == ".comp":
        return "cs"
    raise ValueError(f"Unsupported shader suffix: {suffix}")


def hlsl_profile(suffix: str, sm: str) -> str:
    return f"{stage_prefix(suffix)}_{sm[0]}_{sm[1]}"


def patch_hlsl(hlsl: str, suffix: str = "") -> str:
    # spirv-cross emits GLSL `layout(push_constant)` blocks as `cbuffer <Name>`
    # without a `: register(...)` clause. Pin them to b15, space0 so they match
    # Tycho's DX12 root-constant convention.
    hlsl = PUSH_CBUFFER_RE.sub(r"\1 : register(b15, space0)", hlsl)
    # D3D12's SV_InstanceID does not include StartInstanceLocation even inside
    # ExecuteIndirect (where root constants cannot vary per-draw). Route
    # gl_InstanceIndex through a per-instance TYCHO_INSTID vertex input stream
    # backed by an identity {0,1,2,...} buffer at input slot 7 so every direct
    # and indirect draw matches Vulkan's gl_InstanceIndex semantics exactly.
    if suffix == ".vert" and "SV_InstanceID" in hlsl:
        hlsl = INST_SEMANTIC_RE.sub(": TYCHO_INSTID;", hlsl)
        hlsl = BASE_INST_ADD_RE.sub("", hlsl)
    return hlsl


def compile_glsl_to_dxil(
    glslang: str,
    spirv_cross: str,
    dxc: str,
    source_text: str,
    suffix: str,
    defines: tuple[str, ...] = (),
    sm: str = "60",
    label: str = "shader",
) -> list[int]:
    with tempfile.TemporaryDirectory() as tmp:
        t = pathlib.Path(tmp)
        src_path = t / f"shader{suffix}"
        spv_path = t / "shader.spv"
        hlsl_path = t / "shader.hlsl"
        dxil_path = t / "shader.dxil"
        src_path.write_text(source_text, encoding="utf-8")

        env = "vulkan1.2" if ("-DTYCHO_RAY_SHADOW" in defines or sm == "65") else "vulkan1.0"
        res = subprocess.run(
            [glslang, "-V", "--target-env", env, *defines, str(src_path), "-o", str(spv_path)],
            capture_output=True,
            text=True,
        )
        if res.returncode != 0:
            raise RuntimeError(f"glslangValidator failed for {label}:\n{res.stdout}\n{res.stderr}")

        sc_args = [
            spirv_cross,
            str(spv_path),
            "--hlsl",
            "--shader-model",
            sm,
            "--output",
            str(hlsl_path),
        ]
        if suffix == ".vert":
            sc_args.extend(
                [
                    "--hlsl-support-nonzero-basevertex-baseinstance",
                    "--hlsl-basevertex-baseinstance-binding",
                    "14",
                    "0",
                ]
            )
        res = subprocess.run(sc_args, capture_output=True, text=True)
        if res.returncode != 0:
            raise RuntimeError(f"spirv-cross failed for {label}:\n{res.stdout}\n{res.stderr}")

        hlsl = patch_hlsl(hlsl_path.read_text(encoding="utf-8"), suffix)
        hlsl_path.write_text(hlsl, encoding="utf-8")

        profile = hlsl_profile(suffix, sm)
        res = subprocess.run(
            [dxc, "-T", profile, "-E", "main", "-Fo", str(dxil_path), str(hlsl_path)],
            capture_output=True,
            text=True,
        )
        if res.returncode != 0:
            raise RuntimeError(
                f"dxc ({profile}) failed for {label}:\n{res.stdout}\n{res.stderr}\n--- HLSL ---\n{hlsl}"
            )
        data = dxil_path.read_bytes()

    if len(data) % 4 != 0:
        data = data + b"\x00" * (4 - (len(data) % 4))
    return [w[0] for w in struct.iter_unpack("<I", data)]


def sanitize_ident(filename: str) -> str:
    return "dxil_" + filename.replace(".", "_").replace("-", "_").lower()


def format_mbt_array(ident: str, words: list[int], pub: bool = False) -> list[str]:
    vis = "pub " if pub else ""
    lines = ["///|", f"{vis}let {ident} : FixedArray[UInt32] = ["]
    for i in range(0, len(words), 8):
        chunk = words[i : i + 8]
        formatted = ", ".join(f"(0x{w:08X} : UInt32)" for w in chunk)
        lines.append(f"  {formatted},")
    lines.append("]")
    lines.append("")
    return lines


def generate_dir(src_dir: pathlib.Path, out_file: pathlib.Path) -> None:
    glslang = find_tool("glslangValidator")
    spirv_cross = find_tool("spirv-cross")
    dxc = find_tool("dxc", ["/tmp/dxc/bin/dxc"])

    sources = sorted(
        p for p in src_dir.iterdir() if p.is_file() and p.suffix in (".vert", ".frag", ".comp")
    )
    lines = [
        "// Generated by tools/gen-dxil-shaders.py — DO NOT EDIT.",
        "// Embedded DirectX 12 DXIL bytecode arrays (zero runtime dxc dependency).",
        "",
    ]
    count = 0
    for src in sources:
        src_text = src.read_text(encoding="utf-8")
        for defines, override, sm in VARIANTS.get(src.name, [((), None, "60")]):
            ident = override or sanitize_ident(src.name)
            words = compile_glsl_to_dxil(
                glslang, spirv_cross, dxc, src_text, src.suffix, defines=defines, sm=sm, label=f"{src.name} ({ident})"
            )
            lines.extend(format_mbt_array(ident, words))
            count += 1
    out_file.write_text("\n".join(lines), encoding="utf-8")
    print(f"Generated {out_file} ({count} DXIL shaders)")


def compile_spv_to_dxil(
    spirv_cross: str,
    dxc: str,
    spv_words: list[int],
    suffix: str,
    sm: str = "60",
    label: str = "shader",
) -> list[int]:
    with tempfile.TemporaryDirectory() as tmp:
        t = pathlib.Path(tmp)
        spv_path = t / "shader.spv"
        hlsl_path = t / "shader.hlsl"
        dxil_path = t / "shader.dxil"
        spv_path.write_bytes(struct.pack(f"<{len(spv_words)}I", *spv_words))

        sc_args = [
            spirv_cross,
            str(spv_path),
            "--hlsl",
            "--shader-model",
            sm,
            "--output",
            str(hlsl_path),
        ]
        if suffix == ".vert":
            sc_args.extend(
                [
                    "--hlsl-support-nonzero-basevertex-baseinstance",
                    "--hlsl-basevertex-baseinstance-binding",
                    "14",
                    "0",
                ]
            )
        res = subprocess.run(sc_args, capture_output=True, text=True)
        if res.returncode != 0:
            raise RuntimeError(f"spirv-cross failed for {label}:\n{res.stdout}\n{res.stderr}")

        hlsl = patch_hlsl(hlsl_path.read_text(encoding="utf-8"), suffix)
        hlsl_path.write_text(hlsl, encoding="utf-8")

        profile = hlsl_profile(suffix, sm)
        res = subprocess.run(
            [dxc, "-T", profile, "-E", "main", "-Fo", str(dxil_path), str(hlsl_path)],
            capture_output=True,
            text=True,
        )
        if res.returncode != 0:
            raise RuntimeError(
                f"dxc ({profile}) failed for {label}:\n{res.stdout}\n{res.stderr}\n--- HLSL ---\n{hlsl}"
            )
        data = dxil_path.read_bytes()

    if len(data) % 4 != 0:
        data = data + b"\x00" * (4 - (len(data) % 4))
    return [w[0] for w in struct.iter_unpack("<I", data)]


def generate_examples_rhi(root: pathlib.Path, scenes: list[str]) -> None:
    spirv_cross = find_tool("spirv-cross")
    dxc = find_tool("dxc", ["/tmp/dxc/bin/dxc"])
    arr_re = re.compile(r"let\s+(spv_\w+)\s*:\s*FixedArray\[UInt32\]\s*=\s*\[([^\]]+)\]", re.S)

    for scene in scenes:
        scene_dir = root / "examples" / "rhi" / scene
        sh_path = scene_dir / "shaders.mbt"
        if not sh_path.is_file():
            continue
        txt = sh_path.read_text(encoding="utf-8")
        lines = [
            "// Generated by tools/gen-dxil-shaders.py — DO NOT EDIT.",
            "// Embedded DirectX 12 DXIL bytecode arrays (zero runtime dxc dependency).",
            "",
        ]
        count = 0
        for m in arr_re.finditer(txt):
            spv_name = m.group(1)
            words = [int(w, 16) for w in re.findall(r"0x[0-9A-Fa-f]+", m.group(2))]
            if not words:
                words = [int(w) for w in re.findall(r"\b(\d+)\s*:\s*UInt32", m.group(2))]
            if "vert" in spv_name:
                suffix = ".vert"
            elif "frag" in spv_name:
                suffix = ".frag"
            elif "comp" in spv_name:
                suffix = ".comp"
            else:
                continue
            dxil_name = "dxil_" + spv_name[4:]
            dxil_words = compile_spv_to_dxil(
                spirv_cross, dxc, words, suffix, sm="60", label=f"rhi/{scene}:{spv_name}"
            )
            lines.extend(format_mbt_array(dxil_name, dxil_words))
            count += 1
        out_path = scene_dir / "shaders_dxil.mbt"
        out_path.write_text("\n".join(lines), encoding="utf-8")
        print(f"Generated {out_path} ({count} DXIL shaders)")


if __name__ == "__main__":
    root = pathlib.Path(__file__).resolve().parent.parent
    if len(sys.argv) > 1 and sys.argv[1] == "--examples-rhi":
        scenes = sys.argv[2:] or [
            "triangle",
            "uniform",
            "vertex",
            "texture",
            "depth",
            "push-constant",
            "sampler",
            "compute",
            "2d-vertices",
            "3d-cube",
            "msaa-offscreen",
            "window",
        ]
        generate_examples_rhi(root, scenes)
    else:
        src_dir = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else root / "2d" / "shaders"
        out_file = pathlib.Path(sys.argv[2]) if len(sys.argv) > 2 else root / "2d" / "shaders_dxil.mbt"
        generate_dir(src_dir, out_file)
