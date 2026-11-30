#!/usr/bin/env bash
# Enforce the module layering rules from roadmap/tycho-3d-design.md:
#   geometry -> math only (no RHI, no 2d/ui)
#   nurbs    -> math only (math-only kernel; mesh adapter is a separate module)
#   3d       -> tycho + math + geometry + pool + image decoding, never 2d/ui
# `tycho_image` is a leaf decoder (no GPU, no 2d/ui) used to upload embedded
# glTF textures, so it belongs to the allowed 3d dependency set.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fail=0

check_imports() {
  local label="$1" pkg="$2" allowed="$3"
  while IFS= read -r dep; do
    [ -z "$dep" ] && continue
    if ! grep -qE "$allowed" <<<"$dep"; then
      echo "LAYERING: $label imports forbidden package '$dep'" >&2
      fail=1
    fi
  done < <(grep -oE '"[^"]+"' "$pkg" | tr -d '"')
}

check_imports "geometry" "$ROOT/geometry/moon.pkg" '^(laplaceliu/tycho_math$|moonbitlang/core/)'
# nurbs core is math-only (root + f64 subpackage); the optional mesh adapter
# lives in a separate module so the kernel never depends on geometry.
check_imports "nurbs" "$ROOT/nurbs/moon.pkg" '^(laplaceliu/tycho_math|moonbitlang/core/)'
# nurbs_mesh adapter may depend on nurbs + geometry + math only (no RHI/2d/ui).
check_imports "nurbs_mesh" "$ROOT/nurbs_mesh/moon.pkg" \
  '^(laplaceliu/tycho_nurbs$|laplaceliu/tycho_geometry$|laplaceliu/tycho_math|moonbitlang/core/)'
check_imports "3d" "$ROOT/3d/moon.pkg" \
  '^(laplaceliu/tycho$|laplaceliu/tycho_math$|laplaceliu/tycho_geometry$|laplaceliu/tycho_image$|laplaceliu/tycho/pool$|moonbitlang/core/)'

for src in "$ROOT/3d"/*.mbt; do
  if grep -qE '@g2d|@ui\b|tycho_2d|tycho_ui' "$src"; then
    echo "LAYERING: $(basename "$src") references 2d/ui" >&2
    fail=1
  fi
done

for src in "$ROOT/geometry"/*.mbt; do
  if grep -qE '@tycho\b|@g2d|@ui\b|create_buffer|create_texture|PipelineDesc' "$src"; then
    echo "LAYERING: $(basename "$src") touches GPU/RHI concepts" >&2
    fail=1
  fi
done

for src in "$ROOT/nurbs"/*.mbt; do
  if grep -qE '@tgeo|@tycho\b|@t3d|@g2d|@ui\b|@vk|@shader|tycho_geometry|create_buffer|create_texture|PipelineDesc' "$src"; then
    echo "LAYERING: $(basename "$src") touches geometry/RHI/2d/ui (nurbs core must be math-only)" >&2
    fail=1
  fi
done

if [ "$fail" -ne 0 ]; then
  echo "3D LAYERING CHECK FAILED" >&2
  exit 1
fi
echo "3D LAYERING OK"
