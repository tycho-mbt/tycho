// D2 performance gate (roadmap/nurbs-design-comparison.md §5.2): does the generic
// VecSpace kernel monomorphize to zero-cost code, or box / dispatch per point?
// A/B benchmark: generic BSpline[DVec4].evaluate_many vs a hand-written concrete
// (non-generic) DVec4 sweep running the identical algorithm.
// Run: moon bench -p nurbs --target native --release
// Pass criterion: generic throughput within ~10% of concrete.
//
// RESULT (native, release, 10k-point sweep, degree 3, 20 control points):
//   generic reuse-buffer sweep   ~138 µs
//   concrete reuse-buffer sweep  ~138 µs   -> trait dispatch is ZERO-COST
//   generic evaluate_many (old, per-point basis_funs allocation) ~339 µs
//   generic evaluate_many (now, reused buffers)                  ~155 µs
// Conclusion: MoonBit monomorphizes the VecSpace generics (D2 gate PASSED, ~0%
// dispatch overhead). The original 2.4x gap was per-point allocation in
// basis_funs, NOT generics; evaluate_many now reuses scratch buffers (~2.2x
// faster). The residual ~12% vs the bare sweep is validation + Option handling.

///|
fn bench_knots() -> FixedArray[Double] {
  let k : FixedArray[Double] = FixedArray::make(24, 0.0)
  for i = 0; i < 24; i = i + 1 {
    if i < 4 {
      k[i] = 0.0
    } else if i >= 20 {
      k[i] = 1.0
    } else {
      k[i] = (i - 3).to_double() / 17.0
    }
  }
  k
}

///|
fn bench_ctrlpts() -> FixedArray[@f64.DVec4] {
  let pts : FixedArray[@f64.DVec4] = FixedArray::make(20, @f64.DVec4::zero())
  for i = 0; i < 20; i = i + 1 {
    let t = i.to_double()
    pts[i] = @f64.DVec4::new(t, t * t * 0.05, @math.sin(t * 0.3), 1.0)
  }
  pts
}

///|
fn bench_params(n : Int) -> FixedArray[Double] {
  let us : FixedArray[Double] = FixedArray::make(n, 0.0)
  for i = 0; i < n; i = i + 1 {
    us[i] = i.to_double() / (n - 1).to_double()
  }
  us
}

///|
fn bench_bspline() -> BSpline[@f64.DVec4] raise {
  let k = match KnotVector::new(bench_knots()) {
    Some(kv) => kv
    None => fail("bench knots")
  }
  match BSpline::new(3, k, bench_ctrlpts()) {
    Some(b) => b
    None => fail("bench bspline")
  }
}

///|
/// Concrete (non-generic) mirror of BSpline::evaluate_many for DVec4 — identical
/// algorithm, direct value-type ops, no trait dispatch. The A/B baseline.
fn concrete_eval_many(
  degree : Int,
  knots : FixedArray[Double],
  ctrlpts : FixedArray[@f64.DVec4],
  us : FixedArray[Double],
) -> FixedArray[@f64.DVec4] {
  let n = ctrlpts.length() - 1
  let end = knots[n + 1]
  let out : FixedArray[@f64.DVec4] = FixedArray::make(us.length(), @f64.DVec4::zero())
  let mut span = degree
  let basis : FixedArray[Double] = FixedArray::make(degree + 1, 0.0)
  let left : FixedArray[Double] = FixedArray::make(degree + 1, 0.0)
  let right : FixedArray[Double] = FixedArray::make(degree + 1, 0.0)
  for i = 0; i < us.length(); i = i + 1 {
    let u = us[i]
    if u == end {
      span = n
    } else {
      while span < n && u >= knots[span + 1] {
        span = span + 1
      }
    }
    basis[0] = 1.0
    for j = 1; j <= degree; j = j + 1 {
      left[j] = u - knots[span + 1 - j]
      right[j] = knots[span + j] - u
      let mut saved = 0.0
      for r = 0; r < j; r = r + 1 {
        let temp = basis[r] / (right[r + 1] + left[j - r])
        basis[r] = saved + right[r + 1] * temp
        saved = left[j - r] * temp
      }
      basis[j] = saved
    }
    let mut acc = @f64.DVec4::zero()
    for j = 0; j <= degree; j = j + 1 {
      acc = acc + ctrlpts[span - degree + j].scale(basis[j])
    }
    out[i] = acc
  }
  out
}

///|
/// Generic buffer-reusing sweep — identical to concrete_eval_many except it uses
/// the VecSpace trait (vzero/vadd/vscale). Isolates trait-dispatch cost from the
/// per-point allocation that BSpline::evaluate_many's basis_funs incurs.
fn[V : VecSpace] generic_eval_many_reuse(
  degree : Int,
  knots : FixedArray[Double],
  ctrlpts : FixedArray[V],
  us : FixedArray[Double],
) -> FixedArray[V] {
  let n = ctrlpts.length() - 1
  let end = knots[n + 1]
  let out : FixedArray[V] = FixedArray::make(us.length(), V::vzero())
  let mut span = degree
  let basis : FixedArray[Double] = FixedArray::make(degree + 1, 0.0)
  let left : FixedArray[Double] = FixedArray::make(degree + 1, 0.0)
  let right : FixedArray[Double] = FixedArray::make(degree + 1, 0.0)
  for i = 0; i < us.length(); i = i + 1 {
    let u = us[i]
    if u == end {
      span = n
    } else {
      while span < n && u >= knots[span + 1] {
        span = span + 1
      }
    }
    basis[0] = 1.0
    for j = 1; j <= degree; j = j + 1 {
      left[j] = u - knots[span + 1 - j]
      right[j] = knots[span + j] - u
      let mut saved = 0.0
      for r = 0; r < j; r = r + 1 {
        let temp = basis[r] / (right[r + 1] + left[j - r])
        basis[r] = saved + right[r + 1] * temp
        saved = left[j - r] * temp
      }
      basis[j] = saved
    }
    let mut acc = V::vzero()
    for j = 0; j <= degree; j = j + 1 {
      acc = acc.vadd(ctrlpts[span - degree + j].vscale(basis[j]))
    }
    out[i] = acc
  }
  out
}

test "bench: generic evaluate_many 10k (D2)" (b : @bench.T) {
  let bs = bench_bspline()
  let us = bench_params(10000)
  b.bench(fn() {
    let r = bs.evaluate_many(us)
    b.keep(r)
  })
}

test "bench: generic reuse-buffer sweep 10k (D2 dispatch)" (b : @bench.T) {
  let k = bench_knots()
  let pts = bench_ctrlpts()
  let us = bench_params(10000)
  b.bench(fn() {
    let r = generic_eval_many_reuse(3, k, pts, us)
    b.keep(r)
  })
}

test "bench: concrete evaluate_many 10k (baseline)" (b : @bench.T) {
  let k = bench_knots()
  let pts = bench_ctrlpts()
  let us = bench_params(10000)
  b.bench(fn() {
    let r = concrete_eval_many(3, k, pts, us)
    b.keep(r)
  })
}
