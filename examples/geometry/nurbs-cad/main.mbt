// geometry/nurbs-cad — headless end-to-end validation of the Tycho NURBS library.
//
// Builds a small CAD workflow (2D profile design -> 3D construction -> analysis
// -> meshing -> OBJ round-trip -> CDT) and asserts geometric invariants at each
// stage. No GPU and no window: a pure-computation coverage example (takes no
// flags, per examples/README.md section 1). Prints one result line (section 3).
//
// Run: moon run --target native examples/geometry/nurbs-cad

///|
priv struct Stats {
  mut total : Int
  mut passed : Int
}

///|
fn check(st : Stats, name : StringView, cond : Bool) -> Bool {
  st.total = st.total + 1
  if cond {
    st.passed = st.passed + 1
    println("  [ok] \{name}")
  } else {
    println("  [bad] \{name}")
  }
  cond
}

///|
fn kv(knots : FixedArray[Double]) -> @nurbs.KnotVector {
  match @nurbs.KnotVector::new(knots) {
    Some(k) => k
    None => panic()
  }
}

///|
fn approx(a : Double, b : Double, eps : Double) -> Bool {
  (a - b).abs() < eps
}

///|
/// Full circle as a rational quadratic NURBS curve (9 control points, 4 arcs).
fn circle3(radius : Double) -> @nurbs.NurbsCurve3 {
  let k = kv([0.0, 0.0, 0.0, 0.25, 0.25, 0.5, 0.5, 0.75, 0.75, 1.0, 1.0, 1.0])
  let r = radius
  let w = 0.7071067811865476
  let pts : FixedArray[@f64.DVec3] = [
    @f64.DVec3::new(r, 0.0, 0.0),
    @f64.DVec3::new(r, r, 0.0),
    @f64.DVec3::new(0.0, r, 0.0),
    @f64.DVec3::new(-r, r, 0.0),
    @f64.DVec3::new(-r, 0.0, 0.0),
    @f64.DVec3::new(-r, -r, 0.0),
    @f64.DVec3::new(0.0, -r, 0.0),
    @f64.DVec3::new(r, -r, 0.0),
    @f64.DVec3::new(r, 0.0, 0.0),
  ]
  let weights : FixedArray[Double] = [1.0, w, 1.0, w, 1.0, w, 1.0, w, 1.0]
  match @nurbs.NurbsCurve3::from_points_weights(2, k, pts, weights) {
    Some(c) => c
    None => panic()
  }
}

///|
fn line3(a : @f64.DVec3, b : @f64.DVec3) -> @nurbs.NurbsCurve3 {
  let k = kv([0.0, 0.0, 1.0, 1.0])
  let pts : FixedArray[@f64.DVec3] = [a, b]
  match @nurbs.NurbsCurve3::from_points(1, k, pts) {
    Some(c) => c
    None => panic()
  }
}

///|
fn poly_area(poly : Array[@f64.DVec2]) -> Double {
  let mut s = 0.0
  let n = poly.length()
  let mut j = n - 1
  for i = 0; i < n; i = i + 1 {
    s = s + poly[j].x * poly[i].y - poly[i].x * poly[j].y
    j = i
  }
  (s * 0.5).abs()
}

///|
fn section_2d(st : Stats) -> Bool {
  println("[2D profile design]")
  let mut ok = true
  let k = kv([0.0, 0.0, 0.0, 1.0, 1.0, 1.0])
  let pts : FixedArray[@f64.DVec2] = [
    @f64.DVec2::new(1.0, 0.0),
    @f64.DVec2::new(1.0, 1.0),
    @f64.DVec2::new(0.0, 1.0),
  ]
  let w : FixedArray[Double] = [1.0, 0.7071067811865476, 1.0]
  let qc = match @nurbs.NurbsCurve2::from_points_weights(2, k, pts, w) {
    Some(c) => c
    None => panic()
  }
  // Offset outward (CCW left normal points inward, so negative distance).
  let off = qc.offset(-0.5).unwrap()
  let r = off.point_at(0.5).unwrap().length()
  ok = check(st, "offset circle radius ~1.5", approx(r, 1.5, 0.02)) && ok
  // Fillet a right angle.
  let arc = @nurbs.fillet_corner(
    @f64.DVec2::new(1.0, 0.0),
    @f64.DVec2::new(0.0, 0.0),
    @f64.DVec2::new(0.0, 1.0),
    0.5,
  ).unwrap()
  let t0 = arc.point_at(0.0).unwrap()
  ok = check(st, "fillet tangent point (0.5,0)", t0.approx_eq(@f64.DVec2::new(0.5, 0.0), eps=1.0e-9)) && ok
  // Boolean: two overlapping squares, intersection area 1.
  let sa : Array[@f64.DVec2] = [
    @f64.DVec2::new(0.0, 0.0), @f64.DVec2::new(2.0, 0.0),
    @f64.DVec2::new(2.0, 2.0), @f64.DVec2::new(0.0, 2.0),
  ]
  let sb : Array[@f64.DVec2] = [
    @f64.DVec2::new(1.0, 1.0), @f64.DVec2::new(3.0, 1.0),
    @f64.DVec2::new(3.0, 3.0), @f64.DVec2::new(1.0, 3.0),
  ]
  let inter = @nurbs.boolean_polygons(sa, sb, Intersection)
  let mut area = 0.0
  for i = 0; i < inter.length(); i = i + 1 {
    area = area + poly_area(inter[i])
  }
  ok = check(st, "boolean intersection area 1", approx(area, 1.0, 1.0e-6)) && ok
  // Trimmed curve flatten.
  let tc = @nurbs.TrimmedCurve2::new(qc, [(0.0, 0.5)]).unwrap()
  let polys = tc.flatten(samples=8)
  ok = check(st, "trimmed flatten 1x9", polys.length() == 1 && polys[0].length() == 9) && ok
  ok
}

///|
fn section_surfaces(st : Stats) -> Bool {
  println("[3D construction]")
  let mut ok = true
  let pi = 3.141592653589793
  let circle = circle3(1.0)
  let len = circle.arc_length().unwrap()
  ok = check(st, "circle arc length 2pi", approx(len, 2.0 * pi, 1.0e-6)) && ok
  // Extrude circle -> cylinder height 2.
  let cyl = @nurbs.NurbsSurface3::extrude(circle, @f64.DVec3::new(0.0, 0.0, 2.0)).unwrap()
  let p = cyl.point_at(0.0, 0.5).unwrap()
  ok = check(st, "extrude cylinder radius 1", approx(p.x * p.x + p.y * p.y, 1.0, 1.0e-9)) && ok
  ok = check(st, "extrude cylinder height", approx(p.z, 1.0, 1.0e-9)) && ok
  // Revolve a radial line -> cylinder of radius 1.
  let profile = line3(@f64.DVec3::new(1.0, 0.0, 0.0), @f64.DVec3::new(1.0, 0.0, 1.0))
  let rev = @nurbs.NurbsSurface3::revolve(
    profile, @f64.DVec3::zero(), @f64.DVec3::unit_z(), 2.0 * pi,
  ).unwrap()
  let rp = rev.point_at(0.5, 0.25).unwrap()
  ok = check(st, "revolve cylinder radius 1", approx(rp.x * rp.x + rp.y * rp.y, 1.0, 1.0e-8)) && ok
  // Sweep circle along a straight path -> tube.
  let path = line3(@f64.DVec3::new(0.0, 0.0, 0.0), @f64.DVec3::new(0.0, 0.0, 3.0))
  let tube = @nurbs.NurbsSurface3::sweep(circle, path, samples=4).unwrap()
  let tp = tube.point_at(0.0, 0.5).unwrap()
  ok = check(st, "sweep tube radius 1", approx(tp.x * tp.x + tp.y * tp.y, 1.0, 1.0e-6)) && ok
  // Loft two lines -> plane.
  let l0 = line3(@f64.DVec3::new(0.0, 0.0, 0.0), @f64.DVec3::new(1.0, 0.0, 0.0))
  let l1 = line3(@f64.DVec3::new(0.0, 0.0, 1.0), @f64.DVec3::new(1.0, 0.0, 1.0))
  let loft = @nurbs.NurbsSurface3::loft([l0, l1]).unwrap()
  let lp = loft.point_at(0.5, 0.5).unwrap()
  ok = check(st, "loft plane center", lp.approx_eq(@f64.DVec3::new(0.5, 0.0, 0.5), eps=1.0e-9)) && ok
  ok
}

///|
fn section_analysis(st : Stats) -> Bool {
  println("[analysis: projection / intersection]")
  let mut ok = true
  let circle = circle3(1.0)
  let cp = circle.closest_point(@f64.DVec3::new(2.0, 0.0, 0.0)).unwrap()
  ok = check(st, "closest point on circle", cp.approx_eq(@f64.DVec3::new(1.0, 0.0, 0.0), eps=1.0e-5)) && ok
  // Intersect two crossing lines at (1,1,0).
  let c1 = line3(@f64.DVec3::new(0.0, 0.0, 0.0), @f64.DVec3::new(2.0, 2.0, 0.0))
  let c2 = line3(@f64.DVec3::new(0.0, 2.0, 0.0), @f64.DVec3::new(2.0, 0.0, 0.0))
  let xs = @nurbs.intersect_curves(c1, c2)
  let mut found = false
  for i = 0; i < xs.length(); i = i + 1 {
    let (u, v) = xs[i]
    if approx(u, 0.5, 1.0e-3) && approx(v, 0.5, 1.0e-3) {
      found = true
    }
  }
  ok = check(st, "curve-curve intersection", found) && ok
  // BVH closest point agrees with direct.
  let bvh = circle.build_bvh()
  let bp = bvh.closest_point(@f64.DVec3::new(0.0, 2.0, 0.0)).unwrap()
  ok = check(st, "bvh closest point (0,1,0)", bp.approx_eq(@f64.DVec3::new(0.0, 1.0, 0.0), eps=1.0e-5)) && ok
  ok
}

///|
fn obj_string(mesh : @tgeo.MeshData) -> String {
  let mut s = "# Tycho NURBS CAD export\n"
  let pos = mesh.positions()
  for i = 0; i < pos.length(); i = i + 1 {
    s = s + "v \{pos[i].x} \{pos[i].y} \{pos[i].z}\n"
  }
  let idx = mesh.indices()
  let mut t = 0
  while t + 2 < idx.length() {
    let a = idx[t].reinterpret_as_int() + 1
    let b = idx[t + 1].reinterpret_as_int() + 1
    let c = idx[t + 2].reinterpret_as_int() + 1
    s = s + "f \{a} \{b} \{c}\n"
    t = t + 3
  }
  s
}

///|
fn section_mesh(st : Stats) -> Bool {
  println("[meshing + OBJ round-trip]")
  let mut ok = true
  let circle = circle3(1.0)
  let cyl = @nurbs.NurbsSurface3::extrude(circle, @f64.DVec3::new(0.0, 0.0, 2.0)).unwrap()
  let mesh = @nmesh.surface_to_mesh(cyl, 24, 4).unwrap()
  ok = check(st, "mesh vertex count 125", mesh.vertex_count() == 125) && ok
  ok = check(st, "mesh triangle count 192", mesh.triangle_count() == 192) && ok
  let bounds = mesh.bounds()
  ok = check(st, "mesh bounds z in [0,2]", approx(bounds.min.z.to_double(), 0.0, 1.0e-5) && approx(bounds.max.z.to_double(), 2.0, 1.0e-5)) && ok
  let adapt = cyl.tessellate_adaptive(chord_tol=1.0e-2).unwrap()
  ok = check(st, "adaptive tessellation non-empty", adapt.positions.length() > 4) && ok
  // OBJ round-trip: export then re-import; parse_obj expands to non-indexed.
  let obj = obj_string(mesh)
  let reimported = @tgeo.parse_obj_text(obj)
  ok = check(st, "obj round-trip one mesh", reimported.length() == 1) && ok
  if reimported.length() == 1 {
    let (_, m2) = reimported[0]
    ok = check(st, "obj round-trip vertices (non-indexed)", m2.vertex_count() == m2.triangle_count() * 3) && ok
    ok = check(st, "obj round-trip triangle count", m2.triangle_count() == mesh.triangle_count()) && ok
  }
  ok
}

///|
fn section_cdt(st : Stats) -> Bool {
  println("[constrained Delaunay triangulation]")
  let mut ok = true
  let pts : Array[@f64.DVec2] = [
    @f64.DVec2::new(0.0, 0.0), @f64.DVec2::new(2.0, 0.0),
    @f64.DVec2::new(2.0, 2.0), @f64.DVec2::new(0.0, 2.0),
    @f64.DVec2::new(1.0, 1.0),
  ]
  let tris = @nurbs.cdt(pts, [(0, 2)])
  let mut area = 0.0
  for i = 0; i < tris.length(); i = i + 1 {
    let (a, b, c) = tris[i]
    area = area + ((pts[b] - pts[a]).cross(pts[c] - pts[a])).abs() * 0.5
  }
  ok = check(st, "cdt covers area 4", approx(area, 4.0, 1.0e-9)) && ok
  ok
}

///|
fn main {
  let st : Stats = { total: 0, passed: 0 }
  let a = section_2d(st)
  let b = section_surfaces(st)
  let c = section_analysis(st)
  let d = section_mesh(st)
  let e = section_cdt(st)
  if a && b && c && d && e {
    println(
      "[geometry/nurbs-cad] OK — \{st.passed}/\{st.total} geometric checks: 2D offset/fillet/boolean/trim, circle arc length, extrude/revolve/sweep/loft, projection/intersection/BVH, tessellation + OBJ round-trip, CDT",
    )
  } else {
    println("[geometry/nurbs-cad] FAIL — \{st.passed}/\{st.total} geometric checks passed")
    panic()
  }
}
