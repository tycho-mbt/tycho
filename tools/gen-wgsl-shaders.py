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
    "convex_aa": ("convex_aa.vert", "convex_aa.frag", 0),
    "curve_stencil": ("curve_stencil.vert", "curve_stencil.frag", 0),
    "prim2d": ("prim2d.vert", "prim2d.frag", 3),
    "prim2d_bindless": ("prim2d.vert", "prim2d_bindless.frag", 3),
    # M3 filter passes: all four share `filter_pass.vert` (24-float push).
    "advanced_blend": ("filter_pass.vert", "advanced_blend.frag", 2),
    "morphology": ("filter_pass.vert", "morphology.frag", 1),
    "blur_downsample": ("filter_pass.vert", "blur_downsample.frag", 1),
    "filter_arithmetic": ("filter_pass.vert", "filter_arithmetic.frag", 2),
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
    # Fast-Path A: same push block as `path_cover`, no resources in either stage.
    "convex_aa": {"textures": [], "samplers": [], "push": 0},
    # Fast-Path B: vert has the push block only, frag has neither push nor resources.
    "curve_stencil": {"textures": [], "samplers": [], "push": 0, "allow_missing_push": True},
    # storage @0 (PrimBuf), @1 (GradBuf) and @2 (CFMatBuf) stay put; the three
    # atlases move to 3/4/5, their samplers to 6/7/8, and the push block to 9.
    "prim2d": {
        "textures": [3, 4, 5],
        "samplers": [6, 7, 8],
        "push": 9,
        "storage": [0, 1, 2],
        # Every one of prim2d's samples is guarded by per-instance state (is this
        # a glyph? a gradient? which atlas?), and WGSL forbids implicit-derivative
        # sampling in non-uniform control flow -- `textureSample` there is a
        # validation error, while the SPIR-V equivalent is legal Vulkan. The
        # atlases are single-mip, so level 0 is not an approximation: it is the
        # only level there is.
        "sample_level0": True,
    },
    # Same group 0 layout as prim2d, plus @group(1) binding_array<texture_2d<f32>>
    # (@binding(0)) and binding_array<sampler> (@binding(1)) for wgpu-native.
    "prim2d_bindless": {
        "textures": [3, 4, 5],
        "samplers": [6, 7, 8],
        "push": 9,
        "storage": [0, 1, 2],
        "sample_level0": True,
    },
    # M3 filter passes. `filter_pass.vert` is push-only; the fragments differ:
    #   advanced_blend / filter_arithmetic: tex0 @0, tex1 @2, cmat SSBO @1,
    #     samplers 3/4, push 5.
    #   morphology / blur_downsample: tex0 @0 only, sampler 2, push 3.
    "advanced_blend": {
        "textures": [0, 2],
        "samplers": [3, 4],
        "push": 5,
        "storage": [1],
        "sample_level0": True,
    },
    "filter_arithmetic": {
        "textures": [0, 2],
        "samplers": [3, 4],
        "push": 5,
        "storage": [1],
        "sample_level0": True,
    },
    "morphology": {
        "textures": [0],
        "samplers": [2],
        "push": 3,
        "sample_level0": True,
    },
    "blur_downsample": {
        "textures": [0],
        "samplers": [2],
        "push": 3,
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
BINDLESS_SAMPLER_DECL_RE = re.compile(
    r"layout\(set\s*=\s*(\d+),\s*binding\s*=\s*(\d+)\)\s*uniform\s+sampler2D\s+(\w+)\s*\[\s*\]\s*;"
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
        # Rewrite unsized bindless sampler2D arrays (`set = 1, binding = 0`) into
        # paired texture2D[] (@binding(0)) + sampler[] (@binding(1)) arrays.
        bindless_names = BINDLESS_SAMPLER_DECL_RE.findall(src)
        for set_no, binding_no, name in bindless_names:
            b_tex = int(binding_no)
            b_samp = b_tex + 1
            decl = (
                f"layout(set = {set_no}, binding = {b_tex}) uniform texture2D {name}[];\n"
                f"layout(set = {set_no}, binding = {b_samp}) uniform sampler {name}_sampler[];"
            )
            src = re.sub(
                r"layout\(set\s*=\s*%s,\s*binding\s*=\s*%s\)\s*uniform\s+sampler2D\s+%s\s*\[\s*\]\s*;"
                % (set_no, binding_no, name),
                decl,
                src,
                count=1,
            )
            src = re.sub(
                r"\btexture\(\s*%s\[([^\]]+)\]\s*," % name,
                rf"texture(sampler2D({name}[\1], {name}_sampler[\1]),",
                src,
            )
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
        remaining = SAMPLER_DECL_RE.search(src) or BINDLESS_SAMPLER_DECL_RE.search(src)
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


def to_wgsl(
    glslang: str,
    naga: str,
    source: str,
    suffix: str,
    extra_defines: tuple[str, ...] = (),
) -> str:
    with tempfile.TemporaryDirectory() as tmp:
        src_path = pathlib.Path(tmp) / f"shader{suffix}"
        spv_path = pathlib.Path(tmp) / "shader.spv"
        wgsl_path = pathlib.Path(tmp) / "shader.wgsl"
        src_path.write_text(source, encoding="utf-8")
        # glslang prints the shader name on success; keep the tool quiet so only
        # the pipeline summary reaches the caller.
        cmd = [
            glslang,
            "-V",
            "--target-env",
            "vulkan1.0",
            # Lets a shader keep a Vulkan-only fast path and provide the
            # uniform-control-flow form WebGPU requires; see `prim2d.frag`.
            "-DTYCHO_WGSL",
            *extra_defines,
            str(src_path),
            "-o",
            str(spv_path),
        ]
        result = subprocess.run(cmd, capture_output=True, text=True)
        if result.returncode != 0:
            raise SystemExit(
                f"glslangValidator failed for {src_path.name}:\n{result.stdout}\n{result.stderr}"
            )
        result = subprocess.run([naga, str(spv_path), str(wgsl_path)], capture_output=True, text=True)
        if result.returncode != 0:
            raise SystemExit(f"naga failed for {src_path.name}:\n{result.stderr}")
        return wgsl_path.read_text(encoding="utf-8")


def validate_wgsl(naga: str, wgsl: str, label: str) -> None:
    with tempfile.TemporaryDirectory() as tmp:
        wgsl_path = pathlib.Path(tmp) / "check.wgsl"
        wgsl_path.write_text(wgsl, encoding="utf-8")
        res = subprocess.run([naga, str(wgsl_path)], capture_output=True, text=True)
        if res.returncode != 0:
            raise SystemExit(f"naga WGSL validation failed for {label}:\n{res.stderr}\n--- WGSL ---\n{wgsl}")


def moonbit_string(text: str) -> str:
    lines = text.replace("\r\n", "\n").split("\n")
    parts = [line.replace("\\", "\\\\").replace('"', '\\"') + "\\n" for line in lines if line]
    return " +\n  ".join('"%s"' % part for part in parts)


# ---------------------------------------------------------------------------
# 3D shader pipeline (`--3d` -> `3d/shaders_wgsl.mbt`)
#
# Binding convention shared with `3d/shader_choice.mbt` (`BindingLayout {
# texture_base: 0, sampler_base: 16, storage_base: 0, uniform_base: 0, push: 31 }`):
#   - UBOs / SSBOs:  keep original GLSL binding B (0..11)
#   - Textures:      keep original GLSL binding B (0..10)
#   - Samplers:      B + 16 (16..26)
#   - Push constants: @group(0) @binding(31)
#   - Bindless heap: @group(1) @binding(0) binding_array<texture_2d<f32>>,
#                    @group(1) @binding(1) binding_array<sampler>
# ---------------------------------------------------------------------------

SAMPLER_3D_RE = re.compile(
    r"layout\(\s*(?:set\s*=\s*(\d+)\s*,\s*)?binding\s*=\s*(\d+)\s*\)\s*uniform\s+"
    r"(sampler2DShadow|samplerCube|sampler2D)\s+(\w+)\s*;"
)
BINDLESS_3D_RE = re.compile(
    r"layout\(\s*set\s*=\s*(\d+)\s*,\s*binding\s*=\s*(\d+)\s*\)\s*uniform\s+sampler2D\s+(\w+)\s*\[\s*\]\s*;"
)
SHADER_3D_VARIANTS: dict[str, list[tuple[tuple[str, ...], str | None]]] = {
    "pbr.frag": [
        ((), None),
        (("-DTYCHO_NO_BINDLESS",), "wgsl_pbr_frag_nobindless"),
        # WebGPU core has no hardware ray queries; emit an empty placeholder.
        (("__SKIP__",), "wgsl_pbr_frag_rt"),
        (("-DTYCHO_TRANSMISSION",), "wgsl_pbr_frag_transmission"),
        (
            ("-DTYCHO_TRANSMISSION", "-DTYCHO_NO_BINDLESS"),
            "wgsl_pbr_frag_transmission_nobindless",
        ),
    ],
}


def rewrite_3d_glsl(src: str) -> tuple[str, list[str], list[str]]:
    """Rewrite a 3D GLSL shader for SPIR-V -> WGSL conversion.
    Returns (rewritten_glsl, depth_tex_names, shadow_tex_names)."""
    # 0. WGSL storage buffers support `read` and `read_write`, not `write`-only.
    src = re.sub(r"\bwriteonly\s+buffer\b", "buffer", src)
    # 1. Push constants -> @group(0) @binding(31).
    m = PUSH_BLOCK_RE.search(src)
    if m:
        block_name = m.group(1)
        body = m.group("body")
        instance = m.group(3)
        src = (
            src[: m.start()]
            + f"layout(set = 0, binding = 31) uniform {block_name}Wgpu {{{body}}} {instance};\n"
            + src[m.end() :]
        )

    # 2. Rewrite bindless sampler2D[] at set 1 -> texture2D[] @0 + sampler[] @1.
    for set_no, binding_no, name in BINDLESS_3D_RE.findall(src):
        b_tex = int(binding_no)
        b_samp = b_tex + 1
        decl = (
            f"layout(set = {set_no}, binding = {b_tex}) uniform texture2D {name}[];\n"
            f"layout(set = {set_no}, binding = {b_samp}) uniform sampler {name}_sampler[];"
        )
        src = re.sub(
            r"layout\(\s*set\s*=\s*%s\s*,\s*binding\s*=\s*%s\s*\)\s*uniform\s+sampler2D\s+%s\s*\[\s*\]\s*;"
            % (set_no, binding_no, name),
            decl,
            src,
            count=1,
        )
        src = re.sub(
            r"\btexture\(\s*%s\[([^\]]+)\]\s*," % name,
            rf"texture(sampler2D({name}[\1], {name}_sampler[\1]),",
            src,
        )

    # 3. Inline `sampler2DShadow smap` parameter in `sample_shadow_atlas` to use
    #    global `uShadow0` directly. SPIR-V erases `samplerShadow` on function
    #    parameters to plain `OpTypeSampler`, which breaks naga's depth-texture
    #    and comparison-sampler inference.
    shadow_params = re.findall(r"\bsampler2DShadow\s+(\w+)\b", src)
    declared_shadow = {name for _, _, kind, name in SAMPLER_3D_RE.findall(src) if kind == "sampler2DShadow"}
    for pname in sorted(set(shadow_params) - declared_shadow):
        src = re.sub(
            rf"\bsampler2DShadow\s+{re.escape(pname)}\s*,\s*",
            "",
            src,
        )
        src = re.sub(
            rf"\btexture\(\s*{re.escape(pname)}\s*,",
            "texture(sampler2DShadow(uShadow0, uShadow0_sampler),",
            src,
        )

    # 4. Rewrite combined set-0 samplers (`sampler2D`, `samplerCube`, `sampler2DShadow`)
    #    into texture @B and sampler @(B + 16).
    depth_tex_names: list[str] = []
    shadow_tex_names: list[str] = []
    for set_no, binding_no, kind, name in SAMPLER_3D_RE.findall(src):
        set_i = int(set_no) if set_no else 0
        b_i = int(binding_no)
        s_i = b_i + 16
        if kind == "sampler2D":
            tex_type, smp_type = "texture2D", "sampler"
            if name == "uDepth":
                depth_tex_names.append(name)
        elif kind == "samplerCube":
            tex_type, smp_type = "textureCube", "sampler"
        else:
            tex_type, smp_type = "texture2D", "samplerShadow"
            shadow_tex_names.append(name)
        decl = (
            f"layout(set = {set_i}, binding = {b_i}) uniform {tex_type} {name};\n"
            f"layout(set = {set_i}, binding = {s_i}) uniform {smp_type} {name}_sampler;"
        )
        src = re.sub(
            r"layout\(\s*(?:set\s*=\s*\d+\s*,\s*)?binding\s*=\s*%s\s*\)\s*uniform\s+%s\s+%s\s*;"
            % (binding_no, kind, name),
            decl,
            src,
            count=1,
        )
        if kind == "sampler2DShadow":
            # Direct texture() call or helper argument like sample_shadow_atlas(uShadow0, ...)
            src = re.sub(
                rf"\btexture\(\s*{re.escape(name)}\s*,",
                f"texture(sampler2DShadow({name}, {name}_sampler),",
                src,
            )
            src = re.sub(
                rf"sample_shadow_atlas\(\s*{re.escape(name)}\s*,\s*",
                "sample_shadow_atlas(",
                src,
            )
        else:
            for fn in ("texture", "textureLod", "textureSize"):
                src = re.sub(
                    rf"\b{fn}\(\s*{re.escape(name)}\s*,",
                    f"{fn}({kind}({name}, {name}_sampler),",
                    src,
                )
            src = re.sub(
                rf"\btextureQueryLevels\(\s*{re.escape(name)}\s*\)",
                f"textureQueryLevels({kind}({name}, {name}_sampler))",
                src,
            )

    return src, depth_tex_names, shadow_tex_names


def postprocess_3d_wgsl(
    wgsl: str,
    depth_tex_names: list[str],
    shadow_tex_names: list[str],
) -> str:
    # 1. Convert implicit-derivative `textureSample` to `textureSampleLevel(..., 0.0)`
    #    and `textureSampleCompare` to `textureSampleCompareLevel` so non-uniform
    #    branches in PBR/SSAO/TAA pass WGSL uniformity analysis.
    wgsl = pin_sample_level(wgsl)
    wgsl = wgsl.replace("textureSampleCompare(", "textureSampleCompareLevel(")

    # 1b. Ensure every `sampler2DShadow` (even unused ones like `uShadow1`) keeps
    #     `texture_depth_2d` + `sampler_comparison` so WebGPU binds depth/comparison
    #     views cleanly without sample-type mismatch.
    for name in shadow_tex_names:
        wgsl = re.sub(
            rf"(var\s+{re.escape(name)}_*\s*:\s*)texture_2d<f32>",
            r"\1texture_depth_2d",
            wgsl,
        )
        wgsl = re.sub(
            rf"(var\s+{re.escape(name)}_sampler_*\s*:\s*)sampler\b",
            r"\1sampler_comparison",
            wgsl,
        )

    # 2. Convert depth-buffer sampled textures (`uDepth` in ssao.frag / taa.frag)
    #    from `texture_2d<f32>` to `texture_depth_2d` (WebGPU requires Depth32Float
    #    textures to be declared as `texture_depth_2d` and sampled with integer lod 0).
    for name in depth_tex_names:
        wgsl = re.sub(
            rf"(var\s+{re.escape(name)}\s*:\s*)texture_2d<f32>",
            r"\1texture_depth_2d",
            wgsl,
        )
        # Replace `textureSampleLevel(uDepth, uDepth_sampler, <expr>, 0.0)` with
        # `vec4<f32>(textureSampleLevel(uDepth, uDepth_sampler, <expr>, 0), 0.0, 0.0, 1.0)`.
        prefix = f"textureSampleLevel({name}, {name}_sampler,"
        out = []
        i = 0
        while True:
            j = wgsl.find(prefix, i)
            if j < 0:
                out.append(wgsl[i:])
                break
            open_idx = wgsl.find("(", j)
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
            call_inner = wgsl[open_idx + 1 : k]
            # Strip trailing `, 0.0` (or `, 0f`) float lod and replace with integer `0`.
            last_comma = call_inner.rfind(",")
            args_no_lod = call_inner[:last_comma]
            out.append(wgsl[i:j])
            out.append(
                f"vec4<f32>(textureSampleLevel({args_no_lod}, 0), 0.0, 0.0, 1.0)"
            )
            i = k + 1
        wgsl = "".join(out)
    return wgsl


def pack_wgsl_words(text: str) -> list[int]:
    import struct
    data = text.encode("utf-8")
    rem = len(data) % 4
    if rem != 0:
        data += b"\x00" * (4 - rem)
    return [w[0] for w in struct.iter_unpack("<I", data)]


def format_mbt_words(ident: str, words: list[int]) -> list[str]:
    lines = ["///|", f"let {ident} : FixedArray[UInt32] = ["]
    for i in range(0, len(words), 8):
        chunk = words[i : i + 8]
        formatted = ", ".join(f"(0x{w:08X} : UInt32)" for w in chunk)
        lines.append(f"  {formatted},")
    lines.append("]")
    lines.append("")
    return lines


def generate_3d(glslang: str, naga: str, src_dir: pathlib.Path, out_file: pathlib.Path) -> None:
    lines = [
        "// Generated by tools/gen-wgsl-shaders.py --3d — DO NOT EDIT.",
        "// Embedded WGSL (UTF-8 zero-padded to 4-byte UInt32 words) for the 3D",
        "// renderer on WebGPU (`wgpu-native` and `wgpu-js`).",
        "",
    ]
    exts = {".vert", ".frag", ".comp"}
    files = sorted(p for p in src_dir.iterdir() if p.is_file() and p.suffix in exts)
    total = 0
    for path in files:
        variants = SHADER_3D_VARIANTS.get(path.name, [((), None)])
        raw_src = path.read_text(encoding="utf-8")
        for defines, custom_ident in variants:
            ident = custom_ident or ("wgsl_" + path.name.replace(".", "_").replace("-", "_").lower())
            if defines == ("__SKIP__",):
                lines.extend(format_mbt_words(ident, []))
                print(f"3d/{ident}: skipped (WebGPU has no hardware ray queries)")
                total += 1
                continue
            rewritten, depth_names, shadow_names = rewrite_3d_glsl(raw_src)
            wgsl = to_wgsl(glslang, naga, rewritten, path.suffix, extra_defines=defines)
            wgsl = postprocess_3d_wgsl(wgsl, depth_names, shadow_names)
            validate_wgsl(naga, wgsl, f"3d/{ident}")
            words = pack_wgsl_words(wgsl)
            lines.extend(format_mbt_words(ident, words))
            print(f"3d/{ident}: {len(wgsl)} B WGSL ({len(words)} words)")
            total += 1
    out_file.write_text("\n".join(lines), encoding="utf-8")
    print(f"Generated {out_file} ({total} shader variants)")


def main() -> None:
    glslang = find_tool("glslangValidator")
    naga = find_tool("naga")
    root = pathlib.Path(__file__).resolve().parent.parent

    if len(sys.argv) > 1 and sys.argv[1] == "--3d":
        src_dir = pathlib.Path(sys.argv[2]) if len(sys.argv) > 2 else root / "3d" / "shaders"
        out_file = pathlib.Path(sys.argv[3]) if len(sys.argv) > 3 else root / "3d" / "shaders_wgsl.mbt"
        generate_3d(glslang, naga, src_dir, out_file)
        return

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

    # M6 compute shaders: standalone .comp stages converted straight to WGSL
    # word arrays (the WebGPU compute path consumes words, not a String). The
    # binding numbers GLSL declares survive the naga round-trip, so the renderer
    # binds storage buffers by their raw binding on every backend.
    comp_files = sorted(
        p for p in src_dir.iterdir() if p.is_file() and p.suffix == ".comp"
    )
    for path in comp_files:
        ident = "wgsl_" + path.name.replace(".", "_").replace("-", "_").lower()
        wgsl = to_wgsl(glslang, naga, path.read_text(encoding="utf-8"), ".comp")
        validate_wgsl(naga, wgsl, f"2d/{ident}")
        words = pack_wgsl_words(wgsl)
        lines.extend(format_mbt_words(ident, words))
        print(f"{ident}: {len(wgsl)} B WGSL ({len(words)} words)")

    out_file.write_text("\n".join(lines), encoding="utf-8")
    print(f"Generated {out_file}")


if __name__ == "__main__":
    main()
