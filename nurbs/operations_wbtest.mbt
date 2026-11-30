// EXACT-layer operation invariants: knot insertion, splitting, Bézier
// decomposition and degree elevation must all preserve the curve pointwise.
// `need`, `kv3` and `quarter_circle` are shared from the sibling wbtest files.

///|
fn multispan_curve() -> NurbsCurve3 raise {
  let k = kv3([0.0, 0.0, 0.0, 0.5, 1.0, 1.0, 1.0])
  let pts : FixedArray[@f64.DVec3] = [
    @f64.DVec3::new(0.0, 0.0, 0.0),
    @f64.DVec3::new(1.0, 2.0, 0.0),
    @f64.DVec3::new(3.0, -1.0, 0.0),
    @f64.DVec3::new(4.0, 0.0, 0.0),
  ]
  let w : FixedArray[Double] = [1.0, 0.8, 1.2, 1.0]
  match NurbsCurve3::from_points_weights(2, k, pts, w) {
    Some(c) => c
    None => fail("multispan construction failed")
  }
}

///|
fn sample_params() -> FixedArray[Double] {
  [0.0, 0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9, 1.0]
}

test "insert_knot preserves curve and adds control points" {
  let c = quarter_circle()
  let c2 = c.insert_knot(0.3).unwrap()
  need(c2.num_ctrlpts() == c.num_ctrlpts() + 1, "ctrlpts +1")
  need(c2.bspline.knots.multiplicity(0.3) == 1, "new knot multiplicity 1")
  let us = sample_params()
  for i = 0; i < us.length(); i = i + 1 {
    need(c.point_at(us[i]).unwrap().approx_eq(c2.point_at(us[i]).unwrap(), eps=1.0e-10), "insert preserves curve")
  }
}

test "insert_knot at existing knot raises multiplicity" {
  let c = multispan_curve()
  let c2 = c.insert_knot(0.5).unwrap()
  need(c2.bspline.knots.multiplicity(0.5) == 2, "multiplicity 1 -> 2")
  let us = sample_params()
  for i = 0; i < us.length(); i = i + 1 {
    need(c.point_at(us[i]).unwrap().approx_eq(c2.point_at(us[i]).unwrap(), eps=1.0e-10), "insert at existing preserves")
  }
}

test "insert_knot rejects over-multiplicity and out-of-domain" {
  let c = quarter_circle()
  need(c.insert_knot(0.5, r=3) is None, "s + r > degree rejected")
  need(c.insert_knot(-0.1) is None, "below domain rejected")
  need(c.insert_knot(1.1) is None, "above domain rejected")
}

test "split preserves curve on each subdomain" {
  let c = multispan_curve()
  let (l, r) = c.split(0.4).unwrap()
  let left_us : FixedArray[Double] = [0.0, 0.1, 0.2, 0.3, 0.4]
  for i = 0; i < left_us.length(); i = i + 1 {
    need(c.point_at(left_us[i]).unwrap().approx_eq(l.point_at(left_us[i]).unwrap(), eps=1.0e-10), "left matches")
  }
  let right_us : FixedArray[Double] = [0.4, 0.5, 0.7, 0.9, 1.0]
  for i = 0; i < right_us.length(); i = i + 1 {
    need(c.point_at(right_us[i]).unwrap().approx_eq(r.point_at(right_us[i]).unwrap(), eps=1.0e-10), "right matches")
  }
}

test "split rejects domain edges" {
  let c = quarter_circle()
  need(c.split(0.0) is None, "left edge rejected")
  need(c.split(1.0) is None, "right edge rejected")
}

test "decompose_bezier yields Bezier segments matching the curve" {
  let c = multispan_curve()
  let segs = c.decompose_bezier()
  need(segs.length() == 2, "one interior break -> 2 segments")
  for i = 0; i < segs.length(); i = i + 1 {
    need(segs[i].num_ctrlpts() == segs[i].degree() + 1, "segment is Bezier")
  }
  let left_us : FixedArray[Double] = [0.0, 0.25, 0.5]
  for i = 0; i < left_us.length(); i = i + 1 {
    need(c.point_at(left_us[i]).unwrap().approx_eq(segs[0].point_at(left_us[i]).unwrap(), eps=1.0e-10), "segment 0 matches")
  }
  let right_us : FixedArray[Double] = [0.5, 0.75, 1.0]
  for i = 0; i < right_us.length(); i = i + 1 {
    need(c.point_at(right_us[i]).unwrap().approx_eq(segs[1].point_at(right_us[i]).unwrap(), eps=1.0e-10), "segment 1 matches")
  }
}

test "decompose single Bezier yields one segment" {
  let c = quarter_circle()
  need(c.decompose_bezier().length() == 1, "single Bezier")
}

test "degree_elevate preserves curve and raises degree" {
  let c = quarter_circle()
  let c2 = c.degree_elevate().unwrap()
  need(c2.degree() == c.degree() + 1, "degree +1")
  let us = sample_params()
  for i = 0; i < us.length(); i = i + 1 {
    let p = c2.point_at(us[i]).unwrap()
    need(c.point_at(us[i]).unwrap().approx_eq(p, eps=1.0e-10), "elevate preserves curve")
    need((p.length() - 1.0).abs() < 1.0e-10, "elevated circle stays on unit circle")
  }
}

test "degree_elevate multispan preserves curve" {
  let c = multispan_curve()
  let c2 = c.degree_elevate().unwrap()
  need(c2.degree() == 3, "degree 2 -> 3")
  let us = sample_params()
  for i = 0; i < us.length(); i = i + 1 {
    need(c.point_at(us[i]).unwrap().approx_eq(c2.point_at(us[i]).unwrap(), eps=1.0e-10), "multispan elevate preserves")
  }
}
