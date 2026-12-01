#!/usr/bin/env python3
"""Compile GLSL shaders into embedded WGSL sources for the WebGPU backend.

The Vulkan path (`gen-glsl-shaders.py`) embeds SPIR-V, which WebGPU does not
accept: the standard says WGSL. This script walks the same GLSL sources through
glslangValidator (GLSL -> SPIR-V) and naga (SPIR-V -> WGSL) and embeds the result.

Two things in Vulkan GLSL have no WGSL spelling, so they are rewritten at the
source level before compiling:

  * push constants. WGSL has none. The block becomes a `uniform` block at a
    binding the plan picks, and the backend reads the same number from
    `PipelineDesc.layout.push`, so `push_constants_*` and the shader agree by
    construction instead of by a formula both sides have to remember.
  * combined `sampler2D`. WGSL keeps the texture and the sampler as separate
    bindings, and WebGPU requires binding numbers to be unique inside a group,
    so the sampler cannot stay on the number the combined declaration used. It
    moves to its own panel; `PipelineDesc.layout.sampler_base` carries that
    number to `bind_texture`.

`PLANS` below is the per-pipeline half of this: binding numbers are a property of
the shader, not of the backend, so the generator records them and the renderer
copies them into the descriptor.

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
PIPELINES = {
    "vertices": ("vertices.vert", "vertices.frag", 1),
    "blur": ("blur.vert", "blur.frag", 1),
    "path_cover": ("path_cover.vert", "path_cover.frag", 0),
    "path_stencil": ("path_stencil.vert", "path_stencil.frag", 0),
    "prim2d": ("prim2d.vert", "prim2d.frag", 3),
}

# Per-pipeline binding plans, for shaders that already occupy binding numbers of
# their own. `plan_for` above is the global default and only fits a shader whose
# bindings start empty.
#
# Three things make the default wrong for most of these:
#
#   * storage buffers keep the exact binding their GLSL declares, and they sit
#     *before* the samplers, so the sampler and push panels have to start after
#     them (`storage_base` tells the backend where slot k lives);
#   * WGSL has no combined sampler, so every `sampler2D` becomes two bindings.
#     They cannot share the number the GLSL used -- WebGPU requires binding
#     numbers to be unique inside a group regardless of resource kind -- so the
#     samplers get a panel of their own;
#   * `path_stencil`'s fragment stage has no push block at all, which the push
#     rewrite has to tolerate instead of rejecting.
#
# Each plan is emitted into the generated .mbt as
# `wgsl_<name>_texture_base` / `_sampler_base` / `_storage_base` / `_push_binding`,
# which is what lets `PipelineDesc.layout` describe the shader instead of guessing.
PLANS = {
    # sampler2D @0, storage @1  ->  texture @0, sampler @2, push @3, storage @1
    "blur": {"textures": [0], "samplers": [2], "push": 3, "storage": [1], "sample_level0": True},
    "path_cover": {"textures": [], "samplers": [], "push": 0},
    # vert: push only. frag: no push, no resources.
    "path_stencil": {"textures": [], "samplers": [], "push": 0, "allow_missing_push": True},
    # storage @0 (PrimBuf) and @1 (GradBuf) stay put; the three atlases move to
    # 2/3/4, their samplers to 5/6/7, and the push block to 8.
    "prim2d": {
        "textures": [2, 3, 4],
        "samplers": [5, 6, 7],
        "push": 8,
        "storage": [0, 1],
        # Every one of prim2d's samples is guarded by per-instance state (is this
        # a glyph? a gradient? which atlas?), and WGSL forbids implicit-derivative
        # sampling in non-uniform control flow -- `textureSample` there is a
        # validation error, while the SPIR-V equivalent is legal Vulkan. The
        # atlases are single-mip, so level 0 is not an approximation: it is the
        # only level there is.
        "sample_level0": True,
    },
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
    """Returns (rewritten source, push block name, push size in bytes).

    A stage without a push block returns `("", 0)` when the plan allows it --
    `path_stencil`'s fragment shader writes only an output, so there is nothing
    to rewrite and nothing for the two stages to agree on.
    """
    match = PUSH_BLOCK_RE.search(src)
    if not match:
        if plan.get("allow_missing_push"):
            return rewrite_samplers(src, plan, stage), "", 0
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
    return rewrite_samplers(src, plan, stage), block_name, push_bytes


def rewrite_samplers(src: str, plan: dict, stage: str) -> str:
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
    return src


def pin_sample_level(wgsl: str) -> str:
    """Turn every implicit-LOD `textureSample` into `textureSampleLevel(..., 0.0)`.

    WGSL validates sample uniformity statically: a `textureSample` reached through
    a branch on non-uniform data (a per-instance varying) is rejected, even though
    the GLSL it came from is valid Vulkan. Naga converts the GLSL texture call into
    the implicit-LOD form unconditionally, so the only place to fix it is here.
    """
    out = []
    i = 0
    needle = "textureSample("
    while True:
        j = wgsl.find(needle, i)
        if j < 0:
            out.append(wgsl[i:])
            break
        # skip `textureSampleLevel` / `textureSampleGrad` / `textureSampleCompare`
        if wgsl.startswith("textureSampleLevel(", j) or wgsl.startswith("textureSampleGrad(", j):
            out.append(wgsl[i:j + len(needle)])
            i = j + len(needle)
            continue
        open_idx = j + len(needle) - 1
        depth = 0
        k = open_idx
        while k < len(wgsl):
            if wgsl[k] == "(":
                depth += 1
            elif wgsl[k] == ")":
                depth -= 1
                if depth == 0:
                    break
            k += 1
        out.append(wgsl[i:j])
        out.append("textureSampleLevel(" + wgsl[open_idx + 1:k] + ", 0.0")
        i = k
    return "".join(out)


def to_wgsl(glslang: str, naga: str, source: str, suffix: str) -> str:
    with tempfile.TemporaryDirectory() as tmp:
        src_path = pathlib.Path(tmp) / f"shader{suffix}"
        spv_path = pathlib.Path(tmp) / "shader.spv"
        wgsl_path = pathlib.Path(tmp) / "shader.wgsl"
        src_path.write_text(source, encoding="utf-8")
        # glslang prints the shader name on success; keep the tool quiet so only
        # the pipeline summary reaches the caller.
        result = subprocess.run(
            [
                glslang,
                "-V",
                "--target-env",
                "vulkan1.0",
                # Lets a shader keep a Vulkan-only fast path and provide the
                # uniform-control-flow form WebGPU requires; see `prim2d.frag`.
                "-DTYCHO_WGSL",
                str(src_path),
                "-o",
                str(spv_path),
            ],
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
        # The two stages must agree when both have a block. A stage that has none
        # (path_stencil's fragment) simply takes the other stage's size.
        if block and frag_block and (block, push_bytes) != (frag_block, frag_bytes):
            raise SystemExit(f"{name}: the vertex and fragment push blocks disagree")
        push_bytes = max(push_bytes, frag_bytes)
        storage = plan.get("storage", [])
        for stage, source, suffix in (("vert", vert_src, ".vert"), ("frag", frag_src, ".frag")):
            wgsl = to_wgsl(glslang, naga, source, suffix)
            if plan.get("sample_level0"):
                wgsl = pin_sample_level(wgsl)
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
        lines.append(f"pub let wgsl_{name}_storage_base : Int = {min(storage) if storage else 0}")
        lines.append("")
        lines.append("///|")
        lines.append(f"pub let wgsl_{name}_push_binding : Int = {plan['push']}")
        lines.append("")
        print(f"{name}: {push_bytes} B push block, {texture_slots} texture slot(s)")

    out_file.write_text("\n".join(lines), encoding="utf-8")
    print(f"Generated {out_file}")


if __name__ == "__main__":
    main()
