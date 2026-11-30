// APPROXIMATE-layer knot removal invariants: insert/remove round-trips and
// removal of a genuinely removable knot must preserve the curve within tol.

test "insert then remove round-trips a new knot" {
  let c = quarter_circle()
  let inserted = c.insert_knot(0.3).unwrap()
  let removed = inserted.remove_knot(0.3, tol=1.0e-9).unwrap()
  need(removed.num_ctrlpts() == c.num_ctrlpts(), "ctrlpts restored")
  let us = sample_params()
  for i = 0; i < us.length(); i = i + 1 {
    need(c.point_at(us[i]).unwrap().approx_eq(removed.point_at(us[i]).unwrap(), eps=1.0e-8), "round-trip preserves curve")
  }
}

test "remove an inserted duplicate knot restores multiplicity" {
  let c = multispan_curve()
  let inserted = c.insert_knot(0.5).unwrap()
  need(inserted.bspline.knots.multiplicity(0.5) == 2, "mult 2 after insert")
  let removed = inserted.remove_knot(0.5, tol=1.0e-9).unwrap()
  need(removed.bspline.knots.multiplicity(0.5) == 1, "mult 1 after remove")
  let us = sample_params()
  for i = 0; i < us.length(); i = i + 1 {
    need(c.point_at(us[i]).unwrap().approx_eq(removed.point_at(us[i]).unwrap(), eps=1.0e-8), "remove preserves curve")
  }
}

test "remove_knot rejects absent knot and over-removal" {
  let c = quarter_circle()
  need(c.remove_knot(0.3) is None, "absent knot rejected")
  need(c.remove_knot(0.0, r=5) is None, "over-removal rejected")
}
