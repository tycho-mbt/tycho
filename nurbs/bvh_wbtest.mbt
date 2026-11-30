// APPROXIMATE-layer BVH tests: the accelerated closest point agrees with direct
// projection, and node bounds contain the curve.

test "bvh closest point matches direct projection" {
  let c = quarter_circle()
  let bvh = c.build_bvh()
  let queries : FixedArray[@f64.DVec3] = [
    @f64.DVec3::new(2.0, 0.0, 0.0),
    @f64.DVec3::new(1.0, 1.0, 0.0),
    @f64.DVec3::new(0.0, 2.0, 0.0),
    @f64.DVec3::new(-1.0, -1.0, 0.0),
  ]
  for i = 0; i < queries.length(); i = i + 1 {
    let direct = c.closest_point(queries[i]).unwrap()
    let via = bvh.closest_point(queries[i]).unwrap()
    need((direct - via).length() < 1.0e-5, "bvh matches direct")
  }
}

test "bvh root bounds contain the curve" {
  let c = quarter_circle()
  let bvh = c.build_bvh()
  let root = bvh.nodes[bvh.root]
  let us : FixedArray[Double] = [0.0, 0.25, 0.5, 0.75, 1.0]
  for i = 0; i < us.length(); i = i + 1 {
    let p = c.point_at(us[i]).unwrap()
    need(p.x >= root.min.x - 1.0e-9 && p.x <= root.max.x + 1.0e-9, "x in bounds")
    need(p.y >= root.min.y - 1.0e-9 && p.y <= root.max.y + 1.0e-9, "y in bounds")
  }
}
