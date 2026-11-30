// APPROXIMATE layer (design D3): knot removal is tolerance-driven (Algorithm
// A5.8 / Eq 5.28-5.30). Unlike the exact operations, a knot is only removed if
// the curve stays within `tol` (measured in homogeneous space via vdistance).
// Reference: The NURBS Book A5.8; geomdl/helpers.py knot_removal.

///|
/// Algorithm A5.8: remove knot `u` up to `r` times, each removal accepted only
/// if the induced control-point change is within `tol`. Returns the (possibly
/// partially) reduced B-spline, or None if u is absent / r exceeds multiplicity.
/// The returned curve has knot `u` with multiplicity reduced by the number of
/// successful removals.
pub fn[V : VecSpace] BSpline::remove_knot(
  self : BSpline[V],
  u : Double,
  tol? : Double = 1.0e-7,
  r? : Int = 1,
) -> BSpline[V]? {
  let p = self.degree
  let n = self.ctrlpts.length() - 1
  let knots = self.knots.knots
  let num = r
  let s = self.knots.multiplicity(u)
  if num < 1 || s < 1 || num > s {
    return None
  }
  let rspan = self.knots.find_span(p, n, u)
  let np = self.ctrlpts.length()
  let mut first = rspan - p
  let mut last = rspan - s
  let cnew : Array[V] = []
  for i = 0; i < np; i = i + 1 {
    cnew.push(self.ctrlpts[i])
  }
  let temp : Array[V] = []
  for i = 0; i < 2 * p + 1; i = i + 1 {
    temp.push(V::vzero())
  }
  let mut t = 0
  let mut removed = 0
  while t < num {
    temp[0] = self.ctrlpts[first - 1]
    temp[last - first + 2] = self.ctrlpts[last + 1]
    let mut i = first
    let mut j = last
    let mut ii = 1
    let mut jj = last - first + 1
    let mut remflag = false
    while j - i >= t {
      let ai = (u - knots[i]) / (knots[i + p + 1 + t] - knots[i])
      let aj = (u - knots[j - t]) / (knots[j + p + 1] - knots[j - t])
      temp[ii] = self.ctrlpts[i]
        .vadd(temp[ii - 1].vscale(-(1.0 - ai)))
        .vscale(1.0 / ai)
      temp[jj] = self.ctrlpts[j]
        .vadd(temp[jj + 1].vscale(-aj))
        .vscale(1.0 / (1.0 - aj))
      i = i + 1
      j = j - 1
      ii = ii + 1
      jj = jj - 1
    }
    if j - i < t {
      if vdistance(temp[ii - 1], temp[jj + 1]) <= tol {
        remflag = true
      }
    } else {
      let ai = (u - knots[i]) / (knots[i + p + 1 + t] - knots[i])
      let ptn = temp[ii + t + 1].vscale(ai).vadd(temp[ii - 1].vscale(1.0 - ai))
      if vdistance(self.ctrlpts[i], ptn) <= tol {
        remflag = true
      }
    }
    if remflag {
      i = first
      j = last
      while j - i > t {
        cnew[i] = temp[i - first + 1]
        cnew[j] = temp[j - first + 1]
        i = i + 1
        j = j - 1
      }
      removed = removed + 1
    }
    first = first - 1
    last = last + 1
    t = t + 1
  }
  if removed == 0 {
    return Some(self)
  }
  // Shift control points down (The NURBS Book p.183), using `removed` steps.
  let mut j = (2 * rspan - s - p) / 2
  let mut i = j
  for k = 1; k < removed; k = k + 1 {
    if k % 2 == 1 {
      i = i + 1
    } else {
      j = j - 1
    }
  }
  for k = i + 1; k < np; k = k + 1 {
    cnew[j] = cnew[k]
    j = j + 1
  }
  let out_len = np - removed
  let out : FixedArray[V] = FixedArray::make(out_len, V::vzero())
  for i = 0; i < out_len; i = i + 1 {
    out[i] = cnew[i]
  }
  // New knot vector: drop `removed` copies of u.
  let new_knots : Array[Double] = []
  let mut dropped = 0
  for i = 0; i < knots.length(); i = i + 1 {
    if knots[i] == u && dropped < removed {
      dropped = dropped + 1
    } else {
      new_knots.push(knots[i])
    }
  }
  match KnotVector::new(FixedArray::from_array(new_knots)) {
    None => None
    Some(kv) => BSpline::new(p, kv, out)
  }
}

///|
pub fn NurbsCurve3::remove_knot(
  self : NurbsCurve3,
  u : Double,
  tol? : Double = 1.0e-7,
  r? : Int = 1,
) -> NurbsCurve3? {
  match self.bspline.remove_knot(u, tol=tol, r=r) {
    None => None
    Some(b) => Some({ bspline: b })
  }
}
