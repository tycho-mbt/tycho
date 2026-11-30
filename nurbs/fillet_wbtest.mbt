// M3 fillet tests: a right-angle fillet is a circular arc tangent to both axes,
// and degenerate inputs are rejected.

test "fillet right angle produces a tangent arc" {
  let arc = fillet_corner(
    @f64.DVec2::new(1.0, 0.0),
    @f64.DVec2::new(0.0, 0.0),
    @f64.DVec2::new(0.0, 1.0),
    0.5,
  ).unwrap()
  need(arc.point_at(0.0).unwrap().approx_eq(@f64.DVec2::new(0.5, 0.0), eps=1.0e-9), "tangent on x-axis")
  need(arc.point_at(1.0).unwrap().approx_eq(@f64.DVec2::new(0.0, 0.5), eps=1.0e-9), "tangent on y-axis")
  let center = @f64.DVec2::new(0.5, 0.5)
  let us : FixedArray[Double] = [0.0, 0.25, 0.5, 0.75, 1.0]
  for i = 0; i < us.length(); i = i + 1 {
    let p = arc.point_at(us[i]).unwrap()
    need(((p - center).length() - 0.5).abs() < 1.0e-9, "arc radius 0.5 about (0.5,0.5)")
  }
}

test "fillet rejects collinear corners and zero radius" {
  need(fillet_corner(
    @f64.DVec2::new(-1.0, 0.0),
    @f64.DVec2::new(0.0, 0.0),
    @f64.DVec2::new(1.0, 0.0),
    0.5,
  ) is None, "collinear")
  need(fillet_corner(
    @f64.DVec2::new(1.0, 0.0),
    @f64.DVec2::new(0.0, 0.0),
    @f64.DVec2::new(0.0, 1.0),
    0.0,
  ) is None, "zero radius")
}
