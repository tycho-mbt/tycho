// M3 CDT tests: triangulation area coverage, constraint-edge recovery, and an
// interior point.

///|
fn total_area(pts : Array[@f64.DVec2], tris : Array[(Int, Int, Int)]) -> Double {
  let mut area = 0.0
  for i = 0; i < tris.length(); i = i + 1 {
    let (a, b, c) = tris[i]
    area = area + tri_area2(pts[a], pts[b], pts[c]).abs() * 0.5
  }
  area
}

test "cdt triangulates a square" {
  let pts : Array[@f64.DVec2] = [
    @f64.DVec2::new(0.0, 0.0),
    @f64.DVec2::new(1.0, 0.0),
    @f64.DVec2::new(1.0, 1.0),
    @f64.DVec2::new(0.0, 1.0),
  ]
  let tris = cdt(pts, [])
  need(tris.length() == 2, "two triangles")
  need((total_area(pts, tris) - 1.0).abs() < 1.0e-9, "area 1")
}

test "cdt recovers a diagonal constraint" {
  let pts : Array[@f64.DVec2] = [
    @f64.DVec2::new(0.0, 0.0),
    @f64.DVec2::new(1.0, 0.0),
    @f64.DVec2::new(1.0, 1.0),
    @f64.DVec2::new(0.0, 1.0),
  ]
  let tris = cdt(pts, [(0, 2)])
  need(has_edge(tris, 0, 2), "constraint diagonal present")
  need((total_area(pts, tris) - 1.0).abs() < 1.0e-9, "area preserved")
}

test "cdt with an interior point covers the area" {
  let pts : Array[@f64.DVec2] = [
    @f64.DVec2::new(0.0, 0.0),
    @f64.DVec2::new(2.0, 0.0),
    @f64.DVec2::new(2.0, 2.0),
    @f64.DVec2::new(0.0, 2.0),
    @f64.DVec2::new(1.0, 1.0),
  ]
  let tris = cdt(pts, [])
  need((total_area(pts, tris) - 4.0).abs() < 1.0e-9, "area 4")
  let mut uses_center = false
  for i = 0; i < tris.length(); i = i + 1 {
    let (a, b, c) = tris[i]
    if a == 4 || b == 4 || c == 4 {
      uses_center = true
    }
  }
  need(uses_center, "interior point used")
}
