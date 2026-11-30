# nurbs/surfaces

A rendered NURBS CAD gallery. Four surfaces are built with the math-only
[`tycho_nurbs`](../../../nurbs/README.md) kernel, tessellated through the
[`tycho_nurbs_mesh`](../../../nurbs_mesh/README.md) adapter into `MeshData`, and
drawn with `tycho_3d` — PBR materials, a sun + ambient light, a procedural
environment, a ground plane, a wireframe overlay showing the tessellation, and an
interactive `OrbitCamera`.

Headless by default (render → readback → pixel/picking assertions → screenshot);
`--window` opens the interactive orbit view. `--screenshot <path>` writes the
verified 800x600 frame.

## What it proves

| Surface | NURBS operator | Checks |
|---|---|---|
| cylinder | `extrude` of a rational circle | tessellation + wireframe overlay |
| vase | `revolve` of a cubic silhouette | tessellation, picking target |
| tube | `sweep` of a circle along a cubic path | tessellation |
| blade | `loft` of three ruled sections | tessellation |

The headless run asserts the four tessellated meshes are non-empty, the frame has
lit pixels, pixel-space picking returns the vase node, and there are zero
validation errors.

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
[nurbs/surfaces] OK — 4 NURBS surfaces (extrude/revolve/sweep/loft) tessellated to 3776 tris + wireframe + orbit + picking, 0 validation errors
```
