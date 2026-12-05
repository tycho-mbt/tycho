#!/usr/bin/env python3
"""AOT runtime-effect bundler for tycho_2d (M4, design doc 3.2).

Packages a user-written fragment shader into a 4-language `RuntimeShaderBundle`
committed as MoonBit source, so no shader compiler runs at runtime:

    GLSL -> glslangValidator (SPIR-V)
           -> naga (WGSL, bindings rewritten to the runtime plan)
           -> spirv-cross (MSL 2.4)
           -> spirv-cross (HLSL SM 6.0) -> dxc (DXIL)

User shader contract:

    #version 450
    // optional instance uniforms (std140, <= 1024 bytes, 16-byte multiple):
    layout(std140, binding = 4) uniform UBO { ... } ubo;
    // optional child textures (up to four combined samplers):
    layout(binding = 0) uniform sampler2D u_child0;
    ...
    // required entry point; returns a PREMULTIPLIED colour in the prim's
    // local coordinate space (v_uv0):
    vec4 tycho_main(vec2 frag_coord) { ... }

The tool wraps the source with the shared `filter_pass.vert` push block and
varyings, compiles it and emits a `.mbt` file with the bundle. The resulting
pipeline layout is: textures 0..3, uniform 4, push 5 (the FilterPC block the
shared vertex stage declares), samplers 6..9.

Usage:
    python3 tools/gen-runtime-effect.py <input.frag> <output.mbt> \
        [--name NAME] [--uniform-bytes N]
"""

import argparse
import importlib.util
import pathlib
import struct
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent


def find_tool(name: str, extra=()) -> str:
    import shutil

    p = shutil.which(name)
    if p:
        return p
    for c in extra:
        if pathlib.Path(c).exists():
            return c
    raise SystemExit(f"tool '{name}' not found on PATH")


def load_wgsl_gen():
    """Import tools/gen-wgsl-shaders.py for its rewrite / to_wgsl machinery."""
    path = ROOT / "tools" / "gen-wgsl-shaders.py"
    spec = importlib.util.spec_from_file_location("tycho_gen_wgsl", path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


RUNTIME_PLAN = {
    "textures": [0, 1, 2, 3],
    "samplers": [6, 7, 8, 9],
    "push": 5,
    "storage": [],
}

WRAPPER = """#version 450
// Generated preamble (tools/gen-runtime-effect.py). The push block matches
// the shared `filter_pass.vert` vertex stage; `v_uv0` carries the prim-local
// coordinate passed to `tycho_main`.
layout(push_constant) uniform FilterPC {{
  vec4 dst_rect;
  vec4 uv0;
  vec4 uv1;
  vec4 params;
  vec4 coeffs;
  vec4 misc;
}} pc;

layout(location = 0) in vec2 v_uv0;
layout(location = 1) in vec2 v_px;
layout(location = 0) out vec4 out_color;

{user_source}

void main() {{
  out_color = tycho_main(v_uv0);
}}
"""


def compile_spirv(glslang: str, glsl_src: str, workdir: pathlib.Path) -> pathlib.Path:
    src = workdir / "runtime_effect.frag"
    src.write_text(glsl_src, encoding="utf-8")
    spv = workdir / "runtime_effect.spv"
    res = subprocess.run(
        [glslang, "-V", "--target-env", "vulkan1.0", "-S", "frag", "-o", str(spv), str(src)],
        capture_output=True,
        text=True,
    )
    if res.returncode != 0:
        raise SystemExit(f"glslangValidator failed:\n{res.stdout}\n{res.stderr}")
    return spv


def compile_msl(spirv_cross: str, spv: pathlib.Path, workdir: pathlib.Path) -> str:
    out = workdir / "runtime_effect.msl"
    res = subprocess.run(
        [
            spirv_cross,
            str(spv),
            "--msl",
            "--msl-version",
            "20400",
            "--msl-decoration-binding",
            "--output",
            str(out),
        ],
        capture_output=True,
        text=True,
    )
    if res.returncode != 0:
        raise SystemExit(f"spirv-cross --msl failed:\n{res.stdout}\n{res.stderr}")
    return out.read_text(encoding="utf-8")


def patch_hlsl_push(hlsl: str) -> str:
    """Pin the push-constant cbuffer to register(b15, space0), matching the
    convention every DX12 pipeline in tycho uses. spirv-cross emits the
    push_constant block as `cbuffer <Name>` WITHOUT a register clause; other
    cbuffers (the UBO) already carry theirs."""
    import re

    return re.sub(r"^(cbuffer\s+\w+)\s*$", r"\1 : register(b15, space0)", hlsl, flags=re.M)


def compile_dxil(spirv_cross: str, dxc: str, spv: pathlib.Path, workdir: pathlib.Path) -> list:
    hlsl_path = workdir / "runtime_effect.hlsl"
    res = subprocess.run(
        [spirv_cross, str(spv), "--hlsl", "--shader-model", "60", "--output", str(hlsl_path)],
        capture_output=True,
        text=True,
    )
    if res.returncode != 0:
        raise SystemExit(f"spirv-cross --hlsl failed:\n{res.stdout}\n{res.stderr}")
    hlsl = patch_hlsl_push(hlsl_path.read_text(encoding="utf-8"))
    hlsl_path.write_text(hlsl, encoding="utf-8")
    dxil_path = workdir / "runtime_effect.cso"
    res = subprocess.run(
        [dxc, "-T", "ps_6_0", "-E", "main", "-Fo", str(dxil_path), str(hlsl_path)],
        capture_output=True,
        text=True,
    )
    if res.returncode != 0:
        raise SystemExit(
            f"dxc failed:\n{res.stdout}\n{res.stderr}\n--- HLSL ---\n{hlsl}"
        )
    data = dxil_path.read_bytes()
    if len(data) % 4 != 0:
        data = data + b"\x00" * (4 - (len(data) % 4))
    return [w[0] for w in struct.iter_unpack("<I", data)]


def analyze_user_source(src: str) -> tuple:
    """Count child samplers (bindings 0..3). Uniform size comes from the CLI."""
    import re

    children = 0
    for m in re.finditer(r"uniform\s+sampler2D\s+\w+", src):
        children += 1
    return min(children, 4)


def moonbit_string(text: str) -> str:
    return '"' + text.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n") + '"'


def moonbit_words(words: list) -> str:
    lines = ["["]
    for i in range(0, len(words), 8):
        chunk = words[i : i + 8]
        lines.append("  " + ", ".join(f"(0x{w:08X} : UInt32)" for w in chunk) + ",")
    lines.append("]")
    return "\n".join(lines)


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("input", type=pathlib.Path)
    ap.add_argument("output", type=pathlib.Path)
    ap.add_argument("--name", default=None)
    ap.add_argument("--uniform-bytes", type=int, default=0)
    args = ap.parse_args()

    name = args.name or args.input.stem
    user_source = args.input.read_text(encoding="utf-8")
    if "tycho_main" not in user_source:
        raise SystemExit("the fragment shader must define `vec4 tycho_main(vec2 frag_coord)`")
    # The wrapper owns the #version directive; strip the user's preamble.
    lines = [
        ln
        for ln in user_source.splitlines()
        if not ln.strip().startswith("#version")
    ]
    user_source = "\n".join(lines).strip()
    child_slots = analyze_user_source(user_source)
    uniform_bytes = args.uniform_bytes
    if uniform_bytes < 0 or uniform_bytes > 1024 or uniform_bytes % 16 != 0:
        raise SystemExit("--uniform-bytes must be a 16-byte multiple <= 1024")

    glslang = find_tool("glslangValidator")
    naga = find_tool("naga")
    spirv_cross = find_tool("spirv-cross")
    dxc = find_tool("dxc", ["/tmp/dxc/bin/dxc"])

    gw = load_wgsl_gen()
    wrapped = WRAPPER.format(user_source=user_source)

    with tempfile.TemporaryDirectory() as td:
        workdir = pathlib.Path(td)
        # SPIR-V (also validates the GLSL).
        spv = compile_spirv(glslang, wrapped, workdir)
        spv_words = struct.iter_unpack("<I", spv.read_bytes())
        spv_list = [w[0] for w in spv_words]
        # WGSL through the shared rewrite machinery (push block -> binding 5,
        # combined samplers -> texture k / sampler 6+k).
        rewritten, _block, push_bytes = gw.rewrite(wrapped, RUNTIME_PLAN, "frag")
        wgsl = gw.to_wgsl(glslang, naga, rewritten, ".frag")
        if push_bytes != 96:
            raise SystemExit(f"unexpected push block size {push_bytes} (FilterPC must be 96 B)")
        # MSL / DXIL from the raw SPIR-V.
        msl = compile_msl(spirv_cross, spv, workdir)
        dxil = compile_dxil(spirv_cross, dxc, spv, workdir)

    layout = (
        "@rhi.BindingLayout::{\n"
        "  texture_base: 0,\n"
        "  sampler_base: 6,\n"
        "  storage_base: 0,\n"
        "  uniform_base: 4,\n"
        "  push: 5,\n"
        "}"
    )
    ident = name.replace("-", "_")
    out = f"""// Generated by tools/gen-runtime-effect.py from {args.input.name} — do not edit.
//
// Runtime-effect AOT bundle "{name}". Pipeline layout: child textures at
// bindings 0..3, UBO at 4, push (FilterPC) at 5, samplers 6..9. The fragment
// entry point is `tycho_main(vec2 frag_coord)` returning premultiplied RGBA
// in the prim's local space; the vertex stage is the shared filter_pass.vert.

///|
let {ident}_spv_frag : FixedArray[UInt32] = {moonbit_words(spv_list)}

///|
let {ident}_dxil_frag : FixedArray[UInt32] = {moonbit_words(dxil)}

///|
pub let {ident}_bundle : @t2d.RuntimeShaderBundle = {{
  name: "{name}",
  spv_frag: {ident}_spv_frag,
  wgsl_frag: {moonbit_string(wgsl)},
  msl_frag: {moonbit_string(msl)},
  dxil_frag: {ident}_dxil_frag,
  uniform_bytes: {uniform_bytes},
  child_texture_slots: {child_slots},
  binding_layout: {layout},
}}
"""
    args.output.write_text(out, encoding="utf-8")
    print(
        f"Generated {args.output} (effect '{name}', {child_slots} child slots, "
        f"{uniform_bytes} uniform bytes, {len(spv_list)} spv words)"
    )


if __name__ == "__main__":
    main()
