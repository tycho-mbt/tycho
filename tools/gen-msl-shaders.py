#!/usr/bin/env python3
"""Compile GLSL/SPIR-V shaders into embedded MoonBit FixedArray[UInt32] MSL constants.

Pipeline:
  - Directory mode (`2d/shaders`, `3d/shaders`):
      GLSL -> glslangValidator (SPIR-V) -> spirv-cross (--msl --msl-version 20400 --msl-decoration-binding)
  - Examples mode (`--examples-rhi`):
      embedded SPIR-V in `shaders.mbt` -> spirv-cross (--msl --msl-version 20400 --msl-decoration-binding)

Metal binding convention (zero collisions across all stages):
  - Set 0 UBOs & SSBOs:    [[buffer(binding)]]   (bindings 0..20)
  - Set 1 Bindless heap:   [[buffer(21)]]        (constant TychoBindlessHeap&)
  - Vertex input buffers:  [[buffer(22 + slot)]] (slots 0..7 -> buffers 22..29)
  - Push constants:        [[buffer(30)]]        (set*Bytes inline up to 4 KB)
  - Set 0 Textures/Images: [[texture(binding)]]  (bindings 0..30)
  - Set 0 Samplers:        [[sampler(binding)]]  (bindings 0..15)
  - Vertex Y-flip:         --flip-vert-y (matches Vulkan NDC Y-down + screen winding)
  - Depth clip range:      [0, 1] (matches Vulkan / DX12 natively)

Every generated MSL source begins with a single-line metadata comment:
  // TYCHO_MSL_META {"local_size":[x,y,z],"push":0|1,"ubos":[...],"ssbos":[...],"texs":[...],"rwtexs":[...],"accels":[...],"bindless":0|1}
The Metal driver parses this line for compute workgroup sizes and auto-reflected
binding slots while the Metal compiler ignores it as a comment.

Neither glslangValidator nor spirv-cross is a build/runtime dependency:
generated `shaders_msl.mbt` files are committed alongside `shaders_spv.mbt`.
"""

from __future__ import annotations

import json
import os
import pathlib
import re
import shutil
import struct
import subprocess
import sys
import tempfile

TYCHO_METAL_BINDLESS_MAX = 1024
TYCHO_METAL_BINDLESS_BUF_IDX = 21
TYCHO_METAL_PUSH_BUF_IDX = 30

# Extra MSL variants matching gen-dxil-shaders.py.
VARIANTS: dict[str, list[tuple[tuple[str, ...], str | None]]] = {
    "pbr.frag": [
        ((), None),
        (("-DTYCHO_NO_BINDLESS",), "msl_pbr_frag_nobindless"),
        (("-DTYCHO_RAY_SHADOW",), "msl_pbr_frag_rt"),
        (("-DTYCHO_TRANSMISSION",), "msl_pbr_frag_transmission"),
        (
            ("-DTYCHO_TRANSMISSION", "-DTYCHO_NO_BINDLESS"),
            "msl_pbr_frag_transmission_nobindless",
        ),
    ],
}

UNSIZED_BINDLESS_RE = re.compile(
    r"(layout\s*\([^)]*set\s*=\s*1[^)]*\)\s*uniform\s+sampler2D\s+(\w+))\s*\[\s*\]"
)


def find_tool(name: str) -> str:
    env_key = name.upper().replace("-", "_")
    env_val = os.environ.get(env_key)
    if env_val and pathlib.Path(env_val).is_file():
        return env_val
    found = shutil.which(name)
    if found:
        return found
    sdk = os.environ.get("VULKAN_SDK")
    if sdk:
        cand = pathlib.Path(sdk) / "bin" / name
        if cand.is_file():
            return str(cand)
    raise FileNotFoundError(f"{name} not found in PATH")


def sanitize_ident(filename: str) -> str:
    return "msl_" + filename.replace(".", "_").replace("-", "_").lower()


def pack_utf8_words(text: str) -> list[int]:
    # Always append at least one NUL byte so C can pass the word array straight
    # to NSString stringWithUTF8String:, then pad to a 4-byte boundary.
    data = text.encode("utf-8") + b"\x00"
    rem = len(data) % 4
    if rem != 0:
        data += b"\x00" * (4 - rem)
    return [w[0] for w in struct.iter_unpack("<I", data)]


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


def rewrite_bindless_samples(msl: str, name: str) -> str:
    """Rewrite `<name>[idx].sample(<name>Smplr[idx], ` to `<name>.tex[idx].sample(<name>.smp[idx], `."""
    pat = re.compile(rf"\b{re.escape(name)}\[([^\]]+)\]\.sample\(\s*{re.escape(name)}Smplr\[\1\]\s*,")
    msl = pat.sub(rf"{name}.tex[\1].sample({name}.smp[\1],", msl)
    # Also catch get_width/get_height/read/etc. if ever emitted on bindless array.
    pat_other = re.compile(rf"\b{re.escape(name)}\[([^\]]+)\]\.(get_|read\(|sample\()")
    msl = pat_other.sub(rf"{name}.tex[\1].\2", msl)
    return msl


def patch_msl(msl: str, reflect: dict, suffix: str, label: str) -> tuple[str, dict]:
    types = reflect.get("types", {})

    # 1. Extract workgroup size for compute shaders.
    local_size = [1, 1, 1]
    eps = reflect.get("entryPoints", [])
    if eps and "workgroup_size" in eps[0]:
        ws = eps[0]["workgroup_size"]
        local_size = [int(ws[0]), int(ws[1]), int(ws[2])]

    # 2. Extract resource binding lists.
    ubos = sorted({int(r.get("binding", 0)) for r in reflect.get("ubos", []) if int(r.get("set", 0)) == 0})
    ssbos = sorted({int(r.get("binding", 0)) for r in reflect.get("ssbos", []) if int(r.get("set", 0)) == 0})
    texs = sorted({
        int(r.get("binding", 0))
        for r in (reflect.get("textures", []) + reflect.get("separate_images", []))
        if int(r.get("set", 0)) == 0
    })
    rwtexs = sorted({int(r.get("binding", 0)) for r in reflect.get("images", []) if int(r.get("set", 0)) == 0})
    accels = sorted({
        int(r.get("binding", 0))
        for r in reflect.get("acceleration_structures", [])
        if int(r.get("set", 0)) == 0
    })

    bindless_vars = [
        r.get("name", "")
        for r in (reflect.get("textures", []) + reflect.get("separate_images", []))
        if int(r.get("set", 0)) == 1
    ]
    has_bindless = 1 if bindless_vars else 0

    # 3. Rebind push constant block from [[buffer(0)]] to [[buffer(30)]].
    pcs = reflect.get("push_constants", [])
    has_push = 1 if pcs else 0
    for pc in pcs:
        tinfo = types.get(pc.get("type", ""), {})
        tname = tinfo.get("name", "")
        if not tname:
            raise RuntimeError(f"{label}: could not resolve push constant struct name from reflection")
        pc_re = re.compile(rf"(constant\s+{re.escape(tname)}&\s+\w+\s+)\[\[buffer\(\d+\)\]\]")
        msl, n_sub = pc_re.subn(rf"\1[[buffer({TYCHO_METAL_PUSH_BUF_IDX})]]", msl)
        if n_sub == 0:
            raise RuntimeError(f"{label}: failed to rebind push constant '{tname}' to buffer({TYCHO_METAL_PUSH_BUF_IDX})")

    # 4. Rewrite set=1 bindless sampler2D array into Metal Argument Buffer struct at [[buffer(21)]].
    if bindless_vars:
        heap_struct = (
            f"\nstruct TychoBindlessHeap\n{{\n"
            f"    array<texture2d<float>, {TYCHO_METAL_BINDLESS_MAX}> tex [[id(0)]];\n"
            f"    array<sampler, {TYCHO_METAL_BINDLESS_MAX}> smp [[id({TYCHO_METAL_BINDLESS_MAX})]];\n"
            f"}};\n"
        )
        if "using namespace metal;" in msl:
            msl = msl.replace("using namespace metal;", "using namespace metal;" + heap_struct, 1)
        else:
            msl = heap_struct + msl

        for bname in bindless_vars:
            # Main entrypoint parameter: replace texture array with argument buffer & remove sampler array.
            tex_param_re = re.compile(
                rf"array<texture2d<float>,\s*\d+>\s+{re.escape(bname)}\s+\[\[texture\(\d+\)\]\]"
            )
            msl, n_tex = tex_param_re.subn(
                f"constant TychoBindlessHeap& {bname} [[buffer({TYCHO_METAL_BINDLESS_BUF_IDX})]]",
                msl,
            )
            if n_tex == 0:
                raise RuntimeError(f"{label}: failed to rewrite bindless texture param '{bname}'")

            smp_param_re = re.compile(
                rf",\s*array<sampler,\s*\d+>\s+{re.escape(bname)}Smplr\s+\[\[sampler\(\d+\)\]\]"
            )
            msl, n_smp = smp_param_re.subn("", msl)
            if n_smp == 0:
                smp_param_re2 = re.compile(
                    rf"array<sampler,\s*\d+>\s+{re.escape(bname)}Smplr\s+\[\[sampler\(\d+\)\]\]\s*,\s*"
                )
                msl, n_smp = smp_param_re2.subn("", msl)
            if n_smp == 0:
                raise RuntimeError(f"{label}: failed to remove bindless sampler param '{bname}Smplr'")

            # Helper function parameter declarations.
            helper_param_re = re.compile(
                rf"(?:const\s+)?thread\s+(?:const\s+)?array<texture2d<float>,\s*\d+>&\s+{re.escape(bname)}\s*,\s*"
                rf"(?:const\s+)?thread\s+(?:const\s+)?array<sampler,\s*\d+>&\s+{re.escape(bname)}Smplr"
            )
            msl = helper_param_re.sub(f"constant TychoBindlessHeap& {bname}", msl)

            # Helper function call arguments.
            msl = re.sub(rf"\b{re.escape(bname)}\s*,\s*{re.escape(bname)}Smplr\b", bname, msl)

            # Sample expressions.
            msl = rewrite_bindless_samples(msl, bname)

            if f"{bname}Smplr" in msl:
                raise RuntimeError(f"{label}: leftover bindless sampler reference '{bname}Smplr' in MSL")

    # 5. Validate no duplicate buffer/texture/sampler slots in entry signature.
    entry_match = re.search(r"^(?:vertex|fragment|kernel)\s+[^\n]+\(", msl, re.M)
    if not entry_match:
        raise RuntimeError(f"{label}: could not find vertex/fragment/kernel entry point in MSL")
    # Extract full parameter list up to closing ')' before '{'
    sig_start = entry_match.start()
    brace_pos = msl.find("{", sig_start)
    sig = msl[sig_start:brace_pos]
    for kind in ("buffer", "texture", "sampler"):
        indices = [int(x) for x in re.findall(rf"\[\[{kind}\((\d+)\)\]\]", sig)]
        if len(indices) != len(set(indices)):
            raise RuntimeError(f"{label}: duplicate [[{kind}(N)]] bindings in MSL signature: {indices}\n{sig}")

    meta = {
        "local_size": local_size,
        "push": has_push,
        "ubos": ubos,
        "ssbos": ssbos,
        "texs": texs,
        "rwtexs": rwtexs,
        "accels": accels,
        "bindless": has_bindless,
    }
    header = "// TYCHO_MSL_META " + json.dumps(meta, separators=(",", ":")) + "\n"
    return header + msl, meta


def compile_spv_bytes_to_msl(
    spirv_cross: str,
    spv_bytes: bytes,
    suffix: str,
    label: str,
) -> str:
    with tempfile.TemporaryDirectory() as tmp:
        t = pathlib.Path(tmp)
        spv_path = t / "shader.spv"
        msl_path = t / "shader.metal"
        spv_path.write_bytes(spv_bytes)

        ref_res = subprocess.run(
            [spirv_cross, str(spv_path), "--reflect"],
            capture_output=True,
            text=True,
        )
        if ref_res.returncode != 0:
            raise RuntimeError(f"spirv-cross --reflect failed for {label}:\n{ref_res.stderr}")
        reflect = json.loads(ref_res.stdout)

        sc_args = [
            spirv_cross,
            str(spv_path),
            "--msl",
            "--msl-version",
            "20400",
            "--msl-decoration-binding",
            "--output",
            str(msl_path),
        ]
        if suffix == ".vert":
            sc_args.append("--flip-vert-y")

        res = subprocess.run(sc_args, capture_output=True, text=True)
        if res.returncode != 0:
            raise RuntimeError(f"spirv-cross --msl failed for {label}:\n{res.stdout}\n{res.stderr}")
        msl = msl_path.read_text(encoding="utf-8")

    patched, _ = patch_msl(msl, reflect, suffix, label)
    return patched


def compile_glsl_to_msl(
    glslang: str,
    spirv_cross: str,
    source_text: str,
    suffix: str,
    defines: tuple[str, ...] = (),
    label: str = "shader",
) -> str:
    # Size unsized set=1 bindless arrays temporarily to [2] so spirv-cross emits
    # discrete array parameters that patch_msl rewrites into TychoBindlessHeap.
    patched_src = UNSIZED_BINDLESS_RE.sub(r"\1[2]", source_text)
    with tempfile.TemporaryDirectory() as tmp:
        t = pathlib.Path(tmp)
        src_path = t / f"shader{suffix}"
        spv_path = t / "shader.spv"
        src_path.write_text(patched_src, encoding="utf-8")
        env = "vulkan1.2"
        res = subprocess.run(
            [glslang, "-V", "--target-env", env, *defines, str(src_path), "-o", str(spv_path)],
            capture_output=True,
            text=True,
        )
        if res.returncode != 0:
            raise RuntimeError(f"glslangValidator failed for {label}:\n{res.stdout}\n{res.stderr}")
        spv_bytes = spv_path.read_bytes()
    return compile_spv_bytes_to_msl(spirv_cross, spv_bytes, suffix, label)


def generate_dir(src_dir: pathlib.Path, out_file: pathlib.Path) -> None:
    glslang = find_tool("glslangValidator")
    spirv_cross = find_tool("spirv-cross")

    sources = sorted(
        p for p in src_dir.iterdir() if p.is_file() and p.suffix in (".vert", ".frag", ".comp")
    )
    lines = [
        "// Generated by tools/gen-msl-shaders.py — DO NOT EDIT.",
        "// Embedded Apple Metal Shading Language (MSL 2.4) UTF-8 word arrays.",
        "",
    ]
    count = 0
    for src in sources:
        src_text = src.read_text(encoding="utf-8")
        for defines, override in VARIANTS.get(src.name, [((), None)]):
            ident = override or sanitize_ident(src.name)
            msl_text = compile_glsl_to_msl(
                glslang, spirv_cross, src_text, src.suffix, defines=defines, label=f"{src.name} ({ident})"
            )
            words = pack_utf8_words(msl_text)
            lines.extend(format_mbt_array(ident, words))
            count += 1
    out_file.write_text("\n".join(lines), encoding="utf-8")
    print(f"Generated {out_file} ({count} MSL shaders)")


def generate_examples_rhi(root: pathlib.Path, scenes: list[str]) -> None:
    spirv_cross = find_tool("spirv-cross")
    arr_re = re.compile(r"let\s+(spv_\w+)\s*:\s*FixedArray\[UInt32\]\s*=\s*\[([^\]]+)\]", re.S)

    for scene in scenes:
        scene_dir = root / "examples" / "rhi" / scene
        sh_path = scene_dir / "shaders.mbt"
        if not sh_path.is_file():
            continue
        txt = sh_path.read_text(encoding="utf-8")
        lines = [
            "// Generated by tools/gen-msl-shaders.py — DO NOT EDIT.",
            "// Embedded Apple Metal Shading Language (MSL 2.4) UTF-8 word arrays.",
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
            msl_name = "msl_" + spv_name[4:]
            spv_bytes = struct.pack(f"<{len(words)}I", *words)
            msl_text = compile_spv_bytes_to_msl(
                spirv_cross, spv_bytes, suffix, label=f"rhi/{scene}:{spv_name}"
            )
            msl_words = pack_utf8_words(msl_text)
            lines.extend(format_mbt_array(msl_name, msl_words))
            count += 1
        out_path = scene_dir / "shaders_msl.mbt"
        out_path.write_text("\n".join(lines), encoding="utf-8")
        print(f"Generated {out_path} ({count} MSL shaders)")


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
    elif len(sys.argv) > 1 and sys.argv[1] == "--all":
        generate_dir(root / "2d" / "shaders", root / "2d" / "shaders_msl.mbt")
        generate_dir(root / "3d" / "shaders", root / "3d" / "shaders_msl.mbt")
        generate_examples_rhi(
            root,
            [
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
            ],
        )
    else:
        src_dir = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else root / "2d" / "shaders"
        out_file = pathlib.Path(sys.argv[2]) if len(sys.argv) > 2 else root / "2d" / "shaders_msl.mbt"
        generate_dir(src_dir, out_file)
