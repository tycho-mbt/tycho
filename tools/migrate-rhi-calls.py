#!/usr/bin/env python3
"""Rewrite legacy RHI call sites onto the positional core API.

The virtual RHI (`laplaceliu/tycho/rhi`) replaces the legacy root package
(`laplaceliu/tycho`). Its hand-written surface keeps *only required* parameters:
every old `param? : T = default` became a plain positional argument, so call
sites have to drop the label and, when they relied on the default, append the
default value themselves.

That rewrite is mechanical but it must be done per call, not per line: a label
can sit on a different line than the call's opening paren, and a line-based
regex pass silently corrupts multi-line calls (observed: `push_constants_sc_pipe`
out of `push_constants_floats(sc_pipe`, `], 0 Float)` out of `], 0)`).

This tool therefore parses each call's parentheses, and only ever edits text
*inside* the matched call:

  * `label=expr` and `label~`  ->  `expr`
  * too few arguments         ->  append the recorded defaults

Usage:
    python3 tools/migrate-rhi-calls.py 2d ui 3d examples

Run one package at a time and `moon check` after each: a call whose callee is
not in SPEC is left untouched on purpose, so the compiler stays the source of
truth for what still needs a human decision.
"""

import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent

# method -> (labels that are now positional, total arity incl. receiver,
#            defaults for the trailing optional arguments)
#
# The arity numbers were read off the generated core (`moon info`), not guessed:
# getting one wrong appends a default in the wrong call shape and produces a
# confusing arity error on the next build.
SPEC = {
    "upload_bytes": (["offset", "count"], 4, ["0", "-1"]),
    "upload_floats": (["offset", "count"], 4, ["0", "-1"]),
    "upload_uint16": (["offset", "count"], 4, ["0", "-1"]),
    "upload_uint32": (["offset", "count"], 4, ["0", "-1"]),
    "upload_mat4": (["offset"], 3, ["0"]),
    "bind_uniform": (["offset", "size"], 6, ["0", "-1"]),
    "bind_storage": (["offset", "size"], 6, ["0", "-1"]),
    "bind_vertex": (["offset"], 4, ["0"]),
    "bind_index": (["offset"], 4, ["0"]),
    "bind_bindless_heap": (["set_index"], 3, ["0"]),
    "push_constants_bytes": (["offset"], 4, ["0"]),
    "push_constants_floats": (["offset"], 4, ["0"]),
    "push_constants_mat4": (["offset"], 4, ["0"]),
    "draw": (["instances"], 3, ["1"]),
    "draw_indexed": (["instances"], 3, ["1"]),
    "draw_indirect_count": (["offset", "count_offset", "stride"], 7, ["0", "0", "16"]),
    "create_bindless_heap": (["max_textures"], 2, []),
    "create_buffer_with": (["location"], 4, ["@types.MemoryLocation::CpuToGpu"]),
    "create_buffer_usage": (["location"], 4, ["@types.MemoryLocation::CpuToGpu"]),
    "create_render_target": (["samples"], 5, ["@types.SampleCount::X1"]),
    "create_depth_texture_format": (["samples"], 5, ["@types.SampleCount::X1"]),
    "create_depth_texture": (["samples"], 4, ["@types.SampleCount::X1"]),
    "create_texture": ([], 4, ['b""']),
    "create_texture_format": ([], 5, ['b""']),
    "create_texture_mipmapped": ([], 5, ['b""']),
    "create_texture_array": (["samples"], 6, ['b""']),
    "create_compute_pipeline": ([], 6, ["0", "0", "0"]),
    "write_timestamp": (["at_start"], 4, ["false"]),
    # `depth` stays a labelled optional: MoonBit fills positional arguments into
    # required parameters only, so an unlabelled depth would land in the draw
    # closure slot. These entries only normalise the label spelling.
    "begin_render_pass": (["depth"], 3, ["@types.DepthTargetDesc::new(0)"]),
    "begin_swapchain_pass": (["load_op", "clear_color"], 0, []),
    "swapchain_pass": (["load_op", "clear_color"], 0, []),
}


def split_args(text):
    """Split a call's arguments on top-level commas, ignoring nested groups."""
    args, depth, cur, instr, i = [], 0, "", False, 0
    while i < len(text):
        ch = text[i]
        if ch == '"' and (i == 0 or text[i - 1] != "\\"):
            instr = not instr
        if not instr:
            if ch in "([{":
                depth += 1
            elif ch in ")]}":
                depth -= 1
            elif ch == "," and depth == 0:
                args.append(cur)
                cur = ""
                i += 1
                continue
        cur += ch
        i += 1
    if cur.strip():
        args.append(cur)
    return args


def migrate_file(path):
    src = path.read_text()
    changed = 0
    for method, (labels, need, defaults) in SPEC.items():
        pos = 0
        pattern = re.compile(r"(?<!::)\b" + method + r"\(")
        while True:
            m = pattern.search(src, pos)
            if not m:
                break
            start = m.end()
            depth, k = 1, start
            while k < len(src) and depth > 0:
                if src[k] == "(":
                    depth += 1
                elif src[k] == ")":
                    depth -= 1
                k += 1
            inner = src[start: k - 1]
            new_inner = inner
            for label in labels:
                new_inner = re.sub(r"\b" + label + r"\s*=\s*", "", new_inner)
                new_inner = re.sub(r"\b" + label + r"~", label, new_inner)
            args = split_args(new_inner)
            if need > 0 and len(args) + 1 < need and defaults:
                missing = need - len(args) - 1
                if missing <= len(defaults):
                    stripped = new_inner.rstrip().rstrip(",").rstrip()
                    new_inner = stripped + ", " + ", ".join(
                        defaults[len(defaults) - missing:]
                    )
            if new_inner != inner:
                src = src[:start] + new_inner + src[k - 1:]
                changed += 1
            pos = start + len(new_inner)
    path.write_text(src)
    return changed


def main(targets):
    total = 0
    for target in targets:
        base = ROOT / target
        files = [base] if base.is_file() else sorted(base.rglob("*.mbt"))
        for f in files:
            n = migrate_file(f)
            if n:
                print(f"{f.relative_to(ROOT)}: {n} call(s)")
                total += n
    print(f"total calls migrated: {total}")


if __name__ == "__main__":
    main(sys.argv[1:] or ["."])
