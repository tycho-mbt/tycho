// APPROXIMATE-layer intersection tests: crossing lines, a line piercing a plane,
// and two planes meeting along a line.

test "intersect two crossing lines" {
  let c1 = line_from(@f64.DVec3::new(0.0, 0.0, 0.0), @f64.DVec3::new(2.0, 2.0, 0.0))
  let c2 = line_from(@f64.DVec3::new(0.0, 2.0, 0.0), @f64.DVec3::new(2.0, 0.0, 0.0))
  let xs = intersect_curves(c1, c2)
  let mut found = false
  for i = 0; i < xs.length(); i = i + 1 {
    let (u, v) = xs[i]
    if (u - 0.5).abs() < 1.0e-3 && (v - 0.5).abs() < 1.0e-3 {
      found = true
    }
  }
  need(found, "crossing at parameter (0.5, 0.5)")
}

test "intersect a line piercing a plane" {
  let c = line_from(@f64.DVec3::new(0.5, 0.5, -1.0), @f64.DVec3::new(0.5, 0.5, 1.0))
  let s = plane_surface()
  let xs = intersect_curve_surface(c, s)
  need(xs.length() >= 1, "line meets plane")
  let mut found = false
  for i = 0; i < xs.length(); i = i + 1 {
    let (cu, _, _) = xs[i]
    let p = c.point_at(cu).unwrap()
    if (p - @f64.DVec3::new(0.5, 0.5, 0.0)).length() < 1.0e-4 {
      found = true
    }
  }
  need(found, "piercing at (0.5, 0.5, 0)")
}

test "intersect two planes along a line" {
  let p1 = plane_surface()
  let l0 = line_from(@f64.DVec3::new(0.0, 0.5, 0.0), @f64.DVec3::new(1.0, 0.5, 0.0))
  let l1 = line_from(@f64.DVec3::new(0.0, 0.5, 1.0), @f64.DVec3::new(1.0, 0.5, 1.0))
  let p2 = NurbsSurface3::loft([l0, l1]).unwrap()
  let xs = intersect_surfaces(p1, p2)
  need(xs.length() >= 1, "planes meet")
  for i = 0; i < xs.length(); i = i + 1 {
    let (u1, v1, u2, v2) = xs[i]
    let a = p1.point_at(u1, v1).unwrap()
    let b = p2.point_at(u2, v2).unwrap()
    need((a - b).length() < 1.0e-5, "solution on both surfaces")
    need(a.z.abs() < 1.0e-5, "on z=0")
    need((a.y - 0.5).abs() < 1.0e-5, "on y=0.5")
  }
}
