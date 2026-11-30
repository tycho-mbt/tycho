// APPROXIMATE-layer minimizer / projection tests: BFGS on quadratics, and
// closest-point projection onto the rational quarter circle and cylinder patch.

test "bfgs minimizes a 1D quadratic" {
  let f = fn(x : FixedArray[Double]) -> Double { (x[0] - 3.0) * (x[0] - 3.0) }
  let g = fn(x : FixedArray[Double]) -> FixedArray[Double] { [2.0 * (x[0] - 3.0)] }
  let sol = bfgs(f, g, [0.0]).unwrap()
  need((sol[0] - 3.0).abs() < 1.0e-6, "minimum at 3")
}

test "bfgs minimizes a 2D quadratic" {
  let f = fn(x : FixedArray[Double]) -> Double {
    (x[0] - 1.0) * (x[0] - 1.0) + (x[1] - 2.0) * (x[1] - 2.0)
  }
  let g = fn(x : FixedArray[Double]) -> FixedArray[Double] {
    [2.0 * (x[0] - 1.0), 2.0 * (x[1] - 2.0)]
  }
  let sol = bfgs(f, g, [0.0, 0.0]).unwrap()
  need((sol[0] - 1.0).abs() < 1.0e-6, "x -> 1")
  need((sol[1] - 2.0).abs() < 1.0e-6, "y -> 2")
}

test "curve closest point projects onto the quarter circle" {
  let c = quarter_circle()
  let p = c.closest_point(@f64.DVec3::new(2.0, 0.0, 0.0)).unwrap()
  need(p.approx_eq(@f64.DVec3::new(1.0, 0.0, 0.0), eps=1.0e-6), "project (2,0) -> (1,0)")
  let r = 0.7071067811865476
  let p2 = c.closest_point(@f64.DVec3::new(1.0, 1.0, 0.0)).unwrap()
  need(p2.approx_eq(@f64.DVec3::new(r, r, 0.0), eps=1.0e-6), "project (1,1) -> radial")
}

test "surface closest point projects onto the cylinder" {
  let s = cylinder_surface()
  let p = s.closest_point(@f64.DVec3::new(2.0, 0.0, 0.5)).unwrap()
  need(p.approx_eq(@f64.DVec3::new(1.0, 0.0, 0.5), eps=1.0e-5), "project (2,0,.5) -> (1,0,.5)")
}
