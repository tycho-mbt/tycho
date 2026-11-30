# nurbs/surfaces

A rendered NURBS CAD gallery. Five objects are built with the math-only
[`tycho_nurbs`](../../../nurbs/README.md) kernel, tessellated through the
[`tycho_nurbs_mesh`](../../../nurbs_mesh/README.md) adapter into `MeshData`, and
drawn with `tycho_3d` — PBR materials, a sun + ambient light, a procedural
environment, a ground plane, a wireframe overlay showing the tessellation, and an
interactive `OrbitCamera`.

Headless by default (render → readback → pixel/picking assertions → screenshot);
`--window` opens the interactive orbit view. `--screenshot <path>` writes the
verified 800x600 frame.

## What it proves

| Object | NURBS path | Checks |
|---|---|---|
| cylinder | `NurbsSurface3::extrude` of a rational circle | tessellation + wireframe overlay |
| vase | `NurbsSurface3::revolve` of a cubic silhouette | tessellation, picking target |
| tube | `NurbsSurface3::sweep` of a circle along a cubic path | tessellation |
| blade | `NurbsSurface3::loft` of three ruled sections | tessellation |
| **gear** | **2D `NurbsCurve2` profile** → `Shape2D` with a bore → beveled `extrude` | **2D NURBS point-at round-trip, rational 2D circle, 2D `offset`, `TrimmedCurve2::flatten`, ear-cut hole, beveled solid** |

The four tensor-product surfaces cover the 3D operators; the gear adds the whole
**2D NURBS → solid** path the surfaces do not touch: a degree-1 `NurbsCurve2`
through the gear vertices (with a `point_at` round-trip and `num_ctrlpts`/`degree`
introspection), an exact rational 2D circle for the bore, `NurbsCurve2::offset`,
`TrimmedCurve2::flatten`, and a `Shape2D` **with a hole** extruded with a bevel.

The headless run asserts every tessellated mesh is non-empty, the frame has lit
pixels, pixel-space picking returns the vase node, the gear's 2D-profile
assertions hold, and there are zero validation errors.

## Screenshot

![nurbs/surfaces screenshot](./screenshot.png)

## Run

```bash
# headless verification (default)
moon run --target native examples/nurbs/surfaces

# interactive orbit view
moon run --target native examples/nurbs/surfaces -- --window

# (re)generate the committed screenshot
moon build --target native examples/nurbs/surfaces
./_build/native/debug/build/laplaceliu/tycho_vulkan_examples/nurbs/surfaces/surfaces.exe --screenshot examples/nurbs/surfaces/screenshot.png
```

## Expected output

```text
[nurbs/surfaces] screenshot=examples/nurbs/surfaces/screenshot.png ok
[nurbs/surfaces] OK — 5 NURBS objects (extrude/revolve/sweep/loft + gear from a 2D NURBS profile with bore and bevel) tessellated to 4746 tris + wireframe + orbit + picking, 0 validation errors
```
