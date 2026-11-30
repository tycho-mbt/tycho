#!/usr/bin/env python3
"""Compare shape-dump output against HarfBuzz.

Two modes:

  Corpus (default, what the 2D gate runs)
    python tools/shape-corpus.py <shape-dump.exe> [--extended]

  Single case (manual debugging, was tools/shape_compare.py)
    python tools/shape-corpus.py <shape-dump.exe> --font <font.ttf> --text <text>
                                 [--size 48] [--weight <wght>]

The comparison used to live in its own script that the corpus shelled out to for
every case, which meant one Python process per string; it is inlined here.
"""

from __future__ import annotations

import json
import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

CASES = [
    ("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", ["fi", "ffi", "AV", "با", "שלום"]),
    (
        "/usr/share/fonts/truetype/lohit-devanagari/Lohit-Devanagari.ttf",
        ["नमस्ते", "कि", "स्ते"],
    ),
]

# M8.5.3 reordering/reph gaps are visible here; not part of the default gate.
EXTRA_DEVA = [
    "कर्म",
    "श्रद्धा",
    "प्रेम",
    "हिन्दी",
    "संस्कृत",
    "राष्ट्र",
    "क्षेत्र",
    "ज्ञान",
    "द्वार",
    "स्त्री",
]


def run_json(cmd: list[str]) -> dict:
    out = subprocess.check_output(cmd, text=True, cwd=ROOT)
    return json.loads(out)


def utf8_to_cp_clusters(text: str) -> dict[int, int]:
    """HarfBuzz reports UTF-8 byte offsets; Paragraph uses codepoint indices."""
    mapping = {}
    byte_off = 0
    for i, ch in enumerate(text):
        mapping[byte_off] = i
        byte_off += len(ch.encode("utf-8"))
    mapping[byte_off] = len(text)
    return mapping


def compare(dump: str, font: str, text: str, size: str = "48", weight: str | None = None) -> dict:
    """Shape one string with the example and with HarfBuzz, and diff them."""
    ours_cmd = [dump, font, text, size]
    ref_cmd = [sys.executable, os.path.join(ROOT, "tools", "hb-reference.py"), font, text, size]
    if weight is not None:
        ours_cmd.append(weight)
        ref_cmd.append(weight)

    ours = run_json(ours_cmd)
    ref = run_json(ref_cmd)
    a = ours["glyphs"]
    b = ref["glyphs"]
    clusters = utf8_to_cp_clusters(text)

    ok = len(a) == len(b)
    diffs = []
    if ok:
        for i, (x, y) in enumerate(zip(a, b)):
            ref_cluster = clusters.get(y["cluster"], y["cluster"])
            if (
                x["gid"] != y["gid"]
                or x["cluster"] != ref_cluster
                or abs(x["advance"] - y["advance"]) > 0.05
            ):
                ok = False
                diffs.append(
                    {
                        "i": i,
                        "our": [x["gid"], x["cluster"], round(x["advance"], 3)],
                        "ref": [y["gid"], ref_cluster, round(y["advance"], 3)],
                    }
                )
    return {
        "ok": ok,
        "backend": ref.get("backend"),
        "our_count": len(a),
        "ref_count": len(b),
        "diffs": diffs[:20],
    }


def parse_flag(argv: list[str], name: str) -> str | None:
    if name in argv:
        index = argv.index(name)
        if index + 1 >= len(argv):
            sys.exit(f"error: {name} needs a value")
        return argv[index + 1]
    return None


USAGE = (
    "usage: shape-corpus.py <shape-dump.exe> [--extended]\n"
    "       shape-corpus.py <shape-dump.exe> --font <font.ttf> --text <text> "
    "[--size 48] [--weight <wght>]"
)


def main() -> int:
    if len(sys.argv) < 2:
        print(USAGE, file=sys.stderr)
        return 2
    dump = sys.argv[1]

    font = parse_flag(sys.argv, "--font")
    text = parse_flag(sys.argv, "--text")
    if font is not None or text is not None:
        if font is None or text is None:
            print(USAGE, file=sys.stderr)
            return 2
        result = compare(
            dump,
            font,
            text,
            parse_flag(sys.argv, "--size") or "48",
            parse_flag(sys.argv, "--weight"),
        )
        print(json.dumps(result, ensure_ascii=False, separators=(",", ":")))
        return 0 if result["ok"] else 1

    cases = list(CASES)
    if "--extended" in sys.argv:
        cases[-1] = (cases[-1][0], cases[-1][1] + EXTRA_DEVA)

    failed = []
    passed = 0
    for case_font, texts in cases:
        if not os.path.exists(case_font):
            print(f"skip missing font {case_font}")
            continue
        for case_text in texts:
            result = compare(dump, case_font, case_text)
            if result["ok"]:
                passed += 1
            else:
                failed.append((case_font, case_text))
                print(
                    f"FAIL {os.path.basename(case_font)} {case_text!r}: "
                    f"{json.dumps(result, ensure_ascii=False, separators=(',', ':'))}"
                )

    print(json.dumps({"passed": passed, "failed": len(failed)}, separators=(",", ":")))
    return 0 if not failed else 1


if __name__ == "__main__":
    raise SystemExit(main())
