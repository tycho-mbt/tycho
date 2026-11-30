# Tycho NURBS (`laplaceliu/tycho_nurbs`)

Zero-dependency, pure-MoonBit B-spline / NURBS kernel. Built on the
**unconstrained design** (see `roadmap/nurbs-design-comparison.md` in the
meta-repo), not the ADR-004 organization-constrained variant.

## Architecture

| Principle | What it means here |
|---|---|
| **D1 — math-only core** | This module depends only on `tycho_math` (root + `f64`). It outputs *parametric* data (points, derivatives). A separate, optional mesh adapter (`tycho_nurbs_mesh`, future) will convert tessellation to `tycho_geometry::MeshData`; the kernel never knows about meshes. |
| **D2 — generic B-spline + rational projection** | Every evaluation/derivative algorithm is written once against `VecSpace[V]` (`vecspace.mbt`) and instantiated for `DVec2/3/4`. A NURBS curve is the perspective projection of a homogeneous `DVec4` B-spline; the rational division happens only at the projection boundary (`curve.mbt`). |
| **D3 — exact / approximate split** | `knot.mbt`, `bspline.mbt`, `curve.mbt`, `operations.mbt` are the **exact** layer: polynomial/rational identities with **no tolerance parameter**. `removal.mbt` (knot removal) is the first **approximate** operation: tolerance-driven, tested by residuals. Future `fit`/`intersect`/`closest` join this layer. |
| **D4 — batch hot path** | `BSpline::evaluate_many` / `NurbsCurve3::evaluate_many` walk sorted parameters with a monotonically advancing knot span, amortizing span search for tessellation and arc-length sweeps. |

## Current status — M0 + M1 + M2 + M3 complete

Implemented and tested (90 tests, green on `native` / `wasm` / `js`):

- `KnotVector` — validated non-decreasing knot vector; `find_span` (A2.1),
  `basis_funs` (A2.2), `ders_basis_funs` (A2.3), `multiplicity`.
- `BSpline[V]` — generic affine kernel: `evaluate`, `evaluate_many` (batch),
  `evaluate_derivatives`.
- `NurbsCurve3` — homogeneous storage, `from_points` / `from_points_weights`,
  `point_at`, `evaluate_many`, rational `derivatives` (A4.2), point/weight views.
- **Exact knot/degree operations** (`operations.mbt`): `insert_knot` (A5.1),
  `split`, `decompose_bezier`, `degree_elevate` (Eq 5.36 + knot removal).
- **Approximate knot removal** (`removal.mbt`): `remove_knot` (A5.8), tolerance-driven.
- **Arc length** (`arclength.mbt`): `arc_length` (self-contained Gauss–Legendre
  quadrature, span-by-span) and `arc_length_parameter` (monotone bisection inversion).
- **Global interpolation** (`interpolation.mbt`): `interpolate` (A9.1) with
  uniform / chord-length / centripetal parameterization.
- **Degree reduction** (`reduction.mbt`): `degree_reduce` (Eqs 5.41/5.42), approximate.
- **Internal linalg** (`linalg.mbt`, private): dense `DMat` + LU (partial pivoting)
  and Householder QR least-squares — not a public general-purpose library.
- **`NurbsSurface3`** (`surface.mbt`): tensor-product homogeneous grid,
  `point_at` (A4.3) and analytic `normal_at` (A4.4 first partials).
- **Surface constructors** (`construct.mbt`): `extrude`, `loft`, `revolve`
  (rational arcs), `sweep` (parallel-transport frames).
- **Least-squares fitting** (`fitting.mbt`): `NurbsCurve3::fit` (Eq 9.63/9.67 via
  QR) and `NurbsSurface3::fit` (separable u/v curve fits).
- **Tessellation** (`tessellate.mbt`): neutral Double-precision `Tessellation`
  output, uniform (`tessellate`) and crack-free curvature-adaptive
  (`tessellate_adaptive`) modes, CCW winding, analytic normals. The optional
  [`tycho_nurbs_mesh`](../nurbs_mesh/README.md) adapter converts it to `MeshData`.
- **BFGS minimizer** (`minimize.mbt`, private): verb `Minimizer.hx` port (Armijo
  line search + inverse-Hessian update) with a numerical-gradient fallback.
- **Closest-point projection** (`closest.mbt`): curve / surface
  `closest_parameter` / `closest_point` (coarse sampling + BFGS, analytic gradients).
- **Intersection** (`intersect.mbt`): `intersect_curves`, `intersect_curve_surface`,
  `intersect_surfaces` via multi-start BFGS distance minimization + dedup.
- **Curve BVH** (`bvh.mbt`): `build_bvh` (recursive split, control-point boxes) and
  `CurveBvh::closest_point` with box-distance pruning.
- **M3 — `NurbsCurve2`** (`curve2.mbt`): 2D curves as homogeneous `DVec3(x*w,y*w,w)`,
  reusing the generic kernel; `fitting2.mbt` (2D QR fit), `offset.mbt` (sample +
  left-normal displacement + re-fit), `trim.mbt` (`TrimmedCurve2` intervals/flatten).
- **M3 — fillet** (`fillet.mbt`): `fillet_corner` tangent arc (exact rational NURBS).
- **M3 — boolean** (`boolean.mbt`): `point_in_polygon`, `clip_convex`
  (Sutherland–Hodgman), `boolean_polygons` (Greiner–Hormann union/intersection/difference).
- **M3 — CDT** (`cdt.mbt`): `cdt` constrained Delaunay triangulation (Bowyer–Watson
  + constraint-edge flip recovery).

Verified invariants: basis partition of unity & non-negativity, span correctness,
the **exact rational quarter circle**, batch == single-point equivalence,
weight-scale invariance, tangent direction, out-of-domain rejection;
insert/split/decompose/degree-elevate **preserve the curve pointwise**;
insert→remove and elevate→reduce round-trips; Bézier segment structure;
arc length closed forms (quarter circle = π/2, line = endpoint distance) and
additivity; interpolation passes through every input point; surface closed forms
(bilinear plane, rational cylinder patch x²+y²=1) and radial normals;
tessellation grid counts, CCW winding consistent with the normal; constructors
(extrude/revolve/sweep circle→cylinder, loft lines→plane); fitting (collinear→exact
line, circle approximation residual, plane grid reproduction); adaptive
tessellation (flat stays coarse, curved refines, tighter tol → more vertices);
BFGS on quadratics; projection onto circle/cylinder; intersection (crossing lines,
line piercing plane, two planes); BVH closest point matches direct projection and
root bounds contain the curve; 2D quarter-circle evaluation, circular offset,
trimmed-domain restriction; right-angle fillet tangent arc; polygon boolean
union/intersection/difference areas; CDT area coverage, constraint recovery and
interior points.

### Not yet implemented (refinements)

All planned milestones (M0–M3) are complete. Possible future refinements:
surface-surface intersection curve tracing (marching), surface BVH, rational
fitting/interpolation, trimmed-surface tessellation wiring CDT to the mesh adapter.

## Examples

- [`examples/nurbs/cad`](../examples/nurbs/cad/README.md) — headless end-to-end
  CAD validation of the kernel and mesh adapter
  (`moon run --target native examples/nurbs/cad`).
- [`examples/nurbs/surfaces`](../examples/nurbs/surfaces/README.md) — a rendered
  NURBS CAD gallery (extrude / revolve / sweep / loft) with an interactive
  `OrbitCamera` (`moon run --target native examples/nurbs/surfaces -- --window`).

## Performance & D2 validation

The generic `VecSpace[V]` kernel (design D2) was benchmarked against a hand-written
concrete `DVec4` sweep (`bench_wbtest.mbt`, `moon bench -p nurbs --target native
--release`). With scratch buffers reused, generic and concrete are equal (~138 µs
for a 10k-point sweep): **MoonBit monomorphizes the generics — trait dispatch is
zero-cost**, so the D2 architectural bet is validated.

The benchmark also exposed that the batch evaluator's original per-point
allocation in `basis_funs` (not generics) cost ~2.4x; `BSpline::evaluate_many` now
reuses basis scratch buffers and is ~2.2x faster.

## Layout

```text
nurbs/
├── vecspace.mbt   # VecSpace trait (+ norm) + DVec2/3/4 impls + vlerp/vcombine/vdistance (D2)
├── knot.mbt       # EXACT: KnotVector, span, basis, derivative basis
├── bspline.mbt    # EXACT: generic BSpline[V], evaluate / evaluate_many / derivatives
├── curve.mbt      # EXACT: NurbsCurve3 rational projection
├── operations.mbt # EXACT: insert_knot / split / decompose_bezier / degree_elevate
├── removal.mbt    # APPROX: remove_knot (A5.8, tolerance-driven)
├── arclength.mbt  # EXACT: arc_length (Gauss–Legendre) / arc_length_parameter
├── interpolation.mbt # EXACT: global interpolation (A9.1, 3 parameterizations)
├── reduction.mbt  # APPROX: degree_reduce (Eqs 5.41/5.42)
├── linalg.mbt     # INTERNAL (private): DMat + LU + QR least-squares, not public API
├── surface.mbt    # EXACT: NurbsSurface3 tensor product, point_at / normal_at
├── construct.mbt  # EXACT: extrude / loft / revolve / sweep
├── fitting.mbt    # APPROX: least-squares curve / surface fit (QR)
├── tessellate.mbt # EXACT: neutral Tessellation, uniform + adaptive (math-only)
├── minimize.mbt   # INTERNAL (private): BFGS + numerical gradient (verb port)
├── closest.mbt    # APPROX: curve / surface closest-point projection
├── intersect.mbt  # APPROX: curve / curve-surface / surface-surface intersection
├── bvh.mbt        # APPROX: curve BVH (split + control-point boxes) + pruning query
├── curve2.mbt     # EXACT: NurbsCurve2 (homogeneous DVec3), reuses generic kernel
├── fitting2.mbt   # APPROX: 2D least-squares fit (QR)
├── offset.mbt     # APPROX: 2D curve offset (sample + normal + re-fit)
├── trim.mbt       # EXACT: TrimmedCurve2 (intervals / contains / flatten)
├── fillet.mbt     # EXACT: fillet_corner tangent arc (rational NURBS)
├── boolean.mbt    # CG: point-in-polygon / convex clip / Greiner–Hormann boolean
├── cdt.mbt        # CG: constrained Delaunay triangulation (Bowyer–Watson + flips)
├── *_wbtest.mbt   # invariant + closed-form tests
└── moon.mod       # deps: tycho_math only
```

## Build & test

```bash
moon check -p nurbs
moon test  -p nurbs --target wasm    # pure MoonBit, no C toolchain needed
moon test  -p nurbs --target js
moon test  -p nurbs --target native  # needs a C99 cc (see ../setup-linux.sh / .toolchain)
```

## License

Apache-2.0. Algorithmic references (curvo / verb / geomdl) are MIT; see `NOTICE`.
