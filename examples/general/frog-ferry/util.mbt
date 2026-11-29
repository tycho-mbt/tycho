// Small shared helpers for the Frog Ferry port.

///|
/// Int -> Float (MoonBit float literals default to Double; `Float` needs a
/// real conversion rather than a literal).
pub fn fi(i : Int) -> Float {
  Float::from_double(i.to_double())
}

///|
pub fn fmin(a : Float, b : Float) -> Float {
  if a < b {
    a
  } else {
    b
  }
}

///|
pub fn fmax(a : Float, b : Float) -> Float {
  if a > b {
    a
  } else {
    b
  }
}
