// EXACT layer (M3): 2D fillet — a circular arc tangent to two segments meeting at
// a corner. The arc is represented exactly as a rational NURBS curve (quadratic
// segments, each <= pi/2). Reference: curvo/src/fillet/.

///|
/// Build a circular arc in the XY plane as a rational quadratic NURBS curve.
/// `sweep` is the signed angle (radians); |sweep| <= 2pi. Split into 1..4 segments.
fn arc_2d(
  center : @f64.DVec2,
  radius : Double,
  start_angle : Double,
  sweep : Double,
) -> NurbsCurve2? {
  let pi = 3.141592653589793
  let abs_sweep = sweep.abs()
  if radius <= 0.0 || abs_sweep < 1.0e-12 || abs_sweep > 2.0 * pi + 1.0e-9 {
    return None
  }
  let narcs = if abs_sweep <= pi / 2.0 {
    1
  } else if abs_sweep <= pi {
    2
  } else if abs_sweep <= 3.0 * pi / 2.0 {
    3
  } else {
    4
  }
  let num = 2 * narcs + 1
  let kv_arr : FixedArray[Double] = FixedArray::make(6 + 2 * (narcs - 1), 0.0)
  for k = 1; k < narcs; k = k + 1 {
    let frac = k.to_double() / narcs.to_double()
    kv_arr[3 + 2 * (k - 1)] = frac
    kv_arr[3 + 2 * (k - 1) + 1] = frac
  }
  let last = kv_arr.length() - 1
  kv_arr[last] = 1.0
  kv_arr[last - 1] = 1.0
  kv_arr[last - 2] = 1.0
  let dphi = sweep / narcs.to_double()
  let wm = @math.cos(dphi / 2.0)
  let ctrl : FixedArray[@f64.DVec3] = FixedArray::make(num, @f64.DVec3::zero())
  let a0 = start_angle
  let p0 = center + @f64.DVec2::new(@math.cos(a0), @math.sin(a0)).scale(radius)
  ctrl[0] = @f64.DVec3::new(p0.x, p0.y, 1.0)
  for k = 1; k <= narcs; k = k + 1 {
    let ae = start_angle + k.to_double() * dphi
    let pe = center + @f64.DVec2::new(@math.cos(ae), @math.sin(ae)).scale(radius)
    ctrl[2 * k] = @f64.DVec3::new(pe.x, pe.y, 1.0)
    let am = start_angle + (k.to_double() - 0.5) * dphi
    let pm = center +
      @f64.DVec2::new(@math.cos(am), @math.sin(am)).scale(radius / wm)
    ctrl[2 * k - 1] = @f64.DVec3::new(pm.x * wm, pm.y * wm, wm)
  }
  let kv = match KnotVector::new(kv_arr) {
    None => return None
    Some(x) => x
  }
  NurbsCurve2::new_homogeneous(2, kv, ctrl)
}

///|
/// Fillet the corner between segments (prev -> corner) and (corner -> next) with
/// a tangent arc of the given radius. Returns the arc curve (from the tangent
/// point on the first segment to that on the second). None if degenerate (collinear
/// or zero radius).
pub fn fillet_corner(
  prev : @f64.DVec2,
  corner : @f64.DVec2,
  next : @f64.DVec2,
  radius : Double,
) -> NurbsCurve2? {
  let pi = 3.141592653589793
  if radius <= 0.0 {
    return None
  }
  let v1 = prev - corner
  let v2 = next - corner
  if v1.length() < 1.0e-12 || v2.length() < 1.0e-12 {
    return None
  }
  let d1 = v1.normalize()
  let d2 = v2.normalize()
  let mut c = d1.dot(d2)
  if c > 1.0 {
    c = 1.0
  }
  if c < -1.0 {
    c = -1.0
  }
  let theta = @math.acos(c)
  if theta < 1.0e-6 || theta > pi - 1.0e-6 {
    return None
  }
  let half = theta / 2.0
  let t = radius / @math.tan(half)
  let center_dist = radius / @math.sin(half)
  let t1 = corner + d1.scale(t)
  let t2 = corner + d2.scale(t)
  let bis = (d1 + d2).normalize()
  let center = corner + bis.scale(center_dist)
  let sv = t1 - center
  let ev = t2 - center
  let start_angle = @math.atan2(sv.y, sv.x)
  let cross = sv.x * ev.y - sv.y * ev.x
  let sweep = @math.atan2(cross, sv.dot(ev))
  arc_2d(center, radius, start_angle, sweep)
}
