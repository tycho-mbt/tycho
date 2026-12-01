#!/usr/bin/env bash
# Fetch the androidx.games GameActivity aar + its androidx dependency tree so
# package-gameactivity-apk.py can compile/dex the Java launcher. Idempotent.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
VER="${TYCHO_GAMEACTIVITY_VERSION:-1.2.2}"
cd "$HERE"
if [ ! -f "ga/classes.jar" ]; then
  echo "downloading games-activity $VER ..."
  curl -fsSL -o "games-activity-$VER.aar" \
    "https://dl.google.com/dl/android/maven2/androidx/games/games-activity/$VER/games-activity-$VER.aar"
  mkdir -p ga
  unzip -o -q "games-activity-$VER.aar" -d ga
fi
if [ ! -f "deps/classpath.txt" ]; then
  python3 "$HERE/fetch-deps.py"
fi
echo "GameActivity deps ready: $HERE/deps/classpath.txt"