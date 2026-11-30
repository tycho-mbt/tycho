// M3 boolean tests: point-in-polygon, convex clipping, and Greiner–Hormann
// union/intersection/difference areas on two overlapping squares.

///|
fn area2(poly : Array[@f64.DVec2]) -> Double {
  let mut s = 0.0
  let n = poly.length()
  let mut j = n - 1
  for i = 0; i < n; i = i + 1 {
    s = s + poly[j].x * poly[i].y - poly[i].x * poly[j].y
    j = i
  }
  (s * 0.5).abs()
}

///|
fn square_a() -> Array[@f64.DVec2] {
  [
    @f64.DVec2::new(0.0, 0.0),
    @f64.DVec2::new(2.0, 0.0),
    @f64.DVec2::new(2.0, 2.0),
    @f64.DVec2::new(0.0, 2.0),
  ]
}

///|
fn square_b() -> Array[@f64.DVec2] {
  [
    @f64.DVec2::new(1.0, 1.0),
    @f64.DVec2::new(3.0, 1.0),
    @f64.DVec2::new(3.0, 3.0),
    @f64.DVec2::new(1.0, 3.0),
  ]
}

test "point in polygon" {
  let sq = square_a()
  need(point_in_polygon(@f64.DVec2::new(1.0, 1.0), sq), "inside")
  need(!point_in_polygon(@f64.DVec2::new(3.0, 3.0), sq), "outside")
}

test "convex clip intersection area" {
  let r = clip_convex(square_a(), square_b())
  need((area2(r) - 1.0).abs() < 1.0e-9, "overlap area 1")
}

test "boolean intersection area" {
  let inter = boolean_polygons(square_a(), square_b(), Intersection)
  need(inter.length() == 1, "one overlap region")
  need((area2(inter[0]) - 1.0).abs() < 1.0e-6, "intersection area 1")
}

test "boolean union area" {
  let union = boolean_polygons(square_a(), square_b(), Union)
  let mut total = 0.0
  for i = 0; i < union.length(); i = i + 1 {
    total = total + area2(union[i])
  }
  need((total - 7.0).abs() < 1.0e-6, "union area 7")
}

test "boolean difference area" {
  let diff = boolean_polygons(square_a(), square_b(), Difference)
  let mut total = 0.0
  for i = 0; i < diff.length(); i = i + 1 {
    total = total + area2(diff[i])
  }
  need((total - 3.0).abs() < 1.0e-6, "difference area 3")
}
