// EXACT-layer invariants: knot validation, span correctness, basis partition of
// unity and non-negativity. These are polynomial identities — no tolerance.

///|
fn need(cond : Bool, what : StringView) -> Unit raise {
  if !cond {
    fail(what)
  }
}

///|
fn kv(knots : FixedArray[Double]) -> KnotVector raise {
  match KnotVector::new(knots) {
    Some(k) => k
    None => fail("invalid knot vector in test")
  }
}

test "knot vector rejects decreasing and too-short" {
  need(KnotVector::new([0.0, 1.0, 0.5]) is None, "decreasing rejected")
  need(KnotVector::new([0.0]) is None, "too short rejected")
  need(KnotVector::new([0.0, 0.0, 1.0, 1.0]) is Some(_), "valid accepted")
}

test "find_span clamped quadratic" {
  let k = kv([0.0, 0.0, 0.0, 1.0, 1.0, 1.0])
  need(k.find_span(2, 2, 0.0) == 2, "span at 0")
  need(k.find_span(2, 2, 0.5) == 2, "span at 0.5")
  need(k.find_span(2, 2, 1.0) == 2, "span at 1")
}

test "find_span multi-span" {
  let k = kv([0.0, 0.0, 0.0, 0.5, 1.0, 1.0, 1.0])
  need(k.find_span(2, 3, 0.25) == 2, "span at 0.25")
  need(k.find_span(2, 3, 0.5) == 3, "span at 0.5")
  need(k.find_span(2, 3, 0.75) == 3, "span at 0.75")
  need(k.find_span(2, 3, 1.0) == 3, "span at 1")
}

test "basis functions partition of unity and non-negativity" {
  let k = kv([0.0, 0.0, 0.0, 0.5, 1.0, 1.0, 1.0])
  let params : FixedArray[Double] = [0.0, 0.1, 0.25, 0.5, 0.7, 0.9, 1.0]
  for i = 0; i < params.length(); i = i + 1 {
    let u = params[i]
    let span = k.find_span(2, 3, u)
    let basis = k.basis_funs(span, 2, u)
    let mut sum = 0.0
    for j = 0; j < basis.length(); j = j + 1 {
      need(basis[j] >= 0.0, "basis non-negative")
      sum = sum + basis[j]
    }
    need((sum - 1.0).abs() < 1.0e-12, "partition of unity")
  }
}

test "ders_basis_funs row0 equals basis_funs" {
  let k = kv([0.0, 0.0, 0.0, 0.5, 1.0, 1.0, 1.0])
  let u = 0.3
  let span = k.find_span(2, 3, u)
  let basis = k.basis_funs(span, 2, u)
  let ders = k.ders_basis_funs(span, 2, u, 2)
  for j = 0; j < basis.length(); j = j + 1 {
    need((ders[0][j] - basis[j]).abs() < 1.0e-12, "ders row0 == basis")
  }
}
