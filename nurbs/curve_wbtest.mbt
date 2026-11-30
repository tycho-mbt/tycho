// EXACT-layer curve tests: linear interpolation, the exact rational quarter
// circle, batch == single-point equivalence, weight-scale invariance, and
// tangent direction. The quarter circle is a closed-form check (no fixture).

///|
fn kv3(knots : FixedArray[Double]) -> KnotVector raise {
  match KnotVector::new(knots) {
    Some(k) => k
    None => fail("invalid knot vector in test")
  }
}

///|
fn quarter_circle() -> NurbsCurve3 raise {
  let k = kv3([0.0, 0.0, 0.0, 1.0, 1.0, 1.0])
  let pts : FixedArray[@f64.DVec3] = [
    @f64.DVec3::new(1.0, 0.0, 0.0),
    @f64.DVec3::new(1.0, 1.0, 0.0),
    @f64.DVec3::new(0.0, 1.0, 0.0),
  ]
  let w : FixedArray[Double] = [1.0, 0.7071067811865476, 1.0]
  match NurbsCurve3::from_points_weights(2, k, pts, w) {
    Some(c) => c
    None => fail("quarter circle construction failed")
  }
}

test "linear B-spline interpolates endpoints and midpoint" {
  let k = kv3([0.0, 0.0, 1.0, 1.0])
  let pts : FixedArray[@f64.DVec3] = [
    @f64.DVec3::new(0.0, 0.0, 0.0),
    @f64.DVec3::new(2.0, 4.0, 6.0),
  ]
  let c = match NurbsCurve3::from_points(1, k, pts) {
    Some(c) => c
    None => fail("linear construction failed")
  }
  assert_eq(c.point_at(0.0).unwrap(), @f64.DVec3::new(0.0, 0.0, 0.0))
  assert_eq(c.point_at(1.0).unwrap(), @f64.DVec3::new(2.0, 4.0, 6.0))
  assert_eq(c.point_at(0.5).unwrap(), @f64.DVec3::new(1.0, 2.0, 3.0))
}

test "quarter circle exact rational representation" {
  let c = quarter_circle()
  let s = 0.7071067811865476
  need(c.point_at(0.0).unwrap().approx_eq(@f64.DVec3::new(1.0, 0.0, 0.0), eps=1.0e-12), "circle start")
  need(c.point_at(1.0).unwrap().approx_eq(@f64.DVec3::new(0.0, 1.0, 0.0), eps=1.0e-12), "circle end")
  need(c.point_at(0.5).unwrap().approx_eq(@f64.DVec3::new(s, s, 0.0), eps=1.0e-12), "circle midpoint")
  let us : FixedArray[Double] = [0.0, 0.2, 0.4, 0.6, 0.8, 1.0]
  for i = 0; i < us.length(); i = i + 1 {
    let p = c.point_at(us[i]).unwrap()
    need((p.length() - 1.0).abs() < 1.0e-12, "point on unit circle")
  }
}

test "batch evaluate_many equals single point_at" {
  let c = quarter_circle()
  let us : FixedArray[Double] = [0.0, 0.15, 0.3, 0.5, 0.65, 0.8, 1.0]
  let batch = c.evaluate_many(us).unwrap()
  for i = 0; i < us.length(); i = i + 1 {
    need(batch[i].approx_eq(c.point_at(us[i]).unwrap(), eps=1.0e-12), "batch == single")
  }
}

test "evaluate_many rejects unsorted input" {
  let c = quarter_circle()
  need(c.evaluate_many([0.5, 0.2]) is None, "unsorted rejected")
}

test "weight scale invariance" {
  let k = kv3([0.0, 0.0, 0.0, 1.0, 1.0, 1.0])
  let pts : FixedArray[@f64.DVec3] = [
    @f64.DVec3::new(1.0, 0.0, 0.0),
    @f64.DVec3::new(1.0, 1.0, 0.0),
    @f64.DVec3::new(0.0, 1.0, 0.0),
  ]
  let w1 : FixedArray[Double] = [1.0, 0.7071067811865476, 1.0]
  let w2 : FixedArray[Double] = [3.0, 3.0 * 0.7071067811865476, 3.0]
  let c1 = NurbsCurve3::from_points_weights(2, k, pts, w1).unwrap()
  let c2 = NurbsCurve3::from_points_weights(2, k, pts, w2).unwrap()
  let us : FixedArray[Double] = [0.0, 0.25, 0.5, 0.75, 1.0]
  for i = 0; i < us.length(); i = i + 1 {
    need(c1.point_at(us[i]).unwrap().approx_eq(c2.point_at(us[i]).unwrap(), eps=1.0e-12), "weight scale invariant")
  }
}

test "quarter circle tangent direction at start is +Y" {
  let c = quarter_circle()
  let ders = c.derivatives(0.0, 1).unwrap()
  let tangent = ders[1].normalize()
  need(tangent.approx_eq(@f64.DVec3::unit_y(), eps=1.0e-9), "tangent +Y")
}

test "out-of-domain returns None" {
  let c = quarter_circle()
  need(c.point_at(-0.1) is None, "below domain")
  need(c.point_at(1.1) is None, "above domain")
}
