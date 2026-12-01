#!/usr/bin/env python3
"""Recursively fetch the androidx dependency tree needed to compile/dex the
GameActivity launcher (the games-activity POM omits its dependencies, so we seed
appcompat + core and resolve transitively). Downloads aars/jars from Google's
Maven, extracts each classes.jar into deps/, and writes deps/classpath.txt.

    python3 tools/android/gameactivity/fetch-deps.py
"""
from __future__ import annotations

import re
import sys
import urllib.request
import zipfile
from pathlib import Path
from xml.etree import ElementTree as ET

HERE = Path(__file__).resolve().parent
DEPS = HERE / "deps"
BASE = "https://dl.google.com/dl/android/maven2"
NS = {"m": "http://maven.apache.org/POM/4.0.0"}

# games-activity 1.2.2's POM lists no deps; seed its real compile requirements.
SEED = [
    ("androidx.appcompat", "appcompat", "1.6.1"),
    ("androidx.core", "core", "1.9.0"),
]


def fetch(url: str) -> bytes:
    with urllib.request.urlopen(url, timeout=60) as r:
        return r.read()


def coords_path(g: str, a: str, v: str, ext: str) -> str:
    return f"{BASE}/{g.replace('.', '/')}/{a}/{v}/{a}-{v}.{ext}"


def main() -> int:
    DEPS.mkdir(exist_ok=True)
    seen: set[tuple[str, str]] = set()
    queue = list(SEED)
    jars: list[Path] = []
    while queue:
        g, a, v = queue.pop(0)
        if (g, a) in seen:
            continue
        seen.add((g, a))
        try:
            pom = fetch(coords_path(g, a, v, "pom"))
        except Exception as e:
            print(f"skip {g}:{a}:{v} (pom: {e})")
            continue
        root = ET.fromstring(pom)
        packaging = root.findtext("m:packaging", "jar", NS)
        # download the artifact
        ext = "aar" if packaging == "aar" else "jar"
        try:
            blob = fetch(coords_path(g, a, v, ext))
        except Exception as e:
            print(f"skip {g}:{a}:{v} ({ext}: {e})")
            continue
        if ext == "aar":
            import io
            with zipfile.ZipFile(io.BytesIO(blob)) as z:
                if "classes.jar" in z.namelist():
                    cj = DEPS / f"{a}-{v}.jar"
                    cj.write_bytes(z.read("classes.jar"))
                    jars.append(cj)
        else:
            cj = DEPS / f"{a}-{v}.jar"
            cj.write_bytes(blob)
            jars.append(cj)
        # enqueue transitive compile/runtime deps
        for dep in root.findall("m:dependencies/m:dependency", NS):
            scope = dep.findtext("m:scope", "compile", NS)
            optional = dep.findtext("m:optional", "false", NS)
            if scope in ("test", "provided", "system") or optional == "true":
                continue
            dg = dep.findtext("m:groupId", "", NS)
            da = dep.findtext("m:artifactId", "", NS)
            dv = dep.findtext("m:version", "", NS)
            if not dg or not da or not dv or dv.startswith("["):
                continue
            # only androidx/java deps we can fetch from google maven
            if dg.startswith("androidx.") or dg.startswith("com.google.android"):
                queue.append((dg, da, dv))
        print(f"ok {g}:{a}:{v}")
    cp = HERE / "ga/classes.jar"
    alljars = [cp] + sorted(jars)
    (DEPS / "classpath.txt").write_text(":".join(str(j) for j in alljars))
    print(f"\n{len(alljars)} jars -> {DEPS / 'classpath.txt'}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())