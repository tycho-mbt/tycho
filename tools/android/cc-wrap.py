#!/usr/bin/env python3
"""NDK C-compiler wrapper that lets `moon build --target native` cross-compile
for Android.

moon drives the C toolchain found on PATH (it probes `cc -dumpmachine`, then
compiles the runtime and generated C, then links). This wrapper:

  * `-dumpmachine`      -> reports the Android triple so moon picks the target;
  * compile (`-c`)      -> forwards to NDK clang with baked-in --target/sysroot;
  * link                -> rewrites the two prebuilt HOST runtime objects
                           (`~/.moon/lib/libmoonbitrun.o` = mimalloc,
                           `~/.moon/lib/libbacktrace.a`) to the Android rebuilds
                           produced by setup-toolchain.sh, and optionally turns
                           the final link into a shared library for
                           NativeActivity (`TYCHO_ANDROID_SO=1`).

Configuration lives in `tools/android/.config.json` (written by
setup-toolchain.sh). Nothing under `~/.moon` is ever modified.
"""

from __future__ import annotations

import json
import os
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
CONFIG = HERE / ".config.json"


def config() -> dict:
    if not CONFIG.is_file():
        sys.exit("cc-wrap: run tools/android/setup-toolchain.sh first")
    return json.loads(CONFIG.read_text())


def main(argv: list[str]) -> int:
    cfg = config()
    clang = cfg["clang"]
    base = [clang, f"--target={cfg['triple']}{cfg['api']}", f"--sysroot={cfg['sysroot']}"]

    if argv == ["-dumpmachine"]:
        print(cfg["triple"])
        return 0

    # GameActivity (androidx.games) host mode: compile against the prefab headers
    # and define TYCHO_GAMEACTIVITY so window_android.c uses the GameActivity glue.
    gameactivity = os.environ.get("TYCHO_ANDROID_GAMEACTIVITY") == "1"
    ga_mod = HERE / "gameactivity/ga/prefab/modules/game-activity_static"
    ga_flags = []
    if gameactivity:
        ga_flags = ["-DTYCHO_GAMEACTIVITY", f"-I{ga_mod / 'include'}"]

    if "-c" in argv:
        os.execv(clang, base + ["-fPIC"] + ga_flags + argv)

    # Link (or a probe that is neither -c nor -dumpmachine): forward with the
    # target baked in, rewriting host-only artifacts.
    libdir = Path(cfg["libdir"])
    out: list[str] = []
    for a in argv:
        if a.endswith("/.moon/lib/libmoonbitrun.o") or a.endswith("libmoonbitrun.o"):
            out.append(str(libdir / "libmoonbitrun-android.o"))
        elif a.endswith("/.moon/lib/libbacktrace.a") or a.endswith("libbacktrace.a"):
            out.append(str(libdir / "libbacktrace-android.a"))
        else:
            out.append(a)

    if os.environ.get("TYCHO_ANDROID_SO") == "1":
        out += ["-shared", "-Wl,-soname,libtycho_app.so"]
        if gameactivity:
            # The GameActivity static bridge spawns the thread that calls
            # android_main; force it out of the foreign-library archive and link
            # the prefab static lib + its C++ runtime (libc++_shared).
            out += ["-Wl,-u,android_main"]
            out += [str(ga_mod / "libs" / f"android.{cfg['abi']}" / "libgame-activity_static.a")]
            out += ["-lc++_shared"]
        else:
            # NativeActivity dlsyms this entry point; nothing references it, so
            # force the glue object out of the foreign-library archive.
            out += ["-Wl,-u,ANativeActivity_onCreate"]
        extra = os.environ.get("TYCHO_ANDROID_EXTRA_OBJS", "")
        out += [p for p in extra.split() if p]

    # window_android.c references ANativeWindow/ALooper/AInputQueue even in
    # headless executables; _Unwind_Backtrace (moon runtime stack traces) lives
    # in libunwind on Android.
    out += ["-landroid", "-llog", "-lunwind"]
    os.execv(clang, base + out)


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))