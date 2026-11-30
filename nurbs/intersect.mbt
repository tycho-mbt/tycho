// APPROXIMATE layer (design D3): parametric intersection by multi-start BFGS
// minimization of the squared distance between two entities. A coarse grid over
// the product parameter space seeds local-minimum candidates; each is refined
// with BFGS (numerical gradient) and kept if the residual is below tolerance,
// then deduplicated. This finds intersection points; tracing full intersection
// curves (marching) is a later refinement. References: verb/eval/Intersect.hx;
// curvo/src/intersects/.

///|
/// Find minima of `f` over the box [lo, hi] by coarse-grid local-minimum detection
/// + BFGS refinement. Returns deduplicated minimizers with f < tol^2.
fn find_minima(
  f : (FixedArray[Double]) -> Double,
  lo : FixedArray[Double],
  hi : FixedArray[Double],
  res : Int,
  tol : Double,
) -> Array[FixedArray[Double]] {
  let ndim = lo.length()
  let npts = res + 1
  let mut total = 1
  for d = 0; d < ndim; d = d + 1 {
    total = total * npts
  }
  let strides : FixedArray[Int] = FixedArray::make(ndim, 1)
  let mut s = 1
  let mut d = ndim - 1
  while d >= 0 {
    strides[d] = s
    s = s * npts
    d = d - 1
  }
  let vals : FixedArray[Double] = FixedArray::make(total, 0.0)
  let x : FixedArray[Double] = FixedArray::make(ndim, 0.0)
  for idx = 0; idx < total; idx = idx + 1 {
    for dd = 0; dd < ndim; dd = dd + 1 {
      let c = (idx / strides[dd]) % npts
      x[dd] = lo[dd] + (hi[dd] - lo[dd]) * (c.to_double() / res.to_double())
    }
    vals[idx] = f(x)
  }
  let sols : Array[FixedArray[Double]] = []
  let mut refined = 0
  for idx = 0; idx < total; idx = idx + 1 {
    let mut is_min = true
    for dd = 0; dd < ndim; dd = dd + 1 {
      let c = (idx / strides[dd]) % npts
      if c > 0 && vals[idx - strides[dd]] < vals[idx] {
        is_min = false
        break
      }
      if c < npts - 1 && vals[idx + strides[dd]] < vals[idx] {
        is_min = false
        break
      }
    }
    if !is_min || refined >= 256 {
      continue
    }
    refined = refined + 1
    let x0 : FixedArray[Double] = FixedArray::make(ndim, 0.0)
    for dd = 0; dd < ndim; dd = dd + 1 {
      let c = (idx / strides[dd]) % npts
      x0[dd] = lo[dd] + (hi[dd] - lo[dd]) * (c.to_double() / res.to_double())
    }
    let grad = fn(xx : FixedArray[Double]) -> FixedArray[Double] {
      numerical_gradient(f, xx)
    }
    let sol = match bfgs(f, grad, x0, tol=1.0e-12) {
      None => continue
      Some(xx) => xx
    }
    for dd = 0; dd < ndim; dd = dd + 1 {
      sol[dd] = clampd(sol[dd], lo[dd], hi[dd])
    }
    if f(sol) >= tol * tol {
      continue
    }
    let mut dup = false
    for k = 0; k < sols.length(); k = k + 1 {
      let mut close = true
      for dd = 0; dd < ndim; dd = dd + 1 {
        if (sol[dd] - sols[k][dd]).abs() > 1.0e-4 {
          close = false
          break
        }
      }
      if close {
        dup = true
        break
      }
    }
    if !dup {
      sols.push(sol)
    }
  }
  sols
}

///|
/// Curve-curve intersection parameters (u on c1, v on c2) where the curves meet
/// within `tol`. Multi-start BFGS over the product domain.
pub fn intersect_curves(
  c1 : NurbsCurve3,
  c2 : NurbsCurve3,
  tol? : Double = 1.0e-7,
) -> Array[(Double, Double)] {
  let n1 = c1.bspline.ctrlpts.length() - 1
  let n2 = c2.bspline.ctrlpts.length() - 1
  let k1 = c1.bspline.knots.knots
  let k2 = c2.bspline.knots.knots
  let u0 = k1[c1.bspline.degree]
  let u1 = k1[n1 + 1]
  let v0 = k2[c2.bspline.degree]
  let v1 = k2[n2 + 1]
  let f = fn(x : FixedArray[Double]) -> Double {
    let a = c1.point_at(clampd(x[0], u0, u1))
    let b = c2.point_at(clampd(x[1], v0, v1))
    match (a, b) {
      (Some(pa), Some(pb)) => (pa - pb).length_sq()
      _ => 1.0e300
    }
  }
  let mins = find_minima(f, [u0, v0], [u1, v1], 16, tol)
  let out : Array[(Double, Double)] = []
  for i = 0; i < mins.length(); i = i + 1 {
    out.push((mins[i][0], mins[i][1]))
  }
  out
}

///|
/// Curve-surface intersection parameters (curve u, surface u, surface v) where
/// the curve meets the surface within `tol`.
pub fn intersect_curve_surface(
  c : NurbsCurve3,
  s : NurbsSurface3,
  tol? : Double = 1.0e-7,
) -> Array[(Double, Double, Double)] {
  let nc = c.bspline.ctrlpts.length() - 1
  let kc = c.bspline.knots.knots
  let cu0 = kc[c.bspline.degree]
  let cu1 = kc[nc + 1]
  let nu = s.num_u()
  let nv = s.num_v()
  let ku = s.knots_u.knots
  let kv = s.knots_v.knots
  let su0 = ku[s.degree_u]
  let su1 = ku[nu]
  let sv0 = kv[s.degree_v]
  let sv1 = kv[nv]
  let f = fn(x : FixedArray[Double]) -> Double {
    let a = c.point_at(clampd(x[0], cu0, cu1))
    let b = s.point_at(clampd(x[1], su0, su1), clampd(x[2], sv0, sv1))
    match (a, b) {
      (Some(pa), Some(pb)) => (pa - pb).length_sq()
      _ => 1.0e300
    }
  }
  let mins = find_minima(f, [cu0, su0, sv0], [cu1, su1, sv1], 10, tol)
  let out : Array[(Double, Double, Double)] = []
  for i = 0; i < mins.length(); i = i + 1 {
    out.push((mins[i][0], mins[i][1], mins[i][2]))
  }
  out
}

///|
/// Surface-surface intersection parameters (u1, v1, u2, v2) where the surfaces
/// meet within `tol`. Returns discrete intersection points; full curve tracing
/// (marching) is a later refinement.
pub fn intersect_surfaces(
  s1 : NurbsSurface3,
  s2 : NurbsSurface3,
  tol? : Double = 1.0e-7,
) -> Array[(Double, Double, Double, Double)] {
  let nu1 = s1.num_u()
  let nv1 = s1.num_v()
  let ku1 = s1.knots_u.knots
  let kv1 = s1.knots_v.knots
  let a0 = ku1[s1.degree_u]
  let a1 = ku1[nu1]
  let b0 = kv1[s1.degree_v]
  let b1 = kv1[nv1]
  let nu2 = s2.num_u()
  let nv2 = s2.num_v()
  let ku2 = s2.knots_u.knots
  let kv2 = s2.knots_v.knots
  let c0 = ku2[s2.degree_u]
  let c1 = ku2[nu2]
  let d0 = kv2[s2.degree_v]
  let d1 = kv2[nv2]
  let f = fn(x : FixedArray[Double]) -> Double {
    let a = s1.point_at(clampd(x[0], a0, a1), clampd(x[1], b0, b1))
    let b = s2.point_at(clampd(x[2], c0, c1), clampd(x[3], d0, d1))
    match (a, b) {
      (Some(pa), Some(pb)) => (pa - pb).length_sq()
      _ => 1.0e300
    }
  }
  let mins = find_minima(f, [a0, b0, c0, d0], [a1, b1, c1, d1], 5, tol)
  let out : Array[(Double, Double, Double, Double)] = []
  for i = 0; i < mins.length(); i = i + 1 {
    out.push((mins[i][0], mins[i][1], mins[i][2], mins[i][3]))
  }
  out
}
