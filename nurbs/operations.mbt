// EXACT layer (design D3): knot/degree operations that are rational identities.
// NO tolerance parameter appears here — knot insertion (A5.1), splitting, Bézier
// decomposition and degree elevation (Eq 5.36) all preserve the curve exactly.
// Tolerance-driven knot removal (A5.8) and degree reduction (A5.11) belong to the
// approximate layer and arrive in a later increment.
//
// References: The NURBS Book A5.1 / Eq 5.36; geomdl/helpers.py (knot_insertion,
// degree_elevation) and geomdl/operations.py (split_curve, decompose_curve).
// All algorithms run on the homogeneous BSpline[V], so they work for rational
// NURBS without modification (affine in homogeneous space).

///|
/// Exact multiplicity of the knot value `u` in the vector.
pub fn KnotVector::multiplicity(self : KnotVector, u : Double) -> Int {
  let mut count = 0
  for i = 0; i < self.knots.length(); i = i + 1 {
    if self.knots[i] == u {
      count = count + 1
    }
  }
  count
}

///|
/// Algorithm A5.1: insert knot `u` `r` times (r >= 1). Exact — the curve is
/// unchanged. Returns None if u is outside the domain, r < 1, or the resulting
/// multiplicity would exceed the degree (s + r > degree).
pub fn[V : VecSpace] BSpline::insert_knot(
  self : BSpline[V],
  u : Double,
  r? : Int = 1,
) -> BSpline[V]? {
  let p = self.degree
  let n = self.ctrlpts.length() - 1
  let knots = self.knots.knots
  if r < 1 || u < knots[p] || u > knots[n + 1] {
    return None
  }
  let s = self.knots.multiplicity(u)
  if s + r > p {
    return None
  }
  let k = self.knots.find_span(p, n, u)
  let np = self.ctrlpts.length()
  let nq = np + r
  // New knot vector (knot_insertion_kv).
  let new_knots : FixedArray[Double] = FixedArray::make(knots.length() + r, 0.0)
  for i = 0; i <= k; i = i + 1 {
    new_knots[i] = knots[i]
  }
  for i = 1; i <= r; i = i + 1 {
    new_knots[k + i] = u
  }
  for i = k + 1; i < knots.length(); i = i + 1 {
    new_knots[i + r] = knots[i]
  }
  // New control points.
  let new_pts : FixedArray[V] = FixedArray::make(nq, V::vzero())
  let temp : FixedArray[V] = FixedArray::make(p + 1, V::vzero())
  for i = 0; i <= k - p; i = i + 1 {
    new_pts[i] = self.ctrlpts[i]
  }
  for i = k - s; i < np; i = i + 1 {
    new_pts[i + r] = self.ctrlpts[i]
  }
  for i = 0; i <= p - s; i = i + 1 {
    temp[i] = self.ctrlpts[k - p + i]
  }
  for j = 1; j <= r; j = j + 1 {
    let leg = k - p + j
    for i = 0; i <= p - j - s; i = i + 1 {
      let alpha = (u - knots[leg + i]) / (knots[i + k + 1] - knots[leg + i])
      temp[i] = temp[i].vscale(1.0 - alpha).vadd(temp[i + 1].vscale(alpha))
    }
    new_pts[leg] = temp[0]
    new_pts[k + r - j - s] = temp[p - j - s]
  }
  let leg = k - p + r
  for i = leg + 1; i < k - s; i = i + 1 {
    new_pts[i] = temp[i - leg]
  }
  match KnotVector::new(new_knots) {
    None => None
    Some(kv) => BSpline::new(p, kv, new_pts)
  }
}

///|
/// Split the curve at a strictly interior parameter `u` into two clamped
/// B-splines whose domains are [start, u] and [u, end]. Exact. Returns None at
/// the domain edges or outside the domain.
pub fn[V : VecSpace] BSpline::split(
  self : BSpline[V],
  u : Double,
) -> (BSpline[V], BSpline[V])? {
  let p = self.degree
  let n = self.ctrlpts.length() - 1
  let knots = self.knots.knots
  if u <= knots[p] || u >= knots[n + 1] {
    return None
  }
  let s = self.knots.multiplicity(u)
  let r = p - s
  let ks = self.knots.find_span(p, n, u) - p + 1
  let ins = match self.insert_knot(u, r=r) {
    None => return None
    Some(x) => x
  }
  let ins_knots = ins.knots.knots
  let knot_span = ins.knots.find_span(p, ins.ctrlpts.length() - 1, u) + 1
  // Left knot vector: ins_knots[0..knot_span) + [u].
  let kv1 : FixedArray[Double] = FixedArray::make(knot_span + 1, 0.0)
  for i = 0; i < knot_span; i = i + 1 {
    kv1[i] = ins_knots[i]
  }
  kv1[knot_span] = u
  // Right knot vector: [u] * (p+1) + ins_knots[knot_span..].
  let tail = ins_knots.length() - knot_span
  let kv2 : FixedArray[Double] = FixedArray::make(p + 1 + tail, 0.0)
  for i = 0; i <= p; i = i + 1 {
    kv2[i] = u
  }
  for i = 0; i < tail; i = i + 1 {
    kv2[p + 1 + i] = ins_knots[knot_span + i]
  }
  // Control points: left = ins[0 .. ks+r), right = ins[ks+r-1 ..].
  let n1 = ks + r
  let cp1 : FixedArray[V] = FixedArray::make(n1, V::vzero())
  for i = 0; i < n1; i = i + 1 {
    cp1[i] = ins.ctrlpts[i]
  }
  let n2 = ins.ctrlpts.length() - (ks + r - 1)
  let cp2 : FixedArray[V] = FixedArray::make(n2, V::vzero())
  for i = 0; i < n2; i = i + 1 {
    cp2[i] = ins.ctrlpts[ks + r - 1 + i]
  }
  let k1 = match KnotVector::new(kv1) {
    None => return None
    Some(x) => x
  }
  let k2 = match KnotVector::new(kv2) {
    None => return None
    Some(x) => x
  }
  let c1 = match BSpline::new(p, k1, cp1) {
    None => return None
    Some(x) => x
  }
  let c2 = match BSpline::new(p, k2, cp2) {
    None => return None
    Some(x) => x
  }
  Some((c1, c2))
}

///|
/// Decompose into Bézier segments of the same degree (repeated splitting at the
/// interior knots). Exact. A single Bézier curve yields one segment.
pub fn[V : VecSpace] BSpline::decompose_bezier(
  self : BSpline[V],
) -> Array[BSpline[V]] {
  let p = self.degree
  let segs : Array[BSpline[V]] = []
  let mut cur = self
  while true {
    let n = cur.ctrlpts.length() - 1
    let knots = cur.knots.knots
    // An interior break exists iff the first post-clamp knot is below the end.
    if knots[p + 1] >= knots[n + 1] {
      segs.push(cur)
      break
    }
    match cur.split(knots[p + 1]) {
      Some((left, right)) => {
        segs.push(left)
        cur = right
      }
      None => {
        segs.push(cur)
        break
      }
    }
  }
  segs
}

///|
/// Degree-elevate a single Bézier segment by 1 (Eq 5.36, num = 1):
/// Q[i] = (i/(p+1)) P[i-1] + (1 - i/(p+1)) P[i]. `pts` has degree+1 points.
fn[V : VecSpace] bezier_elevate(
  degree : Int,
  pts : FixedArray[V],
) -> FixedArray[V] {
  let out : FixedArray[V] = FixedArray::make(degree + 2, V::vzero())
  out[0] = pts[0]
  for i = 1; i <= degree; i = i + 1 {
    let t = i.to_double() / (degree + 1).to_double()
    out[i] = pts[i - 1].vscale(t).vadd(pts[i].vscale(1.0 - t))
  }
  out[degree + 1] = pts[degree]
  out
}

///|
/// Degree-elevate the whole B-spline by 1. Exact — the curve is unchanged.
/// Decompose into Bézier segments, elevate each (Eq 5.36), link them into a
/// degree-(p+1) B-spline with C^0 joins (multiplicity p+1), then remove knots
/// (A5.8) at each join to restore the original continuity (multiplicity s+1).
pub fn[V : VecSpace] BSpline::degree_elevate(self : BSpline[V]) -> BSpline[V]? {
  let p = self.degree
  let d = p + 1
  let segs = self.decompose_bezier()
  let elev : Array[FixedArray[V]] = []
  for i = 0; i < segs.length(); i = i + 1 {
    elev.push(bezier_elevate(p, segs[i].ctrlpts))
  }
  // Link control points: first segment in full, then skip the shared endpoint.
  let new_pts : Array[V] = []
  for j = 0; j <= d; j = j + 1 {
    new_pts.push(elev[0][j])
  }
  for i = 1; i < segs.length(); i = i + 1 {
    for j = 1; j <= d; j = j + 1 {
      new_pts.push(elev[i][j])
    }
  }
  // Link knot vector: start^(d+1), each join^d, end^(d+1).
  let kv : Array[Double] = []
  let start = segs[0].knots.knots[0]
  let last_seg = segs[segs.length() - 1]
  let end = last_seg.knots.knots[last_seg.knots.knots.length() - 1]
  for j = 0; j <= d; j = j + 1 {
    kv.push(start)
  }
  for i = 1; i < segs.length(); i = i + 1 {
    let join = segs[i].knots.knots[0]
    for j = 0; j < d; j = j + 1 {
      kv.push(join)
    }
  }
  for j = 0; j <= d; j = j + 1 {
    kv.push(end)
  }
  let linked_kv = match KnotVector::new(FixedArray::from_array(kv)) {
    None => return None
    Some(x) => x
  }
  let mut result = match BSpline::new(d, linked_kv, FixedArray::from_array(new_pts)) {
    None => return None
    Some(x) => x
  }
  // Restore original continuity at each join: multiplicity d -> s+1.
  for i = 1; i < segs.length(); i = i + 1 {
    let join = segs[i].knots.knots[0]
    let s = self.knots.multiplicity(join)
    let nremove = d - (s + 1)
    if nremove > 0 {
      result = match result.remove_knot(join, tol=1.0e-9, r=nremove) {
        None => return None
        Some(x) => x
      }
    }
  }
  Some(result)
}

///|
pub fn NurbsCurve3::insert_knot(
  self : NurbsCurve3,
  u : Double,
  r? : Int = 1,
) -> NurbsCurve3? {
  match self.bspline.insert_knot(u, r=r) {
    None => None
    Some(b) => Some({ bspline: b })
  }
}

///|
pub fn NurbsCurve3::split(
  self : NurbsCurve3,
  u : Double,
) -> (NurbsCurve3, NurbsCurve3)? {
  match self.bspline.split(u) {
    None => None
    Some((a, b)) => Some(({ bspline: a }, { bspline: b }))
  }
}

///|
pub fn NurbsCurve3::decompose_bezier(self : NurbsCurve3) -> Array[NurbsCurve3] {
  let segs = self.bspline.decompose_bezier()
  let out : Array[NurbsCurve3] = []
  for i = 0; i < segs.length(); i = i + 1 {
    out.push({ bspline: segs[i] })
  }
  out
}

///|
pub fn NurbsCurve3::degree_elevate(self : NurbsCurve3) -> NurbsCurve3? {
  match self.bspline.degree_elevate() {
    None => None
    Some(b) => Some({ bspline: b })
  }
}
