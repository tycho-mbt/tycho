// EXACT layer (design D1/D3): surface tessellation into a NEUTRAL mesh record.
// The core stays math-only — it outputs parametric-sample data (positions /
// normals / uvs / indices as Double vectors), NOT the geometry module's MeshData.
// The optional adapter module `tycho_nurbs_mesh` converts this to MeshData (ports
// & adapters, design D1). This increment uses a uniform parameter grid;
// curvature-adaptive refinement is a later refinement.
//
// Winding: triangles are CCW relative to the analytic normal S_u x S_v. UVs are
// the normalized (u, v) surface parameters.

///|
/// A neutral triangle mesh in Double precision. Core output; the mesh adapter
/// down-casts to Float `MeshData` at the boundary.
pub(all) struct Tessellation {
  positions : FixedArray[@f64.DVec3]
  normals : FixedArray[@f64.DVec3]
  uvs : FixedArray[@f64.DVec2]
  indices : FixedArray[UInt]
}

///|
/// Tessellate the surface on a uniform (segs_u x segs_v) parameter grid into
/// (segs_u+1)*(segs_v+1) vertices and 2*segs_u*segs_v triangles. Normals are
/// analytic (zero fallback at degenerate points). None if segs < 1 or evaluation
/// fails.
pub fn NurbsSurface3::tessellate(
  self : NurbsSurface3,
  segs_u : Int,
  segs_v : Int,
) -> Tessellation? {
  if segs_u < 1 || segs_v < 1 {
    return None
  }
  let nu = self.num_u()
  let nv = self.num_v()
  let ku = self.knots_u.knots
  let kv = self.knots_v.knots
  let u0 = ku[self.degree_u]
  let u1 = ku[nu]
  let v0 = kv[self.degree_v]
  let v1 = kv[nv]
  let rows = segs_u + 1
  let cols = segs_v + 1
  let nverts = rows * cols
  let positions : FixedArray[@f64.DVec3] = FixedArray::make(nverts, @f64.DVec3::zero())
  let normals : FixedArray[@f64.DVec3] = FixedArray::make(nverts, @f64.DVec3::zero())
  let uvs : FixedArray[@f64.DVec2] = FixedArray::make(nverts, @f64.DVec2::zero())
  for i = 0; i < rows; i = i + 1 {
    let tu = i.to_double() / segs_u.to_double()
    let u = u0 + (u1 - u0) * tu
    for j = 0; j < cols; j = j + 1 {
      let tv = j.to_double() / segs_v.to_double()
      let v = v0 + (v1 - v0) * tv
      let idx = i * cols + j
      let p = match self.point_at(u, v) {
        None => return None
        Some(x) => x
      }
      positions[idx] = p
      normals[idx] = match self.normal_at(u, v) {
        None => @f64.DVec3::zero()
        Some(x) => x
      }
      uvs[idx] = @f64.DVec2::new(tu, tv)
    }
  }
  let ntris = 2 * segs_u * segs_v
  let indices : FixedArray[UInt] = FixedArray::make(ntris * 3, (0 : UInt))
  let mut t = 0
  for i = 0; i < segs_u; i = i + 1 {
    for j = 0; j < segs_v; j = j + 1 {
      let a = i * cols + j
      let b = (i + 1) * cols + j
      let c = i * cols + (j + 1)
      let d = (i + 1) * cols + (j + 1)
      // CCW relative to S_u x S_v: (a, b, d) and (a, d, c).
      indices[t] = a.reinterpret_as_uint()
      indices[t + 1] = b.reinterpret_as_uint()
      indices[t + 2] = d.reinterpret_as_uint()
      indices[t + 3] = a.reinterpret_as_uint()
      indices[t + 4] = d.reinterpret_as_uint()
      indices[t + 5] = c.reinterpret_as_uint()
      t = t + 6
    }
  }
  Some({ positions, normals, uvs, indices })
}
