// Wildlife — koi drifting under the surface and dusk fireflies over the bank.

///|
struct Fish {
  node : @t3d.NodeId
  cx : Float
  cz : Float
  radius : Float
  speed : Float
  phase : Float
  depth : Float
}

///|
pub struct Wildlife {
  fish : Array[Fish]
  firefly_group : @t3d.NodeId
  fireflies : Array[@t3d.NodeId]
  firefly_seed : Array[Float]
}

///|
pub fn Wildlife::new(
  renderer : @t3d.Renderer3D,
  scene : @t3d.Scene,
  theme : Theme,
) -> Wildlife raise {
  let rng = create_rng(5150)
  let body_mesh = renderer.upload_mesh(@tgeo.sphere(radius=(1.0 : Float), width_segments=10, height_segments=8))
  let tail_mesh = renderer.upload_mesh(@tgeo.cone(radius=(0.16 : Float), height=(0.3 : Float), radial_segments=6))
  let koi_orange = renderer.create_material(
    @t3d.MaterialDesc::standard(mat_rgba(@tmath.Vec3::new((1.0 : Float), (0.42 : Float), (0.12 : Float))), roughness=(0.34 : Float)).with_emissive(
      scale3(srgb_v3(@tmath.Vec3::new((1.0 : Float), (0.42 : Float), (0.12 : Float))), (0.36 : Float)),
    ),
  )
  let koi_white = renderer.create_material(
    @t3d.MaterialDesc::standard(mat_rgba(@tmath.Vec3::new((1.0 : Float), (0.98 : Float), (0.95 : Float))), roughness=(0.34 : Float)).with_emissive(
      scale3(srgb_v3(@tmath.Vec3::new((1.0 : Float), (0.98 : Float), (0.95 : Float))), (0.3 : Float)),
    ),
  )

  let fish : Array[Fish] = []
  for i = 0; i < 12; i = i + 1 {
    let angle = rng() * (6.283185307179586 : Float)
    let shore = pond_shore_radius(angle)
    let r = shore * ((0.3 : Float) + rng() * (0.5 : Float))
    let cx = @tmath.cos(angle) * r
    let cz = @tmath.sin(angle) * r
    let node = scene.add_group(name="Koi")
    let mat = if i % 3 == 0 { koi_white } else { koi_orange }
    let _body = renderer.create_mesh_node(
      scene,
      body_mesh,
      mat,
      transform=@tmath.Transform::new(
        @tmath.Vec3::zero(),
        @tmath.Quat::identity(),
        @tmath.Vec3::new((0.42 : Float), (0.14 : Float), (0.16 : Float)),
      ),
      parent=node,
    )
    let _tail = renderer.create_mesh_node(
      scene,
      tail_mesh,
      mat,
      transform=@tmath.Transform::new(
        @tmath.Vec3::new(-(0.45 : Float), (0.0 : Float), (0.0 : Float)),
        @tmath.Quat::from_axis_angle(@tmath.Vec3::new((0.0 : Float), (0.0 : Float), (1.0 : Float)), (1.5707963267948966 : Float)),
        @tmath.Vec3::new((1.0 : Float), (1.0 : Float), (0.4 : Float)),
      ),
      parent=node,
    )
    fish.push({
      node,
      cx,
      cz,
      radius: (1.5 : Float) + rng() * (3.0 : Float),
      speed: (0.25 : Float) + rng() * (0.35 : Float),
      phase: rng() * (6.283185307179586 : Float),
      depth: -(0.5 : Float) - rng() * (0.8 : Float),
    })
  }

  // Fireflies: tiny emissive orbs that only appear once dusk settles.
  let firefly_group = scene.add_group(name="Fireflies")
  scene.set_visible(firefly_group, false)
  let fly_mesh = renderer.upload_mesh(@tgeo.sphere(radius=(0.05 : Float), width_segments=6, height_segments=5))
  let fly_mat = renderer.create_material(
    @t3d.MaterialDesc::standard(lin_rgba(theme.firefly_outer), roughness=(0.4 : Float)).with_emissive(
      theme.firefly_core,
    ),
  )
  let fireflies : Array[@t3d.NodeId] = []
  let firefly_seed : Array[Float] = []
  for i = 0; i < theme.firefly_count; i = i + 1 {
    let angle = rng() * (6.283185307179586 : Float)
    let shore = pond_shore_radius(angle)
    let r = shore * ((0.8 : Float) + rng() * (0.4 : Float))
    let x = @tmath.cos(angle) * r
    let z = @tmath.sin(angle) * r
    let y = (0.6 : Float) + rng() * (2.2 : Float)
    let node = renderer.create_mesh_node(
      scene,
      fly_mesh,
      fly_mat,
      transform=@tmath.Transform::from_translation(@tmath.Vec3::new(x, y, z)),
      parent=firefly_group,
    )
    fireflies.push(node)
    firefly_seed.push(rng() * (6.283185307179586 : Float))
  }

  { fish, firefly_group, fireflies, firefly_seed }
}

///|
pub fn Wildlife::update(
  self : Wildlife,
  scene : @t3d.Scene,
  elapsed : Float,
  day_progress : Float,
) -> Unit {
  for f in self.fish {
    let a = f.phase + elapsed * f.speed
    let x = f.cx + @tmath.cos(a) * f.radius
    let z = f.cz + @tmath.sin(a) * f.radius
    let y = f.depth + @tmath.sin(elapsed * (0.7 : Float) + f.phase) * (0.1 : Float)
    scene.set_position(f.node, @tmath.Vec3::new(x, y, z))
    // Face along the tangent of the circular path.
    let heading = @tmath.atan2(@tmath.cos(a), -@tmath.sin(a))
    scene.set_euler(f.node, (0.0 : Float), heading, (0.0 : Float))
  }
  let dusk = @tmath.smoothstep((0.55 : Float), (0.8 : Float), day_progress)
  scene.set_visible(self.firefly_group, dusk > (0.02 : Float))
  if dusk > (0.02 : Float) {
    for i = 0; i < self.fireflies.length(); i = i + 1 {
      let seed = self.firefly_seed[i]
      let base = scene.position(self.fireflies[i])
      let x = base.x + @tmath.sin(elapsed * (0.6 : Float) + seed) * (0.004 : Float)
      let z = base.z + @tmath.cos(elapsed * (0.5 : Float) + seed * (1.7 : Float)) * (0.004 : Float)
      let y = base.y + @tmath.sin(elapsed * (0.9 : Float) + seed * (2.3 : Float)) * (0.003 : Float)
      scene.set_position(self.fireflies[i], @tmath.Vec3::new(x, y, z))
      let blink = @tmath.sin(elapsed * (2.2 : Float) + seed * (3.1 : Float)) * (0.5 : Float) + (0.5 : Float)
      scene.set_uniform_scale(self.fireflies[i], (0.6 : Float) + blink * (0.8 : Float))
    }
  }
}