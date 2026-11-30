// INTERNAL dense linear algebra (design D1/D3). Private to this package — NOT a
// public general-purpose library (ADR-001 forbids dynamic matrices in tycho_math,
// and the unconstrained design keeps this kernel-internal). Only what NURBS
// interpolation/fitting needs: a row-major dense matrix and LU solve with partial
// pivoting. References: verb/core/Mat.hx, geomdl/_linalg.py.

///|
priv struct DMat {
  rows : Int
  cols : Int
  data : FixedArray[Double] // row-major
}

///|
fn dmat(rows : Int, cols : Int) -> DMat {
  { rows, cols, data: FixedArray::make(rows * cols, 0.0) }
}

///|
fn dmat_set(m : DMat, i : Int, j : Int, v : Double) -> Unit {
  m.data[i * m.cols + j] = v
}

///|
/// Solve A x = b for a square A by Gaussian elimination with partial pivoting.
/// A and b are copied (not mutated). Returns None if A is (numerically) singular.
fn lu_solve(a : DMat, b : FixedArray[Double]) -> FixedArray[Double]? {
  let n = a.rows
  if n != a.cols || b.length() != n {
    return None
  }
  let mat : FixedArray[Double] = FixedArray::make(n * n, 0.0)
  for i = 0; i < n * n; i = i + 1 {
    mat[i] = a.data[i]
  }
  let rhs : FixedArray[Double] = FixedArray::make(n, 0.0)
  for i = 0; i < n; i = i + 1 {
    rhs[i] = b[i]
  }
  for k = 0; k < n; k = k + 1 {
    // Partial pivot: largest magnitude in column k at or below row k.
    let mut piv = k
    let mut maxv = mat[k * n + k].abs()
    for i = k + 1; i < n; i = i + 1 {
      let v = mat[i * n + k].abs()
      if v > maxv {
        maxv = v
        piv = i
      }
    }
    if maxv < 1.0e-14 {
      return None
    }
    if piv != k {
      for j = 0; j < n; j = j + 1 {
        let tmp = mat[k * n + j]
        mat[k * n + j] = mat[piv * n + j]
        mat[piv * n + j] = tmp
      }
      let tmp = rhs[k]
      rhs[k] = rhs[piv]
      rhs[piv] = tmp
    }
    for i = k + 1; i < n; i = i + 1 {
      let factor = mat[i * n + k] / mat[k * n + k]
      for j = k + 1; j < n; j = j + 1 {
        mat[i * n + j] = mat[i * n + j] - factor * mat[k * n + j]
      }
      rhs[i] = rhs[i] - factor * rhs[k]
      mat[i * n + k] = 0.0
    }
  }
  // Back substitution.
  let x : FixedArray[Double] = FixedArray::make(n, 0.0)
  let mut i = n - 1
  while i >= 0 {
    let mut sum = rhs[i]
    for j = i + 1; j < n; j = j + 1 {
      sum = sum - mat[i * n + j] * x[j]
    }
    x[i] = sum / mat[i * n + i]
    i = i - 1
  }
  Some(x)
}

///|
/// Least-squares solve of an overdetermined m x n system (m >= n) via Householder
/// QR: minimizes ||A x - b||. Preferred over normal equations (N^T N) because it
/// does not square the condition number (design D4). None if rank-deficient.
fn qr_solve(a : DMat, b : FixedArray[Double]) -> FixedArray[Double]? {
  let m = a.rows
  let n = a.cols
  if m < n || b.length() != m {
    return None
  }
  let r : FixedArray[Double] = FixedArray::make(m * n, 0.0)
  for i = 0; i < m * n; i = i + 1 {
    r[i] = a.data[i]
  }
  let qty : FixedArray[Double] = FixedArray::make(m, 0.0)
  for i = 0; i < m; i = i + 1 {
    qty[i] = b[i]
  }
  for k = 0; k < n; k = k + 1 {
    let mut norm = 0.0
    for i = k; i < m; i = i + 1 {
      norm = norm + r[i * n + k] * r[i * n + k]
    }
    norm = norm.sqrt()
    if norm < 1.0e-14 {
      return None
    }
    let alpha = if r[k * n + k] > 0.0 { -norm } else { norm }
    let v : FixedArray[Double] = FixedArray::make(m, 0.0)
    for i = k; i < m; i = i + 1 {
      v[i] = r[i * n + k]
    }
    v[k] = v[k] - alpha
    let mut vnorm2 = 0.0
    for i = k; i < m; i = i + 1 {
      vnorm2 = vnorm2 + v[i] * v[i]
    }
    if vnorm2 > 1.0e-28 {
      for j = k; j < n; j = j + 1 {
        let mut dot = 0.0
        for i = k; i < m; i = i + 1 {
          dot = dot + v[i] * r[i * n + j]
        }
        let f = 2.0 * dot / vnorm2
        for i = k; i < m; i = i + 1 {
          r[i * n + j] = r[i * n + j] - f * v[i]
        }
      }
      let mut dot = 0.0
      for i = k; i < m; i = i + 1 {
        dot = dot + v[i] * qty[i]
      }
      let f = 2.0 * dot / vnorm2
      for i = k; i < m; i = i + 1 {
        qty[i] = qty[i] - f * v[i]
      }
    }
    r[k * n + k] = alpha
    for i = k + 1; i < m; i = i + 1 {
      r[i * n + k] = 0.0
    }
  }
  let x : FixedArray[Double] = FixedArray::make(n, 0.0)
  let mut i = n - 1
  while i >= 0 {
    let mut sum = qty[i]
    for j = i + 1; j < n; j = j + 1 {
      sum = sum - r[i * n + j] * x[j]
    }
    if r[i * n + i].abs() < 1.0e-14 {
      return None
    }
    x[i] = sum / r[i * n + i]
    i = i - 1
  }
  Some(x)
}
