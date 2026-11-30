// EXACT layer (design D3): knot vector algebra and Cox–de Boor basis functions.
//
// Everything here is an exact rational/polynomial identity — NO tolerance
// parameter appears in this file. Correctness is asserted via algebraic
// invariants (partition of unity, non-negativity, span correctness), not via
// geometric residuals. References: The NURBS Book (Piegl & Tiller) A2.1–A2.3;
// geomdl/helpers.py; curvo/src/knot/.

///|
/// A non-decreasing knot vector. Validated at construction; the consistency
/// relation `len == degree + num_ctrlpts + 1` is enforced by `BSpline::new`.
pub(all) struct KnotVector {
  knots : FixedArray[Double]
}

///|
/// Build a knot vector, rejecting empty or strictly-decreasing sequences.
pub fn KnotVector::new(knots : FixedArray[Double]) -> KnotVector? {
  if knots.length() < 2 {
    return None
  }
  for i = 1; i < knots.length(); i = i + 1 {
    if knots[i] < knots[i - 1] {
      return None
    }
  }
  Some({ knots, })
}

///|
/// Allocate a rows x cols table with INDEPENDENT row arrays. `FixedArray::make`
/// would otherwise alias a single inner array across every row.
fn zeros2d(rows : Int, cols : Int) -> FixedArray[FixedArray[Double]] {
  let table : FixedArray[FixedArray[Double]] = FixedArray::make(rows, [])
  for i = 0; i < rows; i = i + 1 {
    table[i] = FixedArray::make(cols, 0.0)
  }
  table
}

///|
/// First parameter of the valid domain: U[degree].
pub fn KnotVector::domain_start(self : KnotVector, degree : Int) -> Double {
  self.knots[degree]
}

///|
/// Last parameter of the valid domain: U[num_ctrlpts]. `n` is the last control
/// point index (num_ctrlpts - 1).
pub fn KnotVector::domain_end(self : KnotVector, n : Int) -> Double {
  self.knots[n + 1]
}

///|
/// Algorithm A2.1: find the knot span index `i` with U[i] <= u < U[i+1].
/// `n` is the last control point index. The right end u == U[n+1] maps to n.
/// Assumes u is within the domain (callers validate).
pub fn KnotVector::find_span(
  self : KnotVector,
  degree : Int,
  n : Int,
  u : Double,
) -> Int {
  if u == self.knots[n + 1] {
    return n
  }
  let mut low = degree
  let mut high = n + 1
  let mut mid = (low + high) / 2
  while u < self.knots[mid] || u >= self.knots[mid + 1] {
    if u < self.knots[mid] {
      high = mid
    } else {
      low = mid
    }
    mid = (low + high) / 2
  }
  mid
}

///|
/// Algorithm A2.2: the `degree + 1` nonzero basis functions N_{span-degree..span}
/// at parameter `u`. They are non-negative and sum to 1 (partition of unity).
pub fn KnotVector::basis_funs(
  self : KnotVector,
  span : Int,
  degree : Int,
  u : Double,
) -> FixedArray[Double] {
  let basis : FixedArray[Double] = FixedArray::make(degree + 1, 0.0)
  let left : FixedArray[Double] = FixedArray::make(degree + 1, 0.0)
  let right : FixedArray[Double] = FixedArray::make(degree + 1, 0.0)
  basis[0] = 1.0
  for j = 1; j <= degree; j = j + 1 {
    left[j] = u - self.knots[span + 1 - j]
    right[j] = self.knots[span + j] - u
    let mut saved = 0.0
    for r = 0; r < j; r = r + 1 {
      let temp = basis[r] / (right[r + 1] + left[j - r])
      basis[r] = saved + right[r + 1] * temp
      saved = left[j - r] * temp
    }
    basis[j] = saved
  }
  basis
}

///|
/// Evaluate a single basis function N_{j,degree}(u). `n` is the last control
/// point index. Returns 0 outside the support or domain.
pub fn KnotVector::basis_one(
  self : KnotVector,
  degree : Int,
  n : Int,
  j : Int,
  u : Double,
) -> Double {
  if j < 0 || j > n {
    return 0.0
  }
  if u < self.knots[degree] || u > self.knots[n + 1] {
    return 0.0
  }
  let span = self.find_span(degree, n, u)
  if j < span - degree || j > span {
    return 0.0
  }
  let basis = self.basis_funs(span, degree, u)
  basis[j - (span - degree)]
}

///|
/// Algorithm A2.3: derivatives of the nonzero basis functions up to order `d`
/// (d <= degree). Returns a (d+1) x (degree+1) row-major table: ders[k][j] is
/// the k-th derivative of N_{span-degree+j}. Row 0 equals `basis_funs`.
pub fn KnotVector::ders_basis_funs(
  self : KnotVector,
  span : Int,
  degree : Int,
  u : Double,
  d : Int,
) -> FixedArray[FixedArray[Double]] {
  let ndu = zeros2d(degree + 1, degree + 1)
  let left : FixedArray[Double] = FixedArray::make(degree + 1, 0.0)
  let right : FixedArray[Double] = FixedArray::make(degree + 1, 0.0)
  ndu[0][0] = 1.0
  for j = 1; j <= degree; j = j + 1 {
    left[j] = u - self.knots[span + 1 - j]
    right[j] = self.knots[span + j] - u
    let mut saved = 0.0
    for r = 0; r < j; r = r + 1 {
      // Lower triangle
      ndu[j][r] = right[r + 1] + left[j - r]
      let temp = ndu[r][j - 1] / ndu[j][r]
      // Upper triangle
      ndu[r][j] = saved + right[r + 1] * temp
      saved = left[j - r] * temp
    }
    ndu[j][j] = saved
  }
  // Load the basis functions themselves (row 0 of the result).
  let ders = zeros2d(d + 1, degree + 1)
  for j = 0; j <= degree; j = j + 1 {
    ders[0][j] = ndu[j][degree]
  }
  // Compute the derivative table.
  let a = zeros2d(2, degree + 1)
  for r = 0; r <= degree; r = r + 1 {
    let mut s1 = 0
    let mut s2 = 1
    a[0][0] = 1.0
    for k = 1; k <= d; k = k + 1 {
      let mut der = 0.0
      let rk = r - k
      let pk = degree - k
      if r >= k {
        a[s2][0] = a[s1][0] / ndu[pk + 1][rk]
        der = a[s2][0] * ndu[rk][pk]
      }
      let j1 = if rk >= -1 { 1 } else { -rk }
      let j2 = if r - 1 <= pk { k - 1 } else { degree - r }
      for j = j1; j <= j2; j = j + 1 {
        a[s2][j] = (a[s1][j] - a[s1][j - 1]) / ndu[pk + 1][rk + j]
        der = der + a[s2][j] * ndu[rk + j][pk]
      }
      if r <= pk {
        a[s2][k] = -a[s1][k - 1] / ndu[pk + 1][r]
        der = der + a[s2][k] * ndu[r][pk]
      }
      ders[k][r] = der
      let tmp = s1
      s1 = s2
      s2 = tmp
    }
  }
  // Multiply through by the correct factorial factors.
  let mut r = degree
  for k = 1; k <= d; k = k + 1 {
    for j = 0; j <= degree; j = j + 1 {
      ders[k][j] = ders[k][j] * r.to_double()
    }
    r = r * (degree - k)
  }
  ders
}
