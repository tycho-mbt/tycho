#!/usr/bin/env python3
"""Download the optional M8.5 test fonts into testdata/fonts (git-ignored).

The fonts are not committed; see testdata/fonts/LICENSES.md for the licenses.
Uses only the standard library so it runs on Linux, macOS and Windows.

Usage:
    python tools/fetch-test-fonts.py
"""

from __future__ import annotations

import shutil
import sys
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "testdata" / "fonts"

# Both families are SIL Open Font License 1.1.
FONTS = (
    (
        "https://notofonts.github.io/arabic/fonts/NotoNaskhArabic/"
        "hinted/ttf/NotoNaskhArabic-Regular.ttf",
        "NotoNaskhArabic-Regular.ttf",
    ),
    (
        "https://notofonts.github.io/devanagari/fonts/NotoSansDevanagari/"
        "hinted/ttf/NotoSansDevanagari-Regular.ttf",
        "NotoSansDevanagari-Regular.ttf",
    ),
    (
        "https://github.com/rsms/inter/raw/master/docs/font-files/InterVariable.ttf",
        "InterVariable.ttf",
    ),
)


def fetch(url: str, name: str, attempts: int = 3) -> None:
    dest = OUT / name
    if dest.is_file():
        print(f"have {name}")
        return
    print(f"fetch {name}")
    last_error: Exception | None = None
    for _ in range(attempts):
        try:
            with urllib.request.urlopen(url, timeout=60) as response:
                with open(dest, "wb") as handle:
                    shutil.copyfileobj(response, handle)
            return
        except Exception as exc:  # network hiccups are worth retrying
            last_error = exc
            dest.unlink(missing_ok=True)
    raise SystemExit(f"error: cannot download {name}: {last_error}")


def main() -> int:
    OUT.mkdir(parents=True, exist_ok=True)
    for url, name in FONTS:
        fetch(url, name)

    print(f"fonts in {OUT}")
    for _url, name in FONTS:
        path = OUT / name
        if path.is_file():
            print(f"  {path.stat().st_size / 1024:8.0f}K  {name}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
