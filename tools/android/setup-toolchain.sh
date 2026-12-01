#!/usr/bin/env bash
# Generate `.toolchain-android/`: an NDK-backed C toolchain that `moon` picks
# up from PATH (it probes `cc -dumpmachine`), plus Android rebuilds of the two
# prebuilt host runtime objects moon links (mimalloc, libbacktrace).
#
# Usage: ./tools/android/setup-toolchain.sh
# Env:   ANDROID_NDK_HOME (or auto-detect ~/Android/Sdk/ndk/*)
#        TYCHO_ANDROID_ABI  (default arm64-v8a; also x86_64)
#        TYCHO_ANDROID_API  (default 28; moon runtime env.c needs getentropy,
#                            which Android libc only exposes from API 28)
set -euo pipefail
cd "$(dirname "$0")/../.."
ROOT="$PWD"

NDK="${ANDROID_NDK_HOME:-${NDK_ROOT:-}}"
if [ -z "$NDK" ]; then
  NDK=$(ls -d "$HOME"/Android/Sdk/ndk/* 2>/dev/null | sort -V | tail -1 || true)
fi
if [ -z "$NDK" ] || [ ! -d "$NDK/toolchains/llvm/prebuilt/linux-x86_64" ]; then
  echo "ERROR: Android NDK not found; set ANDROID_NDK_HOME." >&2
  exit 1
fi
TC="$NDK/toolchains/llvm/prebuilt/linux-x86_64"
CLANG="$TC/bin/clang"

ABI="${TYCHO_ANDROID_ABI:-arm64-v8a}"
API="${TYCHO_ANDROID_API:-28}"
case "$ABI" in
  arm64-v8a) TRIPLE="aarch64-linux-android" ;;
  x86_64)    TRIPLE="x86_64-linux-android" ;;
  *) echo "ERROR: unsupported ABI '$ABI' (arm64-v8a | x86_64)." >&2; exit 1 ;;
esac

mkdir -p .toolchain-android/lib .toolchain-android/obj

cat > tools/android/.config.json <<EOF
{
  "ndk": "$NDK",
  "clang": "$CLANG",
  "triple": "$TRIPLE",
  "api": "$API",
  "abi": "$ABI",
  "sysroot": "$TC/sysroot",
  "libdir": "$ROOT/.toolchain-android/lib",
  "objdir": "$ROOT/.toolchain-android/obj"
}
EOF

chmod +x tools/android/cc-wrap.py
ln -sf "$ROOT/tools/android/cc-wrap.py" .toolchain-android/cc
ln -sf "$ROOT/tools/android/cc-wrap.py" .toolchain-android/gcc
for tool in ar ranlib nm objcopy objdump strip; do
  ln -sf "$TC/bin/llvm-$tool" ".toolchain-android/$tool"
done
ln -sf "$TC/bin/ld.lld" .toolchain-android/ld
ln -sf "$CLANG" .toolchain-android/as

echo "== rebuilding mimalloc (moon runtime allocator) for $TRIPLE$API =="
if [ ! -f tools/android/mimalloc/src/static.c ]; then
  echo "ERROR: tools/android/mimalloc missing (git clone --branch v2.1.7 https://github.com/microsoft/mimalloc)." >&2
  exit 1
fi
"$CLANG" --target="$TRIPLE$API" --sysroot="$TC/sysroot" \
  -Itools/android/mimalloc/include -O2 -DNDEBUG -fPIC \
  -c tools/android/mimalloc/src/static.c \
  -o .toolchain-android/lib/libmoonbitrun-android.o

echo "== building libbacktrace stub =="
"$CLANG" --target="$TRIPLE$API" --sysroot="$TC/sysroot" -O2 -fPIC \
  -c tools/android/backtrace_stub.c -o .toolchain-android/obj/backtrace_stub.o
"$TC/bin/llvm-ar" rcs .toolchain-android/lib/libbacktrace-android.a \
  .toolchain-android/obj/backtrace_stub.o

echo "== public-symbol parity (host mimalloc vs android rebuild) =="
python3 tools/android/check-runtime-parity.py --setup || true

echo "Ready. Build with: python3 tools/android/build.py <packages...>"