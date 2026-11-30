// D2 feasibility probe: generic trait + #valtype instantiation must compile and
// run correctly on all targets. If this passes, the generic kernel is viable.

test "vlerp DVec4 endpoints and midpoint" {
  let a = @f64.DVec4::new(0.0, 0.0, 0.0, 1.0)
  let b = @f64.DVec4::new(2.0, 4.0, 6.0, 1.0)
  assert_eq(vlerp(a, b, 0.0), a)
  assert_eq(vlerp(a, b, 1.0), b)
  assert_eq(vlerp(a, b, 0.5), @f64.DVec4::new(1.0, 2.0, 3.0, 1.0))
}

test "vlerp DVec3" {
  let a = @f64.DVec3::new(1.0, 2.0, 3.0)
  let b = @f64.DVec3::new(3.0, 6.0, 9.0)
  assert_eq(vlerp(a, b, 0.25), @f64.DVec3::new(1.5, 3.0, 4.5))
}

test "vcombine weighted sum DVec4" {
  let pts : FixedArray[@f64.DVec4] = [
    @f64.DVec4::new(1.0, 0.0, 0.0, 1.0),
    @f64.DVec4::new(0.0, 1.0, 0.0, 1.0),
  ]
  let w : FixedArray[Double] = [0.3, 0.7]
  assert_eq(vcombine(pts, w), @f64.DVec4::new(0.3, 0.7, 0.0, 1.0))
}
