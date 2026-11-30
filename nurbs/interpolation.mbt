// EXACT layer (design D3): global curve interpolation (The NURBS Book A9.1).
// Given points and a degree, choose parameters (uniform / chord-length /
// centripetal), build the averaged knot vector, and solve the collocation system
// N(u_i) P = Q_i with the internal LU solver. Non-rational (weights = 1); the
// resulting curve passes through every input point at its parameter.
// References: geomdl/fitting.py interpolate_curve; curvo/src/interpolation/curve.rs.

///|
/// Parameterization method for global interpolation.
pub enum ParamMethod {
  Uniform
  ChordLength
  Centripetal
}

///|
/// Compute interpolation parameters uk[0..n] in [0, 1] for the given method.
fn interp_params(
  points : FixedArray[@f64.DVec3],
  param : ParamMethod,
) -> FixedArray[Double]? {
  let n = points.length() - 1
  let uk : FixedArray[Double] = FixedArray::make(n + 1, 0.0)
  match param {
    Uniform => {
      for i = 0; i <= n; i = i + 1 {
        uk[i] = i.to_double() / n.to_double()
      }
    }
    ChordLength => {
      let mut total = 0.0
      for i = 1; i <= n; i = i + 1 {
        total = total + (points[i] - points[i - 1]).length()
      }
      if total == 0.0 {
        return None
      }
      for i = 1; i < n; i = i + 1 {
        uk[i] = uk[i - 1] + (points[i] - points[i - 1]).length() / total
      }
      uk[n] = 1.0
    }
    Centripetal => {
      let mut total = 0.0
      for i = 1; i <= n; i = i + 1 {
        total = total + (points[i] - points[i - 1]).length().sqrt()
      }
      if total == 0.0 {
        return None
      }
      for i = 1; i < n; i = i + 1 {
        uk[i] = uk[i - 1] + (points[i] - points[i - 1]).length().sqrt() / total
      }
      uk[n] = 1.0
    }
  }
  Some(uk)
}

///|
/// Global interpolation of `points` with the given degree and parameterization
/// (default chord-length). Returns a non-rational curve passing through every
/// point. None if there are fewer than degree+1 points or coincident points.
pub fn NurbsCurve3::interpolate(
  points : FixedArray[@f64.DVec3],
  degree : Int,
  param? : ParamMethod = ChordLength,
) -> NurbsCurve3? {
  let n = points.length() - 1
  if degree < 1 || n < degree {
    return None
  }
  let uk = match interp_params(points, param) {
    None => return None
    Some(x) => x
  }
  // Averaged knot vector (A9.1): degree+n+2 knots, clamped ends.
  let m = degree + n + 1
  let knots : FixedArray[Double] = FixedArray::make(m + 1, 0.0)
  for i = 0; i <= degree; i = i + 1 {
    knots[i] = 0.0
  }
  for i = n + 1; i <= m; i = i + 1 {
    knots[i] = 1.0
  }
  for j = 1; j <= n - degree; j = j + 1 {
    let mut sum = 0.0
    for i = j; i <= j + degree - 1; i = i + 1 {
      sum = sum + uk[i]
    }
    knots[degree + j] = sum / degree.to_double()
  }
  let kv = match KnotVector::new(knots) {
    None => return None
    Some(x) => x
  }
  // Collocation matrix A[i][j] = N_j(uk[i]).
  let a = dmat(n + 1, n + 1)
  for i = 0; i <= n; i = i + 1 {
    let span = kv.find_span(degree, n, uk[i])
    let basis = kv.basis_funs(span, degree, uk[i])
    for j = 0; j <= degree; j = j + 1 {
      dmat_set(a, i, span - degree + j, basis[j])
    }
  }
  // Solve for each Cartesian coordinate (A is reused; lu_solve copies it).
  let bx : FixedArray[Double] = FixedArray::make(n + 1, 0.0)
  let by : FixedArray[Double] = FixedArray::make(n + 1, 0.0)
  let bz : FixedArray[Double] = FixedArray::make(n + 1, 0.0)
  for i = 0; i <= n; i = i + 1 {
    bx[i] = points[i].x
    by[i] = points[i].y
    bz[i] = points[i].z
  }
  let px = match lu_solve(a, bx) {
    None => return None
    Some(x) => x
  }
  let py = match lu_solve(a, by) {
    None => return None
    Some(x) => x
  }
  let pz = match lu_solve(a, bz) {
    None => return None
    Some(x) => x
  }
  let ctrl : FixedArray[@f64.DVec3] = FixedArray::make(n + 1, @f64.DVec3::zero())
  for i = 0; i <= n; i = i + 1 {
    ctrl[i] = @f64.DVec3::new(px[i], py[i], pz[i])
  }
  NurbsCurve3::from_points(degree, kv, ctrl)
}
