#!/usr/bin/env python3
"""Package a Tycho Android .so into a GameActivity (androidx.games) APK.

    python3 tools/android/package-gameactivity-apk.py <path-to-lib.so> [-o out.apk]

Unlike the zero-Java NativeActivity APK, GameActivity needs a small Java launcher
(io.tycho.game.TychoGameActivity extends com.google.androidgamesdk.GameActivity),
so this script compiles + dexes that class against the games-activity classes.jar
and bundles libc++_shared.so (the game-activity static lib's C++ runtime). The
.so must be built with TYCHO_ANDROID_GAMEACTIVITY=1 (links the game-activity
bridge). Uses SDK build-tools + a JDK; no Gradle.
"""

from __future__ import annotations

import argparse
import json
import os
import shutil
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
HERE = Path(__file__).resolve().parent
GA = HERE / "gameactivity"


def sdk_root() -> Path:
    for env in ("ANDROID_HOME", "ANDROID_SDK_ROOT"):
        if os.environ.get(env):
            return Path(os.environ[env])
    return Path.home() / "Android/Sdk"


def newest_build_tools(sdk: Path) -> Path:
    versions = sorted((sdk / "build-tools").iterdir(), key=lambda p: p.name)
    if not versions:
        sys.exit("error: no build-tools under " + str(sdk))
    return versions[-1]


def find_javac() -> str:
    w = shutil.which("javac")
    if w:
        return w
    for c in ("/opt/android-studio/jbr/bin/javac",
              "/usr/lib/jvm/java-17-openjdk-amd64/bin/javac"):
        if Path(c).is_file():
            return c
    sys.exit("error: no javac found (need a JDK)")


def run(cmd: list[str], **kw) -> None:
    print("+", " ".join(str(c) for c in cmd))
    subprocess.run([str(c) for c in cmd], check=True, **kw)


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("so")
    ap.add_argument("-o", "--out", default=str(ROOT / "_build/tycho-gameactivity.apk"))
    ap.add_argument("--abi", default=os.environ.get("TYCHO_ANDROID_ABI", "arm64-v8a"))
    ap.add_argument("--package", default="io.tycho.smoke")
    ap.add_argument("--label", default="Tycho Smoke")
    args = ap.parse_args(argv)

    sdk = sdk_root()
    bt = newest_build_tools(sdk)
    platforms = sorted((sdk / "platforms").iterdir(), key=lambda p: p.name)
    android_jar = platforms[-1] / "android.jar"
    so = Path(args.so).resolve()
    if not so.is_file():
        sys.exit(f"error: {so} not found")
    classes_jar = GA / "ga/classes.jar"
    if not classes_jar.is_file():
        sys.exit("error: run setup first (games-activity aar not extracted)")
    cp_file = GA / "deps/classpath.txt"
    if not cp_file.is_file():
        sys.exit("error: run tools/android/gameactivity/fetch-deps.py first")
    dep_jars = [Path(p) for p in cp_file.read_text().split(":") if p]
    compile_cp = ":".join(str(j) for j in dep_jars) + f":{android_jar}"

    cfg = json.loads((HERE / ".config.json").read_text())
    libcxx = Path(cfg["sysroot"]) / "usr/lib" / cfg["triple"] / "libc++_shared.so"

    keytool = shutil.which("keytool") or "/opt/android-studio/jbr/bin/keytool"
    keystore = HERE / "debug.keystore"
    if not keystore.is_file():
        run([keytool, "-genkeypair", "-keystore", keystore, "-storepass", "android",
             "-keypass", "android", "-alias", "androiddebugkey", "-dname",
             "CN=Android Debug,O=Android,C=US", "-keyalg", "RSA", "-keysize", "2048",
             "-validity", "10000"])

    out = Path(args.out).resolve()
    out.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as td:
        td = Path(td)
        # 1. Compile the Java launcher against GameActivity + android.jar.
        cls = td / "cls"
        cls.mkdir()
        run([find_javac(), "--release", "8", "-cp", compile_cp,
             "-d", cls, GA / "TychoGameActivity.java"])
        # 2. Dex the launcher + the games-activity classes + androidx deps.
        dexdir = td / "dex"
        dexdir.mkdir()
        run([bt / "d8", "--release", "--lib", android_jar, "--output", dexdir,
             *dep_jars, cls / "io/tycho/game/TychoGameActivity.class"])
        # 3. Link resources + manifest.
        base = td / "base.apk"
        manifest = td / "AndroidManifest.xml"
        template = (GA / "AndroidManifest.xml").read_text()
        manifest.write_text(
            template.replace('package="io.tycho.smoke"', f'package="{args.package}"')
            .replace('android:label="Tycho Smoke"', f'android:label="{args.label}"')
        )
        run([bt / "aapt2", "link", "-o", base, "--manifest", manifest,
             "-I", android_jar, "--auto-add-overlay"])
        # 4. Add dex + native libs (uncompressed, page-aligned).
        with zipfile.ZipFile(base, "a") as z:
            z.write(dexdir / "classes.dex", "classes.dex")
            z.write(so, f"lib/{args.abi}/libtycho_app.so", compress_type=zipfile.ZIP_STORED)
            if libcxx.is_file():
                z.write(libcxx, f"lib/{args.abi}/libc++_shared.so",
                        compress_type=zipfile.ZIP_STORED)
        aligned = td / "aligned.apk"
        run([bt / "zipalign", "-f", "-p", "4", base, aligned])
        run([bt / "apksigner", "sign", "--ks", keystore, "--ks-pass", "pass:android",
             "--key-pass", "pass:android", "--ks-key-alias", "androiddebugkey",
             "--out", out, aligned])
    print(f"APK: {out}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))