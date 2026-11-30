// EXACT-layer arc-length closed-form checks: the rational quarter circle has
// length pi/2, a line segment its endpoint distance, and arc length is additive.

///|
fn line_curve() -> NurbsCurve3 raise {
  let k = kv3([0.0, 0.0, 1.0, 1.0])
  let pts : FixedArray[@f64.DVec3] = [
    @f64.DVec3::new(0.0, 0.0, 0.0),
    @f64.DVec3::new(3.0, 4.0, 0.0),
  ]
  match NurbsCurve3::from_points(1, k, pts) {
    Some(c) => c
    None => fail("line construction failed")
  }
}

test "quarter circle arc length is pi/2" {
  let c = quarter_circle()
  let pi = 3.141592653589793
  need((c.arc_length().unwrap() - pi / 2.0).abs() < 1.0e-10, "full length pi/2")
  need((c.arc_length(u1=0.5).unwrap() - pi / 4.0).abs() < 1.0e-10, "half length pi/4")
}

test "line arc length equals endpoint distance" {
  let c = line_curve()
  need((c.arc_length().unwrap() - 5.0).abs() < 1.0e-10, "line length 5")
}

test "arc length is additive over subintervals" {
  let c = quarter_circle()
  let full = c.arc_length().unwrap()
  let part = c.arc_length(u1=0.3).unwrap() + c.arc_length(u0=0.3).unwrap()
  need((full - part).abs() < 1.0e-10, "additivity")
}

test "arc length parameter inversion" {
  let c = quarter_circle()
  let pi = 3.141592653589793
  need((c.arc_length_parameter(pi / 4.0).unwrap() - 0.5).abs() < 1.0e-8, "half length at u=0.5")
  need(c.arc_length_parameter(0.0).unwrap() == 0.0, "zero length at start")
  need((c.arc_length_parameter(pi / 2.0).unwrap() - 1.0).abs() < 1.0e-8, "full length at end")
}

test "arc length rejects invalid intervals and out-of-range length" {
  let c = quarter_circle()
  need(c.arc_length(u0=0.8, u1=0.2) is None, "reversed interval")
  need(c.arc_length_parameter(-1.0) is None, "negative length")
  need(c.arc_length_parameter(100.0) is None, "length beyond total")
}
