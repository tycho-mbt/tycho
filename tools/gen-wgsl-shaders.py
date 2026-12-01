#!/usr/bin/env python3
"""Compile GLSL shaders into embedded WGSL sources for the WebGPU backend.

The Vulkan path (`gen-glsl-shaders.py`) embeds SPIR-V, which WebGPU does not
accept: the standard says WGSL. This script walks the same GLSL sources through
glslangValidator (GLSL -> SPIR-V) and naga (SPIR-V -> WGSL) and embeds the result.

Two things in Vulkan GLSL have no WGSL spelling, so they are rewritten at the
source level before compiling:

  * push constants. WGSL has none. The block becomes a `uniform` block at the
    binding `wgpu_backend.mbt` derives for push constants: one past the highest
    texture or sampler binding, so `bind_texture` and `push_constants_*` agree
    with the shader by construction.
  * combined `sampler2D`. WGSL keeps the texture and the sampler as separate
    bindings. Texture slot k keeps binding k and its sampler moves to
    `texture_slots + k`, which is the pairing `bind_texture` already assumes.

Running this needs glslangValidator (Vulkan SDK) and naga (cargo install
naga-cli). Neither is a build dependency: the output is committed.
"""

from __future__ import annotations

import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile

# Pipelines to convert: name -> (vert source, frag source, texture slots).
# Only pipelines whose GLSL uses uniforms, textures and push constants are
# listed; storage buffers are not expressible on the WebGPU backend yet.
PIPELINES = {
    "vertices": ("vertices.vert", "vertices.frag", 1),
    "blur": ("blur.vert", "blur.frag", 1),
    "path_cover": ("path_cover.vert", "path_cover.frag", 0),
}

# `path_stencil` is deliberately absent: its fragment shader has no push-constant
# block, and the rewrite below requires one in both stages. Converting it needs a
# plan that can leave a stage alone, which this generator cannot express yet.
#
# Per-pipeline binding plans, for shaders that already occupy binding numbers of
# their own. `plan_for` above is the global default and only fits a shader whose
# bindings start empty; `blur.frag` keeps a storage buffer at 1, so its sampler
# and push block have to go after it. Each plan is emitted into the generated
# .mbt as `wgsl_<name>_texture_base` / `_sampler_base` / `_push_binding`, which is
# what lets `PipelineDesc.layout` describe the shader instead of guessing.
PLANS = {
    "blur": {"textures": [0], "samplers": [2], "push": 3},
    "path_cover": {"textures": [], "samplers": [], "push": 0},
}

PUSH_BLOCK_RE = re.compile(
    r"layout\(push_constant\)\s+uniform\s+(\w+)\s*\{(?P<body>[^}]*)\}\s*(\w+)\s*;",
    re.S,
)
SAMPLER_DECL_RE = re.compile(
    r"layout\(set\s*=\s*(\d+),\s*binding\s*=\s*(\d+)\)\s*uniform\s+sampler2D\s+(\w+)\s*;"
)
VEC4_RE = re.compile(r"^\s*vec4\s+\w+\s*;", re.M)


def find_tool(name: str) -> str:
    found = shutil.which(name)
    if found:
        return found
    sdk = os.environ.get("VULKAN_SDK")
    if sdk:
        cand = pathlib.Path(sdk) / "bin" / name
        if cand.is_file():
            return str(cand)
    home = pathlib.Path.home()
    for p in sorted((home / "VulkanSDK").glob(f"*/x86_64/bin/{name}")):
        if p.is_file():
            return str(p)
    raise FileNotFoundError(f"{name} not found in PATH or VULKAN_SDK")


def plan_for(texture_slots: int) -> dict:
    """Binding numbers shared by both stages of one pipeline."""
    return {
        "textures": list(range(texture_slots)),
        "samplers": [texture_slots + i for i in range(texture_slots)],
        # Matches `wgpu_push_binding`: one past the last texture or sampler.
        "push": 2 * texture_slots,
    }


def rewrite(src: str, plan: dict, stage: str) -> tuple[str, str, int]:
    """Returns (rewritten source, push block name, push size in bytes)."""
    match = PUSH_BLOCK_RE.search(src)
    if not match:
        raise SystemExit("no push constant block found; every pipeline converted here has one")
    block_name = match.group(1)
    instance = match.group(3)
    body = match.group("body")
    push_bytes = 16 * len(VEC4_RE.findall(body))
    if push_bytes == 0:
        raise SystemExit(f"push block {block_name} has no vec4 fields; the size guess would be wrong")
    # Push constants become a uniform block the backend binds like any other. The
    # declaration stays in place: GLSL needs it before the first use.
    src = (
        src[: match.start()]
        + f"layout(set = 0, binding = {plan['push']}) uniform {block_name}Wgpu "
        + f"{{{body}}} {instance};\n"
        + src[match.end() :]
    )

    if stage == "frag":
        names = SAMPLER_DECL_RE.findall(src)
        for index, (set_no, _binding, name) in enumerate(names):
            if index >= len(plan["textures"]):
                raise SystemExit(f"{name}: more textures than the pipeline declares")
            decl = f"layout(set = 0, binding = {plan['textures'][index]}) uniform texture2D {name};"
            decl += (
                f"\nlayout(set = 0, binding = {plan['samplers'][index]}) "
                f"uniform sampler {name}_sampler;"
            )
            src = re.sub(
                r"layout\(set\s*=\s*%s,\s*binding\s*=\s*%s\)\s*uniform\s+sampler2D\s+%s\s*;"
                % (set_no, _binding, name),
                decl,
                src,
                count=1,
            )
            # WGSL has no combined sampler, so every sample call takes the pair.
            src = re.sub(
                r"\btexture\(\s*%s\s*," % name,
                f"texture(sampler2D({name}, {name}_sampler),",
                src,
            )
        remaining = SAMPLER_DECL_RE.search(src)
        if remaining:
            raise SystemExit(f"unrewritten combined sampler: {remaining.group(0)}")
    return src, block_name, push_bytes


def to_wgsl(glslang: str, naga: str, source: str, suffix: str) -> str:
    with tempfile.TemporaryDirectory() as tmp:
        src_path = pathlib.Path(tmp) / f"shader{suffix}"
        spv_path = pathlib.Path(tmp) / "shader.spv"
        wgsl_path = pathlib.Path(tmp) / "shader.wgsl"
        src_path.write_text(source, encoding="utf-8")
        # glslang prints the shader name on success; keep the tool quiet so only
        # the pipeline summary reaches the caller.
        result = subprocess.run(
            [glslang, "-V", "--target-env", "vulkan1.0", str(src_path), "-o", str(spv_path)],
            capture_output=True,
            text=True,
        )
        if result.returncode != 0:
            raise SystemExit(f"glslangValidator failed for {src_path.name}:\n{result.stdout}")
        result = subprocess.run([naga, str(spv_path), str(wgsl_path)], capture_output=True, text=True)
        if result.returncode != 0:
            raise SystemExit(f"naga failed for {src_path.name}:\n{result.stderr}")
        return wgsl_path.read_text(encoding="utf-8")


def moonbit_string(text: str) -> str:
    lines = text.replace("\r\n", "\n").split("\n")
    parts = [line.replace("\\", "\\\\").replace('"', '\\"') + "\\n" for line in lines if line]
    return " +\n  ".join('"%s"' % part for part in parts)


def main() -> None:
    glslang = find_tool("glslangValidator")
    naga = find_tool("naga")
    root = pathlib.Path(__file__).resolve().parent.parent
    src_dir = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else root / "2d" / "shaders"
    out_file = (
        pathlib.Path(sys.argv[2])
        if len(sys.argv) > 2
        else root / "2d" / "shaders_wgsl.mbt"
    )

    lines = [
        "// Generated by tools/gen-wgsl-shaders.py — DO NOT EDIT.",
        "// Embedded WGSL for the WebGPU backend, converted from the same GLSL the",
        "// Vulkan path uses. Push constants arrive as uniform blocks and combined",
        "// samplers as separate texture/sampler bindings.",
        "",
    ]
    for name, (vert_name, frag_name, texture_slots) in sorted(PIPELINES.items()):
        plan = PLANS.get(name) or plan_for(texture_slots)
        vert_src, block, push_bytes = rewrite(
            (src_dir / vert_name).read_text(encoding="utf-8"), plan, "vert"
        )
        frag_src, frag_block, frag_bytes = rewrite(
            (src_dir / frag_name).read_text(encoding="utf-8"), plan, "frag"
        )
        if (block, push_bytes) != (frag_block, frag_bytes):
            raise SystemExit(f"{name}: the vertex and fragment push blocks disagree")
        for stage, source, suffix in (("vert", vert_src, ".vert"), ("frag", frag_src, ".frag")):
            wgsl = to_wgsl(glslang, naga, source, suffix)
            lines.append("///|")
            lines.append(f"pub let wgsl_{name}_{stage} : String =")
            lines.append("  " + moonbit_string(wgsl))
            lines.append("")
        lines.append("///|")
        lines.append(f"pub let wgsl_{name}_texture_slots : Int = {texture_slots}")
        lines.append("")
        lines.append("///|")
        lines.append(f"pub let wgsl_{name}_push_bytes : Int = {push_bytes}")
        lines.append("")
        lines.append("///|")
        lines.append(f"pub let wgsl_{name}_texture_base : Int = {plan['textures'][0] if plan['textures'] else 0}")
        lines.append("")
        lines.append("///|")
        lines.append(f"pub let wgsl_{name}_sampler_base : Int = {plan['samplers'][0] if plan['samplers'] else 0}")
        lines.append("")
        lines.append("///|")
        lines.append(f"pub let wgsl_{name}_push_binding : Int = {plan['push']}")
        lines.append("")
        print(f"{name}: {push_bytes} B push block, {texture_slots} texture slot(s)")

    out_file.write_text("\n".join(lines), encoding="utf-8")
    print(f"Generated {out_file}")


if __name__ == "__main__":
    main()
