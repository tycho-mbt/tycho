// M3 foundation tests: 2D NURBS evaluation, approximate offset of a circle, and
// trimmed-curve domain restriction / validation.

///|
fn quarter_circle2() -> NurbsCurve2 raise {
  let k = kv3([0.0, 0.0, 0.0, 1.0, 1.0, 1.0])
  let pts : FixedArray[@f64.DVec2] = [
    @f64.DVec2::new(1.0, 0.0),
    @f64.DVec2::new(1.0, 1.0),
    @f64.DVec2::new(0.0, 1.0),
  ]
  let w : FixedArray[Double] = [1.0, 0.7071067811865476, 1.0]
  match NurbsCurve2::from_points_weights(2, k, pts, w) {
    Some(c) => c
    None => fail("2d quarter circle construction failed")
  }
}

test "2d quarter circle evaluation" {
  let c = quarter_circle2()
  let r = 0.7071067811865476
  need(c.point_at(0.0).unwrap().approx_eq(@f64.DVec2::new(1.0, 0.0), eps=1.0e-12), "start")
  need(c.point_at(0.5).unwrap().approx_eq(@f64.DVec2::new(r, r), eps=1.0e-12), "mid")
  need(c.point_at(1.0).unwrap().approx_eq(@f64.DVec2::new(0.0, 1.0), eps=1.0e-12), "end")
}

test "2d offset of a circle stays circular" {
  let c = quarter_circle2()
  // CCW circle: the left normal points inward, so a negative distance offsets
  // outward to radius 1.5.
  let off = c.offset(-0.5).unwrap()
  let us : FixedArray[Double] = [0.0, 0.25, 0.5, 0.75, 1.0]
  for i = 0; i < us.length(); i = i + 1 {
    let p = off.point_at(us[i]).unwrap()
    need((p.length() - 1.5).abs() < 0.02, "outward offset radius ~1.5")
  }
}

test "trimmed curve restricts the domain" {
  let c = quarter_circle2()
  let tc = TrimmedCurve2::new(c, [(0.0, 0.5)]).unwrap()
  need(tc.contains(0.25), "inside kept interval")
  need(!tc.contains(0.75), "outside kept interval")
  need(tc.point_at(0.25) is Some(_), "evaluates inside")
  need(tc.point_at(0.75) is None, "None outside")
  let polys = tc.flatten(samples=8)
  need(polys.length() == 1, "one polyline")
  need(polys[0].length() == 9, "9 samples")
}

test "trimmed curve rejects invalid intervals" {
  let c = quarter_circle2()
  need(TrimmedCurve2::new(c, [(0.5, 0.2)]) is None, "reversed interval")
  need(TrimmedCurve2::new(c, [(0.0, 0.6), (0.3, 0.9)]) is None, "overlapping")
  need(TrimmedCurve2::new(c, [(-0.1, 0.5)]) is None, "out of domain")
}
