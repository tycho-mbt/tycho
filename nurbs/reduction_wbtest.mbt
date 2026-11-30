// APPROXIMATE-layer degree reduction: an elevated curve is exactly reducible, so
// elevate -> reduce must recover the original; degree drops by one; degree < 2
// is rejected.

test "elevate then reduce recovers the quarter circle" {
  let c = quarter_circle()
  let elevated = c.degree_elevate().unwrap()
  let reduced = elevated.degree_reduce(tol=1.0e-9).unwrap()
  need(reduced.degree() == 2, "back to degree 2")
  let us = sample_params()
  for i = 0; i < us.length(); i = i + 1 {
    need(c.point_at(us[i]).unwrap().approx_eq(reduced.point_at(us[i]).unwrap(), eps=1.0e-8), "round-trip preserves curve")
  }
}

test "elevate then reduce recovers a multispan curve" {
  let c = multispan_curve()
  let elevated = c.degree_elevate().unwrap()
  let reduced = elevated.degree_reduce(tol=1.0e-8).unwrap()
  need(reduced.degree() == 2, "back to degree 2")
  let us = sample_params()
  for i = 0; i < us.length(); i = i + 1 {
    need(c.point_at(us[i]).unwrap().approx_eq(reduced.point_at(us[i]).unwrap(), eps=1.0e-7), "multispan round-trip")
  }
}

test "degree_reduce lowers degree by one" {
  let c = quarter_circle()
  let elevated = c.degree_elevate().unwrap()
  let reduced = elevated.degree_reduce().unwrap()
  need(reduced.degree() == elevated.degree() - 1, "degree -1")
}

test "degree_reduce rejects degree below 2" {
  let c = line_curve()
  need(c.degree_reduce() is None, "degree 1 not reducible")
}
