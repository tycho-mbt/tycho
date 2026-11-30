// APPROXIMATE layer (design D3): closest-point projection by coarse sampling +
// BFGS refinement with analytic gradients. The objective is the squared distance
// to the query point; gradients use the curve tangent / surface partials.
// Reference: verb/eval/Analyze.hx; curvo/src/closest_parameter/.

///|
fn clampd(x : Double, lo : Double, hi : Double) -> Double {
  if x < lo {
    lo
  } else if x > hi {
    hi
  } else {
    x
  }
}

///|
/// Closest parameter on the curve to `point`: coarse domain sampling then 1D BFGS
/// with the analytic gradient 2 (C(u)-P) . C'(u). Returns the better of the
/// refined and coarse candidates. None if evaluation fails.
pub fn NurbsCurve3::closest_parameter(
  self : NurbsCurve3,
  point : @f64.DVec3,
  tol? : Double = 1.0e-10,
) -> Double? {
  let n = self.bspline.ctrlpts.length() - 1
  let knots = self.bspline.knots.knots
  let u0 = knots[self.bspline.degree]
  let u1 = knots[n + 1]
  let nsample = 64
  let mut best_u = u0
  let mut best_d = 1.0e300
  for i = 0; i <= nsample; i = i + 1 {
    let u = u0 + (u1 - u0) * (i.to_double() / nsample.to_double())
    match self.point_at(u) {
      None => ()
      Some(p) => {
        let d = (p - point).length_sq()
        if d < best_d {
          best_d = d
          best_u = u
        }
      }
    }
  }
  let f = fn(x : FixedArray[Double]) -> Double {
    let u = clampd(x[0], u0, u1)
    match self.point_at(u) {
      None => 1.0e300
      Some(p) => (p - point).length_sq()
    }
  }
  let grad = fn(x : FixedArray[Double]) -> FixedArray[Double] {
    let u = x[0]
    if u < u0 || u > u1 {
      return [0.0]
    }
    match self.derivatives(u, 1) {
      None => [0.0]
      Some(d) => [2.0 * (d[0] - point).dot(d[1])]
    }
  }
  let sol = match bfgs(f, grad, [best_u], tol=tol) {
    None => return Some(best_u)
    Some(x) => x
  }
  let uf = clampd(sol[0], u0, u1)
  match self.point_at(uf) {
    None => Some(best_u)
    Some(p) => {
      if (p - point).length_sq() < best_d {
        Some(uf)
      } else {
        Some(best_u)
      }
    }
  }
}

///|
/// Closest point on the curve to `point`.
pub fn NurbsCurve3::closest_point(
  self : NurbsCurve3,
  point : @f64.DVec3,
) -> @f64.DVec3? {
  match self.closest_parameter(point) {
    None => None
    Some(u) => self.point_at(u)
  }
}

///|
/// Surface point and Cartesian first partials (S, S_u, S_v) from the homogeneous
/// derivative evaluation.
fn surface_partials(
  srf : NurbsSurface3,
  u : Double,
  v : Double,
) -> (@f64.DVec3, @f64.DVec3, @f64.DVec3)? {
  let (s, su, sv) = match eval_homogeneous_ders1(srf, u, v) {
    None => return None
    Some(x) => x
  }
  if s.w == 0.0 {
    return None
  }
  let pt = s.xyz().scale(1.0 / s.w)
  let du = (su.xyz() - pt.scale(su.w)).scale(1.0 / s.w)
  let dv = (sv.xyz() - pt.scale(sv.w)).scale(1.0 / s.w)
  Some((pt, du, dv))
}

///|
/// Closest parameters on the surface to `point`: coarse grid sampling then 2D
/// BFGS with analytic gradient (2 (S-P).S_u, 2 (S-P).S_v). None on failure.
pub fn NurbsSurface3::closest_parameter(
  self : NurbsSurface3,
  point : @f64.DVec3,
  tol? : Double = 1.0e-10,
) -> (Double, Double)? {
  let nu = self.num_u()
  let nv = self.num_v()
  let ku = self.knots_u.knots
  let kv = self.knots_v.knots
  let u0 = ku[self.degree_u]
  let u1 = ku[nu]
  let v0 = kv[self.degree_v]
  let v1 = kv[nv]
  let ns = 8
  let mut best_u = u0
  let mut best_v = v0
  let mut best_d = 1.0e300
  for i = 0; i <= ns; i = i + 1 {
    let u = u0 + (u1 - u0) * (i.to_double() / ns.to_double())
    for j = 0; j <= ns; j = j + 1 {
      let v = v0 + (v1 - v0) * (j.to_double() / ns.to_double())
      match self.point_at(u, v) {
        None => ()
        Some(p) => {
          let d = (p - point).length_sq()
          if d < best_d {
            best_d = d
            best_u = u
            best_v = v
          }
        }
      }
    }
  }
  let f = fn(x : FixedArray[Double]) -> Double {
    let u = clampd(x[0], u0, u1)
    let v = clampd(x[1], v0, v1)
    match self.point_at(u, v) {
      None => 1.0e300
      Some(p) => (p - point).length_sq()
    }
  }
  let grad = fn(x : FixedArray[Double]) -> FixedArray[Double] {
    let u = x[0]
    let v = x[1]
    if u < u0 || u > u1 || v < v0 || v > v1 {
      return [0.0, 0.0]
    }
    match surface_partials(self, u, v) {
      None => [0.0, 0.0]
      Some((p, du, dv)) => {
        let rel = p - point
        [2.0 * rel.dot(du), 2.0 * rel.dot(dv)]
      }
    }
  }
  let sol = match bfgs(f, grad, [best_u, best_v], tol=tol) {
    None => return Some((best_u, best_v))
    Some(x) => x
  }
  let uf = clampd(sol[0], u0, u1)
  let vf = clampd(sol[1], v0, v1)
  match self.point_at(uf, vf) {
    None => Some((best_u, best_v))
    Some(p) => {
      if (p - point).length_sq() < best_d {
        Some((uf, vf))
      } else {
        Some((best_u, best_v))
      }
    }
  }
}

///|
/// Closest point on the surface to `point`.
pub fn NurbsSurface3::closest_point(
  self : NurbsSurface3,
  point : @f64.DVec3,
) -> @f64.DVec3? {
  match self.closest_parameter(point) {
    None => None
    Some((u, v)) => self.point_at(u, v)
  }
}
