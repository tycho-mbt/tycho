#!/usr/bin/env python3
"""Package a Tycho Android .so into a NativeActivity APK without Gradle.

    python3 tools/android/package-apk.py <path-to-lib.so> [-o out.apk]

Uses only SDK build-tools (aapt2, zipalign, apksigner) + a debug keystore
generated on first use. The manifest (tools/android/apk/AndroidManifest.xml)
declares android.app.lib_name=tycho_app, so the artifact is stored as
lib/<abi>/libtycho_app.so.
"""

from __future__ import annotations

import argparse
import os
import shutil
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
HERE = Path(__file__).resolve().parent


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


def run(cmd: list[str], **kw) -> None:
    print("+", " ".join(str(c) for c in cmd))
    subprocess.run([str(c) for c in cmd], check=True, **kw)


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("so", help="the .so artifact (moon links it as <pkg>.exe)")
    ap.add_argument("-o", "--out", default=str(ROOT / "_build/tycho-smoke.apk"))
    ap.add_argument("--abi", default=os.environ.get("TYCHO_ANDROID_ABI", "arm64-v8a"))
    ap.add_argument("--package", default="io.tycho.smoke",
                    help="Android application id (per-example APKs use distinct ids)")
    ap.add_argument("--label", default="Tycho Smoke", help="launcher label")
    ap.add_argument("--orientation", default="unspecified",
                    help="android:screenOrientation (unspecified|portrait|landscape|"
                         "sensorLandscape|sensorPortrait|fullSensor); default unspecified")
    args = ap.parse_args(argv)

    sdk = sdk_root()
    bt = newest_build_tools(sdk)
    platforms = sorted((sdk / "platforms").iterdir(), key=lambda p: p.name)
    android_jar = platforms[-1] / "android.jar"
    so = Path(args.so).resolve()
    if not so.is_file():
        sys.exit(f"error: {so} not found")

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
        base = td / "base.apk"
        manifest = td / "AndroidManifest.xml"
        template = (HERE / "apk/AndroidManifest.xml").read_text()
        mtext = (template.replace('package="io.tycho.smoke"', f'package="{args.package}"')
                 .replace('android:label="Tycho Smoke"', f'android:label="{args.label}"'))
        if args.orientation != "unspecified":
            mtext = mtext.replace(
                '<activity android:name="android.app.NativeActivity"',
                '<activity android:name="android.app.NativeActivity"\n'
                f'            android:screenOrientation="{args.orientation}"',
            )
        manifest.write_text(mtext)
        run([bt / "aapt2", "link", "-o", base,
             "--manifest", manifest,
             "-I", android_jar, "--auto-add-overlay"])
        # Store the library uncompressed & page-aligned (extractNativeLibs=false
        # style loading works because zipalign -p aligns it to 4 KiB).
        with zipfile.ZipFile(base, "a") as z:
            z.write(so, f"lib/{args.abi}/libtycho_app.so",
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