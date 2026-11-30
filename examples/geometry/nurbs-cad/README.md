# nurbs-cad — headless NURBS library validation

End-to-end CAD workflow that exercises the [`tycho_nurbs`](../../../nurbs/README.md)
kernel and the [`tycho_nurbs_mesh`](../../../nurbs_mesh/README.md) adapter, asserting
geometric invariants at every stage. **No GPU** — runs on `native` / `wasm` / `js`.

## What it validates

| Stage | Checks |
|---|---|
| **2D profile** | circle offset radius, fillet tangent point, polygon boolean intersection area, trimmed-curve flatten |
| **3D construction** | circle arc length = 2π, extrude/revolve/sweep cylinder radius & height, loft plane |
| **Analysis** | closest-point projection, curve-curve intersection, BVH accelerated projection |
| **Meshing** | uniform tessellation vertex/triangle counts & bounds via the mesh adapter, adaptive tessellation, **OBJ export → re-import round-trip** |
| **CDT** | constrained Delaunay triangulation area coverage |

Prints `OK` only if every check passes (panics otherwise).

## Run

```bash
moon run --target native examples/geometry/nurbs-cad
moon run --target wasm   examples/geometry/nurbs-cad
moon run --target js     examples/geometry/nurbs-cad
```
