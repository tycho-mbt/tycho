// EXACT layer (design D3): NURBS surface as a tensor product of two B-spline
// directions, stored as a homogeneous (DVec4) control-point grid. Evaluation
// reuses the KnotVector basis machinery (find_span / basis_funs / ders_basis_funs)
// in each direction; the rational division happens only at the projection
// boundary, mirroring the curve factorization (design D2).
//
// Reference: The NURBS Book A4.3 (surface point) / A4.4 (surface derivatives);
// curvo/src/surface/nurbs_surface.rs; geomdl/evaluators.py SurfaceEvaluator.

///|
/// A 3D NURBS surface. Control points are stored row-major in homogeneous form
/// (x*w, y*w, z*w, w): index = i * num_v + j, with i the u-row and j the v-column.
pub(all) struct NurbsSurface3 {
  degree_u : Int
  degree_v : Int
  knots_u : KnotVector
  knots_v : KnotVector
  ctrlpts : FixedArray[@f64.DVec4]
}

///|
fn surface_dims(
  degree_u : Int,
  degree_v : Int,
  knots_u : KnotVector,
  knots_v : KnotVector,
) -> (Int, Int)? {
  if degree_u < 1 || degree_v < 1 {
    return None
  }
  let num_u = knots_u.knots.length() - degree_u - 1
  let num_v = knots_v.knots.length() - degree_v - 1
  if num_u < degree_u + 1 || num_v < degree_v + 1 {
    return None
  }
  Some((num_u, num_v))
}

///|
/// Construct from a homogeneous control-point grid (row-major, num_u * num_v).
pub fn NurbsSurface3::new(
  degree_u : Int,
  degree_v : Int,
  knots_u : KnotVector,
  knots_v : KnotVector,
  ctrlpts : FixedArray[@f64.DVec4],
) -> NurbsSurface3? {
  let (num_u, num_v) = match surface_dims(degree_u, degree_v, knots_u, knots_v) {
    None => return None
    Some(x) => x
  }
  if ctrlpts.length() != num_u * num_v {
    return None
  }
  Some({ degree_u, degree_v, knots_u, knots_v, ctrlpts })
}

///|
/// Construct from Cartesian points + positive weights (row-major grids).
pub fn NurbsSurface3::from_points_weights(
  degree_u : Int,
  degree_v : Int,
  knots_u : KnotVector,
  knots_v : KnotVector,
  points : FixedArray[@f64.DVec3],
  weights : FixedArray[Double],
) -> NurbsSurface3? {
  if points.length() != weights.length() {
    return None
  }
  let hw : FixedArray[@f64.DVec4] = FixedArray::make(
    points.length(),
    @f64.DVec4::zero(),
  )
  for i = 0; i < points.length(); i = i + 1 {
    let w = weights[i]
    if w <= 0.0 {
      return None
    }
    hw[i] = points[i].scale(w).extend_w(w)
  }
  NurbsSurface3::new(degree_u, degree_v, knots_u, knots_v, hw)
}

///|
/// Construct a non-rational surface (all weights 1).
pub fn NurbsSurface3::from_points(
  degree_u : Int,
  degree_v : Int,
  knots_u : KnotVector,
  knots_v : KnotVector,
  points : FixedArray[@f64.DVec3],
) -> NurbsSurface3? {
  let weights : FixedArray[Double] = FixedArray::make(points.length(), 1.0)
  NurbsSurface3::from_points_weights(
    degree_u,
    degree_v,
    knots_u,
    knots_v,
    points,
    weights,
  )
}

///|
pub fn NurbsSurface3::num_u(self : NurbsSurface3) -> Int {
  self.knots_u.knots.length() - self.degree_u - 1
}

///|
pub fn NurbsSurface3::num_v(self : NurbsSurface3) -> Int {
  self.knots_v.knots.length() - self.degree_v - 1
}

///|
/// Homogeneous tensor-product evaluation (A4.3). None outside the domain.
fn eval_homogeneous(
  srf : NurbsSurface3,
  u : Double,
  v : Double,
) -> @f64.DVec4? {
  let nu = srf.num_u()
  let nv = srf.num_v()
  let ku = srf.knots_u.knots
  let kv = srf.knots_v.knots
  if u < ku[srf.degree_u] || u > ku[nu] || v < kv[srf.degree_v] || v > kv[nv] {
    return None
  }
  let span_u = srf.knots_u.find_span(srf.degree_u, nu - 1, u)
  let span_v = srf.knots_v.find_span(srf.degree_v, nv - 1, v)
  let bu = srf.knots_u.basis_funs(span_u, srf.degree_u, u)
  let bv = srf.knots_v.basis_funs(span_v, srf.degree_v, v)
  let mut acc = @f64.DVec4::zero()
  for i = 0; i <= srf.degree_u; i = i + 1 {
    let mut row = @f64.DVec4::zero()
    let base = (span_u - srf.degree_u + i) * nv + (span_v - srf.degree_v)
    for j = 0; j <= srf.degree_v; j = j + 1 {
      row = row + srf.ctrlpts[base + j].scale(bv[j])
    }
    acc = acc + row.scale(bu[i])
  }
  Some(acc)
}

///|
/// Evaluate the surface at (u, v). None outside the domain or at zero weight.
pub fn NurbsSurface3::point_at(
  self : NurbsSurface3,
  u : Double,
  v : Double,
) -> @f64.DVec3? {
  match eval_homogeneous(self, u, v) {
    None => None
    Some(p) => project(p)
  }
}

///|
/// Homogeneous surface point and first partials (S_w, S_u_w, S_v_w) via A4.4
/// with derivative order 1 in each direction.
fn eval_homogeneous_ders1(
  srf : NurbsSurface3,
  u : Double,
  v : Double,
) -> (@f64.DVec4, @f64.DVec4, @f64.DVec4)? {
  let nu = srf.num_u()
  let nv = srf.num_v()
  let ku = srf.knots_u.knots
  let kv = srf.knots_v.knots
  if u < ku[srf.degree_u] || u > ku[nu] || v < kv[srf.degree_v] || v > kv[nv] {
    return None
  }
  let span_u = srf.knots_u.find_span(srf.degree_u, nu - 1, u)
  let span_v = srf.knots_v.find_span(srf.degree_v, nv - 1, v)
  let du = srf.knots_u.ders_basis_funs(span_u, srf.degree_u, u, 1)
  let dv = srf.knots_v.ders_basis_funs(span_v, srf.degree_v, v, 1)
  let mut s = @f64.DVec4::zero()
  let mut su = @f64.DVec4::zero()
  let mut sv = @f64.DVec4::zero()
  for i = 0; i <= srf.degree_u; i = i + 1 {
    let mut row_s = @f64.DVec4::zero()
    let mut row_sv = @f64.DVec4::zero()
    let base = (span_u - srf.degree_u + i) * nv + (span_v - srf.degree_v)
    for j = 0; j <= srf.degree_v; j = j + 1 {
      let p = srf.ctrlpts[base + j]
      row_s = row_s + p.scale(dv[0][j])
      row_sv = row_sv + p.scale(dv[1][j])
    }
    s = s + row_s.scale(du[0][i])
    su = su + row_s.scale(du[1][i])
    sv = sv + row_sv.scale(du[0][i])
  }
  Some((s, su, sv))
}

///|
/// Unit surface normal at (u, v) from the rational first partials:
/// S_u = (A_u - w_u S) / w, S_v = (A_v - w_v S) / w, normal = normalize(S_u x S_v).
/// None outside the domain, at zero weight, or at a degenerate (zero-area) point.
pub fn NurbsSurface3::normal_at(
  self : NurbsSurface3,
  u : Double,
  v : Double,
) -> @f64.DVec3? {
  let (s, su, sv) = match eval_homogeneous_ders1(self, u, v) {
    None => return None
    Some(x) => x
  }
  if s.w == 0.0 {
    return None
  }
  let pt = s.xyz().scale(1.0 / s.w)
  let du = (su.xyz() - pt.scale(su.w)).scale(1.0 / s.w)
  let dv = (sv.xyz() - pt.scale(sv.w)).scale(1.0 / s.w)
  du.cross(dv).try_normalize()
}
