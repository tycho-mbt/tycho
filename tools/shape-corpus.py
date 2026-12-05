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

DEJAVU = "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"
LOHIT = "/usr/share/fonts/truetype/lohit-devanagari/Lohit-Devanagari.ttf"
NOTO_ARABIC = os.path.join(ROOT, "testdata", "fonts", "NotoNaskhArabic-Regular.ttf")
LOMA = "/usr/share/fonts/truetype/tlwg/Loma.ttf"
UBUNTU = "/usr/share/fonts/truetype/ubuntu/Ubuntu-R.ttf"

# M5: complex Devanagari conjuncts / Reph are part of the default gate.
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

# Each case: (font, texts, feature_spec). feature_spec is "tag=value,...".
CASES = [
    (DEJAVU, ["fi", "ffi", "AV", "با", "שלום"], ""),
    (LOHIT, ["नमस्ते", "कि", "स्ते"] + EXTRA_DEVA, ""),
    # Arabic with vowel marks (ccmp decomposition + joining + mark clusters).
    (NOTO_ARABIC, ["بِسْمِ", "كَتَبَ", "نَعْبُدُ"], ""),
    # Thai tone/vowel stacking (mark cluster merging).
    (LOMA, ["กี่ปี", "ไทย"], ""),
    # Latin OpenType feature toggles.
    (UBUNTU, ["1234567890"], "tnum=1"),
    (UBUNTU, ["Hello"], "ss01=1"),
    (DEJAVU, ["fi", "ffi"], "liga=0"),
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


def compare(dump: str, font: str, text: str, size: str = "48", weight: str | None = None, features: str = "") -> dict:
    """Shape one string with the example and with HarfBuzz, and diff them."""
    ours_cmd = [dump, font, text, size, weight or "", features]
    ref_cmd = [sys.executable, os.path.join(ROOT, "tools", "hb-reference.py"), font, text, size, weight or "", features]

    ours = run_json(ours_cmd)
    ref = run_json(ref_cmd)
    a = ours["glyphs"]
    b = ref["glyphs"]
    clusters = utf8_to_cp_clusters(text)

    # Whitespace is not emitted as a placed glyph by Paragraph; drop the
    # matching HarfBuzz space glyphs so counts compare like-for-like.
    ws_idx = {i for i, ch in enumerate(text) if ch.isspace()}
    b = [y for y in b if clusters.get(y["cluster"], -1) not in ws_idx]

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
    "[--size 48] [--weight <wght>] [--features tag=val,...]"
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
            parse_flag(sys.argv, "--features") or "",
        )
        print(json.dumps(result, ensure_ascii=False, separators=(",", ":")))
        return 0 if result["ok"] else 1

    # EXTRA_DEVA is already part of the default gate; --extended is accepted
    # for backward compatibility but adds nothing.
    failed = []
    passed = 0
    for case_font, texts, feats in CASES:
        if not os.path.exists(case_font):
            print(f"skip missing font {case_font}")
            continue
        for case_text in texts:
            result = compare(dump, case_font, case_text, features=feats)
            if result["ok"]:
                passed += 1
            else:
                failed.append((case_font, case_text))
                print(
                    f"FAIL {os.path.basename(case_font)} {case_text!r} [{feats}]: "
                    f"{json.dumps(result, ensure_ascii=False, separators=(',', ':'))}"
                )

    print(json.dumps({"passed": passed, "failed": len(failed)}, separators=(",", ":")))
    return 0 if not failed else 1


if __name__ == "__main__":
    raise SystemExit(main())
