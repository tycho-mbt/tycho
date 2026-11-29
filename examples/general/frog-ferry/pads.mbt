// Lily pads — a flat notched disc instanced across the pond with per-pad
// tint and a tiny wave bob, plus the odd stylised flower.

///|
/// One-unit notched lily-pad disc (scaled per instance by its radius).
pub fn build_pad_mesh() -> @tgeo.MeshData {
  let segments = 30
  let notch = (0.32 : Float)
  let positions : Array[@tmath.Vec3] = []
  let uvs : Array[@tmath.Vec2] = []
  let indices : Array[UInt] = []
  // Centre first, then the rim arc from notch to 2π - notch.
  positions.push(@tmath.Vec3::new((0.0 : Float), (0.018 : Float), (0.0 : Float)))
  uvs.push(@tmath.Vec2::new((0.5 : Float), (0.5 : Float)))
  for i = 0; i <= segments; i = i + 1 {
    let t = fi(i) / fi(segments)
    let angle = notch + t * ((6.283185307179586 : Float) - (2.0 : Float) * notch)
    let x = @tmath.cos(angle)
    let z = @tmath.sin(angle)
    positions.push(@tmath.Vec3::new(x, (0.0 : Float), z))
    uvs.push(@tmath.Vec2::new(x * (0.5 : Float) + (0.5 : Float), z * (0.5 : Float) + (0.5 : Float)))
  }
  for i = 0; i < segments; i = i + 1 {
    let a = 0
    let b = 1 + i
    let c = 2 + i
    // Wind so the face points up (+Y).
    indices.push(a.reinterpret_as_uint())
    indices.push(c.reinterpret_as_uint())
    indices.push(b.reinterpret_as_uint())
  }
  let mesh = @tgeo.MeshData::new(
    FixedArray::from_array(positions),
    FixedArray::make(positions.length(), @tmath.Vec3::new((0.0 : Float), (1.0 : Float), (0.0 : Float))),
    FixedArray::from_array(uvs),
    FixedArray::from_array(indices),
  )
  mesh.compute_vertex_normals()
  mesh
}

///|
/// How far a lily pad is pressed under the hull when the boat comes over it.
///
/// The hull draws ~0.37 below the waterline (more when it rolls) while a pad
/// floats at y≈0, so without this the boat slices straight through the disc.
/// The hull footprint is tested in boat-local space, wide enough to cover the
/// gunwale flare, so the pad sinks below the keel before the hull reaches it.
pub fn pad_press(boat : Boat, x : Float, z : Float, radius : Float) -> Float {
  let fwd = boat.forward()
  let right = @tmath.Vec2::new(-fwd.y, fwd.x)
  let dx = x - boat.px
  let dz = z - boat.pz
  let lx = dx * right.x + dz * right.y
  let lz = dx * fwd.x + dz * fwd.y
  let half_len = (2.95 : Float) + radius
  let half_beam = (1.05 : Float) + radius
  let n = @tmath.sqrt(lx * lx / (half_beam * half_beam) + lz * lz / (half_len * half_len))
  @tmath.smoothstep((1.25 : Float), (1.0 : Float), n) * (0.65 : Float)
}

///|
pub struct PadField {
  groups : Array[@t3d.NodeId]
  pads : Array[LilyPad]
}

///|
pub fn PadField::new(
  renderer : @t3d.Renderer3D,
  scene : @t3d.Scene,
  pond : PondData,
  theme : Theme,
) -> PadField raise {
  let mesh = renderer.upload_mesh(build_pad_mesh())
  let material = renderer.create_material(
    @t3d.MaterialDesc::standard(mat_rgba(theme.lily_stops[1]), roughness=(0.68 : Float)),
  )
  let flower_pink = renderer.upload_mesh(
    @tgeo.cone(radius=(0.16 : Float), height=(0.12 : Float), radial_segments=6),
  )
  let flower_white = flower_pink
  let mat_pink = renderer.create_material(
    @t3d.MaterialDesc::standard(mat_rgba(theme.lily_flower_pink), roughness=(0.5 : Float)).with_emissive(
      scale3(srgb_v3(theme.lily_flower_pink), (0.2 : Float)),
    ),
  )
  let mat_white = renderer.create_material(
    @t3d.MaterialDesc::standard(mat_rgba(theme.lily_flower_white), roughness=(0.5 : Float)).with_emissive(
      scale3(srgb_v3(theme.lily_flower_white), (0.2 : Float)),
    ),
  )
  let mat_center = renderer.create_material(
    @t3d.MaterialDesc::standard(mat_rgba(theme.lily_flower_center), roughness=(0.45 : Float)).with_emissive(
      scale3(srgb_v3(theme.lily_flower_center), (0.3 : Float)),
    ),
  )
  let center_mesh = renderer.upload_mesh(
    @tgeo.sphere(radius=(0.055 : Float), width_segments=7, height_segments=5),
  )

  let groups : Array[@t3d.NodeId] = []
  let pads : Array[LilyPad] = []
  for pad in pond.pads {
    if pad.is_home {
      continue
    }
    // One group per pad so the disc and its flower sink together when the
    // boat's hull comes over them.
    let group = scene.add_group(name="LilyPad")
    scene.set_position(group, @tmath.Vec3::new(pad.x, (0.0 : Float), pad.z))
    let node = renderer.create_mesh_node(
      scene,
      mesh,
      material,
      transform=@tmath.Transform::new(
        @tmath.Vec3::new((0.0 : Float), (0.0 : Float), (0.0 : Float)),
        @tmath.Quat::from_axis_angle(@tmath.Vec3::new((0.0 : Float), (1.0 : Float), (0.0 : Float)), pad.rotation),
        @tmath.Vec3::new(pad.radius, (1.0 : Float), pad.radius),
      ),
      name="LilyPadDisc",
      parent=group,
    )
    scene.set_local_bounds(
      node,
      Some(
        @tmath.Aabb3::new(
          @tmath.Vec3::new(-(1.2 : Float), -(0.2 : Float), -(1.2 : Float)),
          @tmath.Vec3::new((1.2 : Float), (0.2 : Float), (1.2 : Float)),
        ),
      ),
    )
    // Per-pad palette tint (the reference mixes five greens + cream).
    let tint_index = pad.id % theme.lily_stops.length()
    let tint = srgb_v3(theme.lily_stops[tint_index])
    scene.set_instance_tint(node, lin_rgba(tint))
    groups.push(group)
    pads.push(pad)

    if pad.has_flower {
      let angle = pad.rotation * (1.7 : Float) + (0.9 : Float)
      let fx = @tmath.cos(angle) * pad.radius * (0.34 : Float)
      let fz = @tmath.sin(angle) * pad.radius * (0.34 : Float)
      let flower = renderer.create_mesh_node(
        scene,
        flower_pink,
        if pad.flower_pink { mat_pink } else { mat_white },
        transform=@tmath.Transform::from_translation(
          @tmath.Vec3::new(fx, (0.07 : Float), fz),
        ),
        parent=group,
      )
      scene.set_uniform_scale(flower, @tmath.max_f((0.7 : Float), pad.radius * (0.85 : Float)))
      let _center = renderer.create_mesh_node(
        scene,
        center_mesh,
        mat_center,
        transform=@tmath.Transform::from_translation(
          @tmath.Vec3::new(fx, (0.12 : Float), fz),
        ),
        parent=group,
      )
    }
  }
  let _ = flower_white
  { groups: groups, pads: pads }
}

///|
pub fn PadField::update(
  self : PadField,
  scene : @t3d.Scene,
  elapsed : Float,
  boat : Boat,
) -> Unit {
  for i = 0; i < self.groups.length(); i = i + 1 {
    let pad = self.pads[i]
    let bob = @tmath.sin(pad.x * (0.42 : Float) + pad.z * (0.28 : Float) + elapsed * (1.35 : Float)) * (0.012 : Float) +
      @tmath.cos(pad.x * (0.31 : Float) - pad.z * (0.49 : Float) + elapsed * (1.05 : Float)) * (0.009 : Float)
    let press = pad_press(boat, pad.x, pad.z, pad.radius)
    scene.set_position(self.groups[i], @tmath.Vec3::new(pad.x, bob - press, pad.z))
  }
}
