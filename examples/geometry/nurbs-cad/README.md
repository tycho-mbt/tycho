# geometry/nurbs-cad

Headless end-to-end validation of the [`tycho_nurbs`](../../../nurbs/README.md)
kernel and the [`tycho_nurbs_mesh`](../../../nurbs_mesh/README.md) adapter. It
builds a small CAD workflow and asserts geometric invariants at every stage.

This is a **pure-computation coverage example**: no GPU, no window, no screenshot,
and no CLI flags (per `examples/README.md` section 1, like the raw coverage suites).
It runs on `native`, `wasm` and `js`.

## What it proves

| Stage | Checks |
|---|---|
| 2D profile | circle offset radius, fillet tangent point, polygon boolean intersection area, trimmed-curve flatten |
| 3D construction | circle arc length = 2π, extrude / revolve / sweep cylinder radius & height, loft plane |
| Analysis | closest-point projection, curve-curve intersection, BVH accelerated projection |
| Meshing | uniform tessellation vertex / triangle counts & bounds via the mesh adapter, adaptive tessellation, OBJ export → re-import round-trip |
| CDT | constrained Delaunay triangulation area coverage |

## Run

```bash
moon run --target native examples/geometry/nurbs-cad
moon run --target wasm   examples/geometry/nurbs-cad
moon run --target js     examples/geometry/nurbs-cad
```

## Expected output

Per-check `[ok]` lines, then exactly one result line:

```text
[geometry/nurbs-cad] OK — 21/21 geometric checks: 2D offset/fillet/boolean/trim, circle arc length, extrude/revolve/sweep/loft, projection/intersection/BVH, tessellation + OBJ round-trip, CDT
```

A failed check prints `[geometry/nurbs-cad] FAIL — …` and exits non-zero.
