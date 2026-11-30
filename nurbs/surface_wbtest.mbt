// EXACT-layer surface tests: a bilinear plane, a rational cylinder patch (closed
// form x^2+y^2=1), radial normals, domain rejection and grid-size validation.

///|
fn plane_surface() -> NurbsSurface3 raise {
  let ku = kv3([0.0, 0.0, 1.0, 1.0])
  let kv = kv3([0.0, 0.0, 1.0, 1.0])
  let pts : FixedArray[@f64.DVec3] = [
    @f64.DVec3::new(0.0, 0.0, 0.0),
    @f64.DVec3::new(0.0, 1.0, 0.0),
    @f64.DVec3::new(1.0, 0.0, 0.0),
    @f64.DVec3::new(1.0, 1.0, 0.0),
  ]
  match NurbsSurface3::from_points(1, 1, ku, kv, pts) {
    Some(s) => s
    None => fail("plane surface construction failed")
  }
}

///|
fn cylinder_surface() -> NurbsSurface3 raise {
  let ku = kv3([0.0, 0.0, 0.0, 1.0, 1.0, 1.0])
  let kv = kv3([0.0, 0.0, 1.0, 1.0])
  let s = 0.7071067811865476
  let pts : FixedArray[@f64.DVec3] = [
    @f64.DVec3::new(1.0, 0.0, 0.0),
    @f64.DVec3::new(1.0, 0.0, 1.0),
    @f64.DVec3::new(1.0, 1.0, 0.0),
    @f64.DVec3::new(1.0, 1.0, 1.0),
    @f64.DVec3::new(0.0, 1.0, 0.0),
    @f64.DVec3::new(0.0, 1.0, 1.0),
  ]
  let w : FixedArray[Double] = [1.0, 1.0, s, s, 1.0, 1.0]
  match NurbsSurface3::from_points_weights(2, 1, ku, kv, pts, w) {
    Some(srf) => srf
    None => fail("cylinder surface construction failed")
  }
}

test "bilinear plane surface evaluation and normal" {
  let s = plane_surface()
  need(s.point_at(0.0, 0.0).unwrap().approx_eq(@f64.DVec3::new(0.0, 0.0, 0.0), eps=1.0e-12), "corner 00")
  need(s.point_at(1.0, 1.0).unwrap().approx_eq(@f64.DVec3::new(1.0, 1.0, 0.0), eps=1.0e-12), "corner 11")
  need(s.point_at(0.5, 0.5).unwrap().approx_eq(@f64.DVec3::new(0.5, 0.5, 0.0), eps=1.0e-12), "center")
  need(s.normal_at(0.5, 0.5).unwrap().approx_eq(@f64.DVec3::unit_z(), eps=1.0e-12), "plane normal +Z")
}

test "rational cylinder patch lies on the unit cylinder" {
  let s = cylinder_surface()
  let us : FixedArray[Double] = [0.0, 0.25, 0.5, 0.75, 1.0]
  for i = 0; i < us.length(); i = i + 1 {
    let p = s.point_at(us[i], 0.5).unwrap()
    need((p.x * p.x + p.y * p.y - 1.0).abs() < 1.0e-12, "on unit cylinder")
    need((p.z - 0.5).abs() < 1.0e-12, "z equals v")
  }
  let r = 0.7071067811865476
  need(s.point_at(0.5, 0.5).unwrap().approx_eq(@f64.DVec3::new(r, r, 0.5), eps=1.0e-12), "cylinder midpoint")
}

test "cylinder normal points radially outward" {
  let s = cylinder_surface()
  let r = 0.7071067811865476
  let n = s.normal_at(0.5, 0.5).unwrap()
  need(n.approx_eq(@f64.DVec3::new(r, r, 0.0), eps=1.0e-9), "radial normal")
}

test "surface out-of-domain returns None" {
  let s = plane_surface()
  need(s.point_at(-0.1, 0.5) is None, "u below domain")
  need(s.point_at(0.5, 1.1) is None, "v above domain")
}

test "surface constructor rejects grid size mismatch" {
  let ku = kv3([0.0, 0.0, 1.0, 1.0])
  let kv = kv3([0.0, 0.0, 1.0, 1.0])
  let pts : FixedArray[@f64.DVec3] = [
    @f64.DVec3::new(0.0, 0.0, 0.0),
    @f64.DVec3::new(1.0, 0.0, 0.0),
  ]
  need(NurbsSurface3::from_points(1, 1, ku, kv, pts) is None, "2 points but 2x2 grid needs 4")
}
