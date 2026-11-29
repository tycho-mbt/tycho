// Shoreline props — emergent boulders (which the boat collides with),
// submerged rocks, reed & cattail clusters, bank bushes and trees, plus
// scattered pebbles on the shallow floor. All deterministic, all instanced.

///|
pub struct Props {
  rock_nodes : Array[@t3d.NodeId]
}

///|
fn place(
  renderer : @t3d.Renderer3D,
  scene : @t3d.Scene,
  mesh : @t3d.MeshHandle,
  mat : @t3d.MaterialHandle,
  x : Float,
  y : Float,
  z : Float,
  sx : Float,
  sy : Float,
  sz : Float,
  yaw : Float,
) -> @t3d.NodeId {
  renderer.create_mesh_node(
    scene,
    mesh,
    mat,
    transform=@tmath.Transform::new(
      @tmath.Vec3::new(x, y, z),
      @tmath.Quat::from_axis_angle(@tmath.Vec3::new((0.0 : Float), (1.0 : Float), (0.0 : Float)), yaw),
      @tmath.Vec3::new(sx, sy, sz),
    ),
  )
}

///|
pub fn Props::new(
  renderer : @t3d.Renderer3D,
  scene : @t3d.Scene,
  pond : PondData,
  theme : Theme,
) -> Props raise {
  let rng = create_rng(90210)
  let group = scene.add_group(name="Props")

  let rock_mesh = renderer.upload_mesh(@tgeo.icosahedron(radius=(1.0 : Float), detail=1))
  let rock_mat = renderer.create_material(
    @t3d.MaterialDesc::standard(lin_rgba(@tmath.Vec3::new((0.50 : Float), (0.52 : Float), (0.51 : Float))), roughness=(0.86 : Float)),
  )
  let submerged_mat = renderer.create_material(
    @t3d.MaterialDesc::standard(lin_rgba(@tmath.Vec3::new((0.42 : Float), (0.40 : Float), (0.35 : Float))), roughness=(0.9 : Float)),
  )
  let moss_mat = renderer.create_material(
    @t3d.MaterialDesc::standard(lin_rgba(@tmath.Vec3::new((0.42 : Float), (0.60 : Float), (0.29 : Float))), roughness=(0.9 : Float)),
  )
  let reed_mesh = renderer.upload_mesh(
    @tgeo.cylinder(radius_top=(0.02 : Float), radius_bottom=(0.035 : Float), height=(1.0 : Float), radial_segments=5),
  )
  let reed_mat = renderer.create_material(
    @t3d.MaterialDesc::standard(mat_rgba(@tmath.Vec3::new((0.24 : Float), (0.47 : Float), (0.20 : Float))), roughness=(0.78 : Float)),
  )
  let cattail_mesh = renderer.upload_mesh(
    @tgeo.capsule(radius=(0.06 : Float), length=(0.22 : Float), cap_segments=3, radial_segments=6),
  )
  let cattail_mat = renderer.create_material(
    @t3d.MaterialDesc::standard(mat_rgba(@tmath.Vec3::new((0.44 : Float), (0.26 : Float), (0.14 : Float))), roughness=(0.85 : Float)),
  )
  let trunk_mesh = renderer.upload_mesh(
    @tgeo.cylinder(radius_top=(0.10 : Float), radius_bottom=(0.16 : Float), height=(1.0 : Float), radial_segments=7),
  )
  let trunk_mat = renderer.create_material(
    @t3d.MaterialDesc::standard(mat_rgba(@tmath.Vec3::new((0.42 : Float), (0.30 : Float), (0.20 : Float))), roughness=(0.9 : Float)),
  )
  let canopy_mesh = renderer.upload_mesh(@tgeo.icosahedron(radius=(1.0 : Float), detail=1))
  let canopy_mat = renderer.create_material(
    @t3d.MaterialDesc::standard(mat_rgba(@tmath.Vec3::new((0.36 : Float), (0.62 : Float), (0.26 : Float))), roughness=(0.9 : Float)),
  )
  let canopy_mat2 = renderer.create_material(
    @t3d.MaterialDesc::standard(mat_rgba(@tmath.Vec3::new((0.46 : Float), (0.72 : Float), (0.30 : Float))), roughness=(0.9 : Float)),
  )
  let pebble_mesh = renderer.upload_mesh(@tgeo.sphere(radius=(1.0 : Float), width_segments=8, height_segments=6))
  let pebble_mat = renderer.create_material(
    @t3d.MaterialDesc::standard(mat_rgba(@tmath.Vec3::new((0.72 : Float), (0.66 : Float), (0.48 : Float))), roughness=(0.84 : Float)),
  )

  let rock_nodes : Array[@t3d.NodeId] = []

  // Emergent boulders hugging the shoreline: collision obstacles + foam.
  for i = 0; i < 12; i = i + 1 {
    let angle = rng() * (6.283185307179586 : Float)
    let shore = pond_shore_radius(angle)
    let r = shore * ((0.90 : Float) + rng() * (0.08 : Float))
    let x = @tmath.cos(angle) * r
    let z = @tmath.sin(angle) * r
    let floor_y = sample_floor_height(x, z)
    let size = (0.7 : Float) + rng() * (1.1 : Float)
    let node = place(
      renderer,
      scene,
      rock_mesh,
      rock_mat,
      x,
      floor_y + size * (0.25 : Float),
      z,
      size,
      size * ((0.7 : Float) + rng() * (0.4 : Float)),
      size * ((0.8 : Float) + rng() * (0.4 : Float)),
      rng() * (6.283185307179586 : Float),
    )
    let _ = node
    rock_nodes.push(node)
    pond.obstacles.push((x, z, size * (0.9 : Float), floor_y + size * (0.6 : Float)))
    // Moss cap on the taller boulders.
    if rng() < (0.6 : Float) {
      let _moss = place(
        renderer,
        scene,
        canopy_mesh,
        moss_mat,
        x,
        floor_y + size * (0.62 : Float),
        z,
        size * (0.72 : Float),
        size * (0.22 : Float),
        size * (0.72 : Float),
        rng() * (6.283185307179586 : Float),
      )
    }
  }

  // Submerged rocks in the shallows.
  for i = 0; i < 10; i = i + 1 {
    let angle = rng() * (6.283185307179586 : Float)
    let shore = pond_shore_radius(angle)
    let r = shore * ((0.55 : Float) + rng() * (0.3 : Float))
    let x = @tmath.cos(angle) * r
    let z = @tmath.sin(angle) * r
    let floor_y = sample_floor_height(x, z)
    if floor_y < -(0.4 : Float) {
      let size = (0.5 : Float) + rng() * (0.9 : Float)
      let _n = place(
        renderer,
        scene,
        rock_mesh,
        submerged_mat,
        x,
        floor_y + size * (0.2 : Float),
        z,
        size,
        size * (0.6 : Float),
        size,
        rng() * (6.283185307179586 : Float),
      )
    }
  }

  // Reed / cattail clusters on the wet bank.
  for c = 0; c < 26; c = c + 1 {
    let angle = rng() * (6.283185307179586 : Float)
    let shore = pond_shore_radius(angle)
    let r = shore * ((0.99 : Float) + rng() * (0.07 : Float))
    let cx = @tmath.cos(angle) * r
    let cz = @tmath.sin(angle) * r
    let stems = 3 + (rng() * (4.0 : Float)).to_int()
    for s = 0; s < stems; s = s + 1 {
      let x = cx + (rng() - (0.5 : Float)) * (1.4 : Float)
      let z = cz + (rng() - (0.5 : Float)) * (1.4 : Float)
      let y = sample_floor_height(x, z)
      if y < -(0.3 : Float) || y > (0.9 : Float) {
        continue
      }
      let h = (1.1 : Float) + rng() * (0.9 : Float)
      let _stem = place(
        renderer,
        scene,
        reed_mesh,
        reed_mat,
        x,
        y + h * (0.5 : Float),
        z,
        (1.0 : Float),
        h,
        (1.0 : Float),
        rng() * (6.283185307179586 : Float),
      )
      if rng() < (0.45 : Float) {
        let _head = place(
          renderer,
          scene,
          cattail_mesh,
          cattail_mat,
          x,
          y + h + (0.1 : Float),
          z,
          (1.0 : Float),
          (1.0 : Float),
          (1.0 : Float),
          (0.0 : Float),
        )
      }
    }
  }

  // Bank trees and bushes beyond the shoreline.
  for t = 0; t < 14; t = t + 1 {
    let angle = rng() * (6.283185307179586 : Float)
    let shore = pond_shore_radius(angle)
    let r = shore * ((1.10 : Float) + rng() * (0.16 : Float))
    let x = @tmath.cos(angle) * r
    let z = @tmath.sin(angle) * r
    let y = sample_floor_height(x, z)
    let trunk_h = (1.4 : Float) + rng() * (1.2 : Float)
    let _trunk = place(
      renderer,
      scene,
      trunk_mesh,
      trunk_mat,
      x,
      y + trunk_h * (0.5 : Float),
      z,
      (1.0 : Float),
      trunk_h,
      (1.0 : Float),
      (0.0 : Float),
    )
    let canopy_r = (1.1 : Float) + rng() * (1.0 : Float)
    let _c1 = place(
      renderer,
      scene,
      canopy_mesh,
      if rng() < (0.5 : Float) { canopy_mat } else { canopy_mat2 },
      x,
      y + trunk_h + canopy_r * (0.5 : Float),
      z,
      canopy_r,
      canopy_r * (0.85 : Float),
      canopy_r,
      rng() * (6.283185307179586 : Float),
    )
    let _c2 = place(
      renderer,
      scene,
      canopy_mesh,
      canopy_mat2,
      x + canopy_r * (0.5 : Float),
      y + trunk_h + canopy_r * (0.2 : Float),
      z + canopy_r * (0.3 : Float),
      canopy_r * (0.6 : Float),
      canopy_r * (0.5 : Float),
      canopy_r * (0.6 : Float),
      rng() * (6.283185307179586 : Float),
    )
  }
  for b = 0; b < 18; b = b + 1 {
    let angle = rng() * (6.283185307179586 : Float)
    let shore = pond_shore_radius(angle)
    let r = shore * ((1.02 : Float) + rng() * (0.12 : Float))
    let x = @tmath.cos(angle) * r
    let z = @tmath.sin(angle) * r
    let y = sample_floor_height(x, z)
    let size = (0.5 : Float) + rng() * (0.7 : Float)
    let _bush = place(
      renderer,
      scene,
      canopy_mesh,
      if rng() < (0.5 : Float) { canopy_mat } else { canopy_mat2 },
      x,
      y + size * (0.4 : Float),
      z,
      size,
      size * (0.7 : Float),
      size,
      rng() * (6.283185307179586 : Float),
    )
  }

  // Pebbles scattered over the shallow floor.
  for p = 0; p < 70; p = p + 1 {
    let angle = rng() * (6.283185307179586 : Float)
    let shore = pond_shore_radius(angle)
    let r = shore * ((0.3 : Float) + rng() * (0.65 : Float))
    let x = @tmath.cos(angle) * r
    let z = @tmath.sin(angle) * r
    let y = sample_floor_height(x, z)
    if y > -(0.1 : Float) || y < -(2.2 : Float) {
      continue
    }
    let size = (0.08 : Float) + rng() * (0.16 : Float)
    let _peb = place(
      renderer,
      scene,
      pebble_mesh,
      pebble_mat,
      x,
      y + size * (0.3 : Float),
      z,
      size,
      size * (0.5 : Float),
      size * ((0.7 : Float) + rng() * (0.6 : Float)),
      rng() * (6.283185307179586 : Float),
    )
  }

  let _ = group
  { rock_nodes }
}