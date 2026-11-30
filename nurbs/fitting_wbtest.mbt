// APPROXIMATE-layer fitting tests: collinear data gives an exact line, a circle
// is approximated with small residual and fixed endpoints, a plane grid is
// reproduced by surface fitting, and invalid sizes are rejected.

test "fit collinear points gives an exact line" {
  let pts : FixedArray[@f64.DVec3] = [
    @f64.DVec3::new(0.0, 0.0, 0.0),
    @f64.DVec3::new(1.0, 1.0, 0.0),
    @f64.DVec3::new(2.0, 2.0, 0.0),
    @f64.DVec3::new(3.0, 3.0, 0.0),
  ]
  let c = NurbsCurve3::fit(pts, 1, num_cpts=2).unwrap()
  need(c.point_at(0.0).unwrap().approx_eq(@f64.DVec3::new(0.0, 0.0, 0.0), eps=1.0e-9), "start")
  need(c.point_at(1.0).unwrap().approx_eq(@f64.DVec3::new(3.0, 3.0, 0.0), eps=1.0e-9), "end")
  need(c.point_at(0.5).unwrap().approx_eq(@f64.DVec3::new(1.5, 1.5, 0.0), eps=1.0e-9), "midpoint")
}

test "fit approximates a circle with few control points" {
  let qc = quarter_circle()
  let pts : FixedArray[@f64.DVec3] = FixedArray::make(9, @f64.DVec3::zero())
  for i = 0; i < 9; i = i + 1 {
    pts[i] = qc.point_at(i.to_double() / 8.0).unwrap()
  }
  let c = NurbsCurve3::fit(pts, 3, num_cpts=6).unwrap()
  let uk = chord_params(pts)
  let mut maxres = 0.0
  for i = 0; i < pts.length(); i = i + 1 {
    let res = (c.point_at(uk[i]).unwrap() - pts[i]).length()
    if res > maxres {
      maxres = res
    }
  }
  need(maxres < 0.02, "circle fit residual small")
  need(c.point_at(0.0).unwrap().approx_eq(pts[0], eps=1.0e-9), "start fixed")
  need(c.point_at(1.0).unwrap().approx_eq(pts[8], eps=1.0e-9), "end fixed")
}

test "surface fit reproduces a plane grid" {
  let pts : FixedArray[@f64.DVec3] = FixedArray::make(16, @f64.DVec3::zero())
  for l = 0; l < 4; l = l + 1 {
    for i = 0; i < 4; i = i + 1 {
      pts[l * 4 + i] = @f64.DVec3::new(i.to_double() / 3.0, l.to_double() / 3.0, 0.0)
    }
  }
  let s = NurbsSurface3::fit(pts, 4, 4, 2, 2).unwrap()
  need(s.point_at(0.5, 0.5).unwrap().approx_eq(@f64.DVec3::new(0.5, 0.5, 0.0), eps=1.0e-8), "plane center")
  need(s.point_at(0.0, 0.0).unwrap().approx_eq(@f64.DVec3::new(0.0, 0.0, 0.0), eps=1.0e-8), "plane corner")
}

test "fit rejects invalid sizes" {
  let pts : FixedArray[@f64.DVec3] = [
    @f64.DVec3::new(0.0, 0.0, 0.0),
    @f64.DVec3::new(1.0, 0.0, 0.0),
  ]
  need(NurbsCurve3::fit(pts, 3) is None, "degree 3 needs >= 4 points")
}
