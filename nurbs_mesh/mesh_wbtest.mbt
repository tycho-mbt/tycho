// Adapter tests: the Double tessellation down-casts to a Float MeshData with
// correct counts, positions and normals; invalid segments propagate None.

///|
fn need(cond : Bool, what : StringView) -> Unit raise {
  if !cond {
    fail(what)
  }
}

///|
fn kv(knots : FixedArray[Double]) -> @nurbs.KnotVector raise {
  match @nurbs.KnotVector::new(knots) {
    Some(k) => k
    None => fail("invalid knot vector")
  }
}

///|
fn plane() -> @nurbs.NurbsSurface3 raise {
  let ku = kv([0.0, 0.0, 1.0, 1.0])
  let kvv = kv([0.0, 0.0, 1.0, 1.0])
  let pts : FixedArray[@f64.DVec3] = [
    @f64.DVec3::new(0.0, 0.0, 0.0),
    @f64.DVec3::new(0.0, 1.0, 0.0),
    @f64.DVec3::new(1.0, 0.0, 0.0),
    @f64.DVec3::new(1.0, 1.0, 0.0),
  ]
  match @nurbs.NurbsSurface3::from_points(1, 1, ku, kvv, pts) {
    Some(s) => s
    None => fail("plane construction failed")
  }
}

test "surface_to_mesh produces a Float MeshData" {
  let srf = plane()
  let mesh = surface_to_mesh(srf, 2, 2).unwrap()
  need(mesh.vertex_count() == 9, "9 vertices")
  need(mesh.triangle_count() == 8, "8 triangles")
  need(mesh.positions()[4].approx_eq(@tmath.Vec3::new(0.5, 0.5, 0.0)), "center vertex")
  need(mesh.normals()[0].approx_eq(@tmath.Vec3::unit_z()), "normal +Z")
}

test "surface_to_mesh rejects invalid segments" {
  let srf = plane()
  need(surface_to_mesh(srf, 0, 2) is None, "segs_u >= 1")
}
