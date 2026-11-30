// EXACT-layer interpolation invariants: the curve must pass through every input
// point at its parameter (chord-length / uniform), with exact endpoints.

///|
fn chord_params(pts : FixedArray[@f64.DVec3]) -> FixedArray[Double] {
  let n = pts.length() - 1
  let uk : FixedArray[Double] = FixedArray::make(n + 1, 0.0)
  let mut total = 0.0
  for i = 1; i <= n; i = i + 1 {
    total = total + (pts[i] - pts[i - 1]).length()
  }
  for i = 1; i < n; i = i + 1 {
    uk[i] = uk[i - 1] + (pts[i] - pts[i - 1]).length() / total
  }
  uk[n] = 1.0
  uk
}

///|
fn sample_points() -> FixedArray[@f64.DVec3] raise {
  let qc = quarter_circle()
  let us : FixedArray[Double] = [0.0, 0.3, 0.6, 1.0]
  let pts : FixedArray[@f64.DVec3] = FixedArray::make(4, @f64.DVec3::zero())
  for i = 0; i < us.length(); i = i + 1 {
    pts[i] = qc.point_at(us[i]).unwrap()
  }
  pts
}

test "interpolation passes through points (chord length)" {
  let pts = sample_points()
  let c = NurbsCurve3::interpolate(pts, 3).unwrap()
  let uk = chord_params(pts)
  for i = 0; i < pts.length(); i = i + 1 {
    need(c.point_at(uk[i]).unwrap().approx_eq(pts[i], eps=1.0e-9), "passes through point")
  }
}

test "interpolation endpoints are exact" {
  let pts = sample_points()
  let c = NurbsCurve3::interpolate(pts, 3).unwrap()
  need(c.point_at(0.0).unwrap().approx_eq(pts[0], eps=1.0e-12), "start endpoint")
  need(c.point_at(1.0).unwrap().approx_eq(pts[3], eps=1.0e-12), "end endpoint")
}

test "interpolation with uniform parameterization" {
  let pts : FixedArray[@f64.DVec3] = [
    @f64.DVec3::new(0.0, 0.0, 0.0),
    @f64.DVec3::new(1.0, 2.0, 0.0),
    @f64.DVec3::new(3.0, -1.0, 0.0),
    @f64.DVec3::new(4.0, 0.0, 0.0),
  ]
  let c = NurbsCurve3::interpolate(pts, 3, param=Uniform).unwrap()
  let n = pts.length() - 1
  for i = 0; i <= n; i = i + 1 {
    let u = i.to_double() / n.to_double()
    need(c.point_at(u).unwrap().approx_eq(pts[i], eps=1.0e-9), "uniform pass-through")
  }
}

test "interpolation with centripetal parameterization" {
  let pts = sample_points()
  let c = NurbsCurve3::interpolate(pts, 3, param=Centripetal).unwrap()
  let n = pts.length() - 1
  let uk : FixedArray[Double] = FixedArray::make(n + 1, 0.0)
  let mut total = 0.0
  for i = 1; i <= n; i = i + 1 {
    total = total + (pts[i] - pts[i - 1]).length().sqrt()
  }
  for i = 1; i < n; i = i + 1 {
    uk[i] = uk[i - 1] + (pts[i] - pts[i - 1]).length().sqrt() / total
  }
  uk[n] = 1.0
  for i = 0; i <= n; i = i + 1 {
    need(c.point_at(uk[i]).unwrap().approx_eq(pts[i], eps=1.0e-9), "centripetal pass-through")
  }
}

test "interpolation rejects too few points" {
  let pts : FixedArray[@f64.DVec3] = [
    @f64.DVec3::new(0.0, 0.0, 0.0),
    @f64.DVec3::new(1.0, 1.0, 0.0),
  ]
  need(NurbsCurve3::interpolate(pts, 3) is None, "degree 3 needs >= 4 points")
}
