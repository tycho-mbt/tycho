// EXACT-layer constructor tests: extrude a circle into a cylinder, loft lines
// into a plane, and reject incompatible / insufficient curve sets.

///|
fn line_from(a : @f64.DVec3, b : @f64.DVec3) -> NurbsCurve3 raise {
  let k = kv3([0.0, 0.0, 1.0, 1.0])
  let pts : FixedArray[@f64.DVec3] = [a, b]
  match NurbsCurve3::from_points(1, k, pts) {
    Some(c) => c
    None => fail("line construction failed")
  }
}

test "extrude quarter circle forms a cylinder" {
  let c = quarter_circle()
  let s = NurbsSurface3::extrude(c, @f64.DVec3::new(0.0, 0.0, 1.0)).unwrap()
  let us : FixedArray[Double] = [0.0, 0.25, 0.5, 0.75, 1.0]
  for i = 0; i < us.length(); i = i + 1 {
    let p0 = s.point_at(us[i], 0.0).unwrap()
    let p1 = s.point_at(us[i], 1.0).unwrap()
    need((p0.x * p0.x + p0.y * p0.y - 1.0).abs() < 1.0e-12, "on unit cylinder")
    need((p1.z - 1.0).abs() < 1.0e-12, "extruded to z=1")
    need((p1.x - p0.x).abs() < 1.0e-12, "x unchanged by extrusion")
  }
  let r = 0.7071067811865476
  need(s.point_at(0.5, 0.5).unwrap().approx_eq(@f64.DVec3::new(r, r, 0.5), eps=1.0e-12), "cylinder midpoint")
}

test "loft two lines forms a plane" {
  let c0 = line_from(@f64.DVec3::new(0.0, 0.0, 0.0), @f64.DVec3::new(1.0, 0.0, 0.0))
  let c1 = line_from(@f64.DVec3::new(0.0, 0.0, 1.0), @f64.DVec3::new(1.0, 0.0, 1.0))
  let s = NurbsSurface3::loft([c0, c1]).unwrap()
  need(s.point_at(0.0, 0.0).unwrap().approx_eq(@f64.DVec3::new(0.0, 0.0, 0.0), eps=1.0e-12), "corner 00")
  need(s.point_at(1.0, 1.0).unwrap().approx_eq(@f64.DVec3::new(1.0, 0.0, 1.0), eps=1.0e-12), "corner 11")
  need(s.point_at(0.5, 0.5).unwrap().approx_eq(@f64.DVec3::new(0.5, 0.0, 0.5), eps=1.0e-12), "center")
}

test "loft rejects incompatible curves" {
  let c0 = line_from(@f64.DVec3::new(0.0, 0.0, 0.0), @f64.DVec3::new(1.0, 0.0, 0.0))
  let c1 = quarter_circle()
  need(NurbsSurface3::loft([c0, c1]) is None, "degree mismatch")
}

test "loft rejects a single curve" {
  need(NurbsSurface3::loft([quarter_circle()]) is None, "need >= 2 curves")
}

test "revolve a line into a full cylinder" {
  let pi = 3.141592653589793
  let profile = line_from(@f64.DVec3::new(1.0, 0.0, 0.0), @f64.DVec3::new(1.0, 0.0, 1.0))
  let s = NurbsSurface3::revolve(
    profile,
    @f64.DVec3::zero(),
    @f64.DVec3::unit_z(),
    2.0 * pi,
  ).unwrap()
  let us : FixedArray[Double] = [0.0, 0.5, 1.0]
  let vs : FixedArray[Double] = [0.0, 0.25, 0.5, 0.75, 1.0]
  for i = 0; i < us.length(); i = i + 1 {
    for j = 0; j < vs.length(); j = j + 1 {
      let p = s.point_at(us[i], vs[j]).unwrap()
      need((p.x * p.x + p.y * p.y - 1.0).abs() < 1.0e-10, "on unit cylinder")
      need((p.z - us[i]).abs() < 1.0e-10, "z follows profile")
    }
  }
}

test "revolve rejects zero angle and zero axis" {
  let pi = 3.141592653589793
  let profile = line_from(@f64.DVec3::new(1.0, 0.0, 0.0), @f64.DVec3::new(1.0, 0.0, 1.0))
  need(NurbsSurface3::revolve(profile, @f64.DVec3::zero(), @f64.DVec3::unit_z(), 0.0) is None, "zero angle")
  need(NurbsSurface3::revolve(profile, @f64.DVec3::zero(), @f64.DVec3::zero(), pi) is None, "zero axis")
}

test "sweep circle along a straight line forms a cylinder" {
  let profile = quarter_circle()
  let path = line_from(@f64.DVec3::new(0.0, 0.0, 0.0), @f64.DVec3::new(0.0, 0.0, 1.0))
  let s = NurbsSurface3::sweep(profile, path, samples=4).unwrap()
  let us : FixedArray[Double] = [0.0, 0.5, 1.0]
  let vs : FixedArray[Double] = [0.0, 0.5, 1.0]
  for i = 0; i < us.length(); i = i + 1 {
    for j = 0; j < vs.length(); j = j + 1 {
      let p = s.point_at(us[i], vs[j]).unwrap()
      need((p.x * p.x + p.y * p.y - 1.0).abs() < 1.0e-9, "on unit cylinder")
      need((p.z - vs[j]).abs() < 1.0e-9, "z follows path")
    }
  }
}
