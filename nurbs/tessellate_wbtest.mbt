// EXACT-layer tessellation tests: grid counts, analytic normals, CCW winding
// consistent with the surface normal, and the cylinder constraint.

test "plane tessellation grid counts and normals" {
  let s = plane_surface()
  let t = s.tessellate(2, 2).unwrap()
  need(t.positions.length() == 9, "3x3 vertices")
  need(t.indices.length() == 24, "8 triangles")
  for i = 0; i < t.normals.length(); i = i + 1 {
    need(t.normals[i].approx_eq(@f64.DVec3::unit_z(), eps=1.0e-12), "normal +Z")
  }
  need(t.positions[4].approx_eq(@f64.DVec3::new(0.5, 0.5, 0.0), eps=1.0e-12), "center vertex")
}

test "tessellation winding is CCW relative to the normal" {
  let s = plane_surface()
  let t = s.tessellate(1, 1).unwrap()
  let a = t.positions[t.indices[0].reinterpret_as_int()]
  let b = t.positions[t.indices[1].reinterpret_as_int()]
  let c = t.positions[t.indices[2].reinterpret_as_int()]
  let n = (b - a).cross(c - a).normalize()
  need(n.approx_eq(@f64.DVec3::unit_z(), eps=1.0e-12), "triangle normal +Z")
}

test "cylinder tessellation stays on the unit cylinder" {
  let s = cylinder_surface()
  let t = s.tessellate(8, 2).unwrap()
  for i = 0; i < t.positions.length(); i = i + 1 {
    let p = t.positions[i]
    need((p.x * p.x + p.y * p.y - 1.0).abs() < 1.0e-12, "on unit cylinder")
  }
}

test "tessellate rejects zero segments" {
  let s = plane_surface()
  need(s.tessellate(0, 2) is None, "segs_u >= 1")
  need(s.tessellate(2, 0) is None, "segs_v >= 1")
}
