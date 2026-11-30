# Tycho NURBS Mesh (`laplaceliu/tycho_nurbs_mesh`)

Optional **mesh adapter** for [`tycho_nurbs`](../nurbs/README.md) — the ports &
adapters boundary of the unconstrained design (D1).

The NURBS core is **math-only** and outputs a neutral, Double-precision
`Tessellation`. This adapter is the only place that knows about
`tycho_geometry::MeshData`; it down-casts `DVec3 -> Vec3` / `DVec2 -> Vec2` at the
boundary (the same "high-precision construction, down-cast for GPU upload" pattern
as `tycho_math/f64`).

- Render consumers (`tycho_3d`) depend on this adapter.
- Pure CAD / analysis / CNC / SVG consumers depend only on the math-only core.

Used by [`examples/nurbs/cad`](../examples/nurbs/cad/README.md) (headless
validation) and [`examples/nurbs/surfaces`](../examples/nurbs/surfaces/README.md)
(rendered NURBS gallery through `tycho_3d`).

## API

```moonbit
to_mesh_data(t : @nurbs.Tessellation) -> @tgeo.MeshData
surface_to_mesh(srf : @nurbs.NurbsSurface3, segs_u, segs_v) -> @tgeo.MeshData?
```

## Dependencies

`tycho_nurbs` + `tycho_geometry` + `tycho_math`. Zero third-party, zero C, all
targets (`native` / `wasm` / `js`).

## License

Apache-2.0.
