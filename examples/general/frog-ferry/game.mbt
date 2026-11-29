// Frog Ferry gameplay — ported from the reference `Frog.ts`, `FrogStack.ts`,
// `FrogManager.ts`, `Homes.ts` and the `Game.ts` coordinator.
//
// Frogs wait on lily pads, hop onto the boat when it drifts close, form a
// damped spring tower that whips when you turn hard, and hop off to the home
// pad matching their hat colour. Consecutive deliveries chain for bonus points.

///|
pub const FROG_STACK_STEP : Float = (0.78 : Float)

///|
pub const PICKUP_RADIUS : Float = (2.25 : Float)

///|
pub const DELIVERY_RADIUS : Float = (3.55 : Float)

///|
const DELIVERY_HYSTERESIS : Float = (0.65 : Float)

///|
const DELIVERY_INTERVAL : Float = (0.18 : Float)

///|
const MAX_WAITING_FROGS : Int = 14

///|
pub fn frog_hat_color(theme : Theme, index : Int) -> @tmath.Vec3 {
  let colors = frog_hat_colors()
  if index >= 0 && index < colors.length() {
    colors[index]
  } else {
    colors[0]
  }
}

///|
fn mesh_at(
  mesh : @tgeo.MeshData,
  x : Float,
  y : Float,
  z : Float,
  sx? : Float = (1.0 : Float),
  sy? : Float = (1.0 : Float),
  sz? : Float = (1.0 : Float),
) -> @tgeo.MeshData {
  mesh.transformed(
    @tmath.Affine3::from_scale_rotation_translation(
      @tmath.Vec3::new(sx, sy, sz),
      @tmath.Quat::identity(),
      @tmath.Vec3::new(x, y, z),
    ),
  )
}

///|
fn merge(parts : Array[@tgeo.MeshData]) -> @tgeo.MeshData {
  @tgeo.MeshData::merge(parts)
}

///|
/// Shared frog geometry (merged per material to keep the node count low) and
/// the material pool, exactly like the reference's `FrogAssets`.
pub struct FrogAssets {
  green : @t3d.MeshHandle
  belly : @t3d.MeshHandle
  cheek : @t3d.MeshHandle
  white : @t3d.MeshHandle
  pupil : @t3d.MeshHandle
  glint : @t3d.MeshHandle
  throat : @t3d.MeshHandle
  eyelid : @t3d.MeshHandle
  leg : @t3d.MeshHandle
  foot : @t3d.MeshHandle
  ribbon : @t3d.MeshHandle
  hats : Array[@t3d.MeshHandle]
  mat_green : @t3d.MaterialHandle
  mat_belly : @t3d.MaterialHandle
  mat_cheek : @t3d.MaterialHandle
  mat_white : @t3d.MaterialHandle
  mat_pupil : @t3d.MaterialHandle
  mat_glint : @t3d.MaterialHandle
  mat_limb : @t3d.MaterialHandle
  mat_ribbon : @t3d.MaterialHandle
  mat_hats : Array[@t3d.MaterialHandle]
}

///|
pub fn FrogAssets::new(renderer : @t3d.Renderer3D, theme : Theme) -> FrogAssets raise {
  let body = @tgeo.sphere(radius=(0.45 : Float), width_segments=13, height_segments=10)
  let socket = @tgeo.sphere(radius=(0.175 : Float), width_segments=10, height_segments=8)
  let eye_white = @tgeo.sphere(radius=(0.142 : Float), width_segments=10, height_segments=8)
  let pupil = @tgeo.sphere(radius=(0.076 : Float), width_segments=8, height_segments=6)
  let glint = @tgeo.sphere(radius=(0.028 : Float), width_segments=6, height_segments=5)
  let belly = @tgeo.sphere(radius=(0.36 : Float), width_segments=10, height_segments=8)
  let throat = @tgeo.sphere(radius=(0.18 : Float), width_segments=9, height_segments=7)
  let cheek = @tgeo.sphere(radius=(0.08 : Float), width_segments=7, height_segments=5)
  let foot = @tgeo.capsule(radius=(0.072 : Float), length=(0.14 : Float), cap_segments=4, radial_segments=6)
  let leg = @tgeo.capsule(radius=(0.105 : Float), length=(0.24 : Float), cap_segments=4, radial_segments=7)
  let eyelid = @tgeo.sphere(
    radius=(0.182 : Float),
    width_segments=10,
    height_segments=6,
    theta_length=(3.141592653589793 : Float) * (0.56 : Float),
  )
  let brim = @tgeo.cylinder(radius_top=(0.36 : Float), radius_bottom=(0.37 : Float), height=(0.045 : Float), radial_segments=18)
  let crown = @tgeo.sphere(
    radius=(0.20 : Float),
    width_segments=12,
    height_segments=8,
    theta_length=(3.141592653589793 : Float) * (0.55 : Float),
  )
  let band = @tgeo.cylinder(radius_top=(0.204 : Float), radius_bottom=(0.212 : Float), height=(0.05 : Float), radial_segments=16)

  let green_mesh = merge([
    mesh_at(body, (0.0 : Float), (0.34 : Float), (0.0 : Float), sx=(1.12 : Float), sy=(0.78 : Float), sz=(1.08 : Float)),
    mesh_at(socket, -(0.25 : Float), (0.56 : Float), -(0.22 : Float)),
    mesh_at(socket, (0.25 : Float), (0.56 : Float), -(0.22 : Float)),
  ])
  let belly_mesh = mesh_at(belly, (0.0 : Float), (0.25 : Float), -(0.10 : Float), sx=(1.02 : Float), sy=(0.68 : Float), sz=(0.96 : Float))
  let cheek_mesh = merge([
    mesh_at(cheek, -(0.31 : Float), (0.34 : Float), -(0.34 : Float)),
    mesh_at(cheek, (0.31 : Float), (0.34 : Float), -(0.34 : Float)),
  ])
  let white_mesh = merge([
    mesh_at(eye_white, -(0.25 : Float), (0.58 : Float), -(0.28 : Float)),
    mesh_at(eye_white, (0.25 : Float), (0.58 : Float), -(0.28 : Float)),
  ])
  let pupil_mesh = merge([
    mesh_at(pupil, -(0.253 : Float), (0.60 : Float), -(0.40 : Float)),
    mesh_at(pupil, (0.253 : Float), (0.60 : Float), -(0.40 : Float)),
  ])
  let glint_mesh = merge([
    mesh_at(glint, -(0.30 : Float), (0.66 : Float), -(0.43 : Float)),
    mesh_at(glint, (0.30 : Float), (0.66 : Float), -(0.43 : Float)),
  ])
  let hat_mesh = merge([
    mesh_at(brim, (0.0 : Float), (0.65 : Float), (0.07 : Float)),
    mesh_at(crown, (0.0 : Float), (0.67 : Float), (0.07 : Float)),
  ])
  let ribbon_mesh = mesh_at(band, (0.0 : Float), (0.705 : Float), (0.07 : Float))

  let hats : Array[@t3d.MeshHandle] = []
  for _i = 0; _i < 4; _i = _i + 1 {
    hats.push(renderer.upload_mesh(hat_mesh))
  }

  let mat_hats : Array[@t3d.MaterialHandle] = []
  for i = 0; i < 4; i = i + 1 {
    mat_hats.push(
      renderer.create_material(
        @t3d.MaterialDesc::standard(mat_rgba(frog_hat_color(theme, i)), roughness=(0.44 : Float)).with_emissive(
          scale3(srgb_v3(frog_hat_color(theme, i)), 0.14),
        ),
      ),
    )
  }

  {
    green: renderer.upload_mesh(green_mesh),
    belly: renderer.upload_mesh(belly_mesh),
    cheek: renderer.upload_mesh(cheek_mesh),
    white: renderer.upload_mesh(white_mesh),
    pupil: renderer.upload_mesh(pupil_mesh),
    glint: renderer.upload_mesh(glint_mesh),
    throat: renderer.upload_mesh(throat),
    eyelid: renderer.upload_mesh(eyelid),
    leg: renderer.upload_mesh(leg),
    foot: renderer.upload_mesh(foot),
    ribbon: renderer.upload_mesh(ribbon_mesh),
    hats,
    mat_green: renderer.create_material(
      @t3d.MaterialDesc::standard(mat_rgba(theme.frog_body), roughness=(0.58 : Float)),
    ),
    mat_belly: renderer.create_material(
      @t3d.MaterialDesc::standard(mat_rgba(theme.frog_belly), roughness=(0.72 : Float)),
    ),
    mat_cheek: renderer.create_material(
      @t3d.MaterialDesc::standard(mat_rgba(theme.frog_cheek), roughness=(0.72 : Float)),
    ),
    mat_white: renderer.create_material(
      @t3d.MaterialDesc::standard(@tmath.Vec4::one(), roughness=(0.22 : Float)).with_emissive(
        @tmath.Vec3::splat((0.12 : Float)),
      ),
    ),
    mat_pupil: renderer.create_material(
      @t3d.MaterialDesc::standard(lin_rgba(@tmath.Vec3::new((0.06 : Float), (0.08 : Float), (0.09 : Float))), roughness=(0.15 : Float)),
    ),
    mat_glint: renderer.create_material(@t3d.MaterialDesc::basic(@tmath.Vec4::one())),
    mat_limb: renderer.create_material(
      @t3d.MaterialDesc::standard(mat_rgba(theme.frog_limb), roughness=(0.66 : Float)),
    ),
    mat_ribbon: renderer.create_material(
      @t3d.MaterialDesc::standard(mat_rgba(theme.frog_ribbon), roughness=(0.5 : Float)),
    ),
    mat_hats,
  }
}

///|
#derive(Eq)
pub(all) enum FrogState {
  Spawning
  Waiting
  HoppingToStack
  Stacked
  Falling
  Swimming
  HoppingToPad
  Delivering
  Delivered
}

///|
pub struct Frog {
  node : @t3d.NodeId
  visual : @t3d.NodeId
  color : Int
  mut state : FrogState
  mut pad_id : Int
  mut hop_start : @tmath.Vec3
  mut hop_target : @tmath.Vec3
  mut hop_timer : Float
  mut hop_duration : Float
  mut hop_arc : Float
  mut fall_vy : Float
  mut fall_spin : Float
  mut swim_timer : Float
  mut spawn_timer : Float
  mut idle_phase : Float
  // Animated sub-parts (kept as separate nodes so they can blink / puff / kick;
  // identical mesh+material pairs still instance-batch across all frogs).
  lid_l : @t3d.NodeId
  lid_r : @t3d.NodeId
  throat : @t3d.NodeId
  leg_l : @t3d.NodeId
  leg_r : @t3d.NodeId
  arm_l : @t3d.NodeId
  arm_r : @t3d.NodeId
  mut blink_cooldown : Float
  mut blink_progress : Float
  mut croak_cooldown : Float
  mut croak_timer : Float
}

///|
pub fn Frog::new(
  renderer : @t3d.Renderer3D,
  scene : @t3d.Scene,
  assets : FrogAssets,
  color : Int,
  parent : @t3d.NodeId,
) -> Frog raise {
  let node = scene.add_group(parent=parent, name="Frog")
  let visual = scene.add_group(parent=node, name="FrogVisual")
  let parts : Array[(@t3d.MeshHandle, @t3d.MaterialHandle)] = [
    (assets.belly, assets.mat_belly),
    (assets.cheek, assets.mat_cheek),
    (assets.white, assets.mat_white),
    (assets.pupil, assets.mat_pupil),
    (assets.glint, assets.mat_glint),
    (assets.green, assets.mat_green),
    (assets.ribbon, assets.mat_ribbon),
  ]
  for part in parts {
    let (mesh, mat) = part
    let n = renderer.create_mesh_node(
      scene,
      mesh,
      mat,
      transform=@tmath.Transform::identity(),
      parent=visual,
    )
    match renderer.mesh_bounds(mesh) {
      Some(b) => scene.set_local_bounds(n, Some(b))
      None => ()
    }
  }
  let hat_index = if color >= 0 && color < assets.hats.length() {
    color
  } else {
    0
  }
  let hat_node = renderer.create_mesh_node(
    scene,
    assets.hats[hat_index],
    assets.mat_hats[hat_index],
    transform=@tmath.Transform::identity(),
    parent=visual,
  )
  match renderer.mesh_bounds(assets.hats[hat_index]) {
    Some(b) => scene.set_local_bounds(hat_node, Some(b))
    None => ()
  }
  // Animated sub-parts: eyelids (blink), throat sac (croak puff), back legs and
  // front arms (tuck / dangle / kick). Separate nodes, but shared mesh+material
  // so the renderer still instance-batches them across every frog.
  let mk = fn(
    mesh : @t3d.MeshHandle,
    mat : @t3d.MaterialHandle,
    xf : @tmath.Transform,
  ) -> @t3d.NodeId raise {
    let n = renderer.create_mesh_node(scene, mesh, mat, transform=xf, parent=visual)
    match renderer.mesh_bounds(mesh) {
      Some(b) => scene.set_local_bounds(n, Some(b))
      None => ()
    }
    n
  }
  let pi = (3.141592653589793 : Float)
  let one = @tmath.Vec3::one()
  let eye_l = @tmath.Vec3::new(-(0.25 : Float), (0.58 : Float), -(0.22 : Float))
  let eye_r = @tmath.Vec3::new((0.25 : Float), (0.58 : Float), -(0.22 : Float))
  let q_eye_l = @tmath.Quat::from_euler(@tmath.EulerOrder::XYZ, (0.58 : Float), (0.16 : Float), (0.0 : Float))
  let q_eye_r = @tmath.Quat::from_euler(@tmath.EulerOrder::XYZ, (0.58 : Float), -(0.16 : Float), (0.0 : Float))
  let q_open = @tmath.Quat::from_euler(@tmath.EulerOrder::XYZ, -pi * (0.72 : Float), (0.0 : Float), (0.0 : Float))
  let lid_l = mk(assets.eyelid, assets.mat_green, @tmath.Transform::new(eye_l, q_eye_l * q_open, one))
  let lid_r = mk(assets.eyelid, assets.mat_green, @tmath.Transform::new(eye_r, q_eye_r * q_open, one))
  let throat = mk(
    assets.throat,
    assets.mat_belly,
    @tmath.Transform::new(
      @tmath.Vec3::new((0.0 : Float), (0.24 : Float), -(0.38 : Float)),
      @tmath.Quat::identity(),
      @tmath.Vec3::splat((0.55 : Float)),
    ),
  )
  let leg_l = mk(
    assets.leg,
    assets.mat_limb,
    @tmath.Transform::new(
      @tmath.Vec3::new(-(0.38 : Float), (0.17 : Float), (0.12 : Float)),
      @tmath.Quat::from_euler(@tmath.EulerOrder::XYZ, (0.95 : Float), (0.25 : Float), (0.42 : Float)),
      one,
    ),
  )
  let leg_r = mk(
    assets.leg,
    assets.mat_limb,
    @tmath.Transform::new(
      @tmath.Vec3::new((0.38 : Float), (0.17 : Float), (0.12 : Float)),
      @tmath.Quat::from_euler(@tmath.EulerOrder::XYZ, (0.95 : Float), -(0.25 : Float), -(0.42 : Float)),
      one,
    ),
  )
  let arm_l = mk(
    assets.foot,
    assets.mat_limb,
    @tmath.Transform::new(
      @tmath.Vec3::new(-(0.32 : Float), (0.16 : Float), -(0.26 : Float)),
      @tmath.Quat::from_euler(@tmath.EulerOrder::XYZ, (0.45 : Float), (0.0 : Float), (0.38 : Float)),
      one,
    ),
  )
  let arm_r = mk(
    assets.foot,
    assets.mat_limb,
    @tmath.Transform::new(
      @tmath.Vec3::new((0.32 : Float), (0.16 : Float), -(0.26 : Float)),
      @tmath.Quat::from_euler(@tmath.EulerOrder::XYZ, (0.45 : Float), (0.0 : Float), -(0.38 : Float)),
      one,
    ),
  )
  {
    node,
    visual,
    color,
    state: Spawning,
    pad_id: -1,
    hop_start: @tmath.Vec3::zero(),
    hop_target: @tmath.Vec3::zero(),
    hop_timer: (0.0 : Float),
    hop_duration: (0.3 : Float),
    hop_arc: (1.2 : Float),
    fall_vy: (0.0 : Float),
    fall_spin: (0.0 : Float),
    swim_timer: (0.0 : Float),
    spawn_timer: (0.0 : Float),
    idle_phase: (0.0 : Float),
    lid_l,
    lid_r,
    throat,
    leg_l,
    leg_r,
    arm_l,
    arm_r,
    blink_cooldown: (2.0 : Float),
    blink_progress: (0.0 : Float),
    croak_cooldown: (4.0 : Float),
    croak_timer: (0.0 : Float),
  }
}

///|
/// Per-state squash & stretch / lean, matching the reference's visual anim.
pub fn Frog::update_visual(
  self : Frog,
  scene : @t3d.Scene,
  dt : Float,
  elapsed : Float,
) -> Unit {
  let pi = (3.141592653589793 : Float)
  let ph = self.idle_phase
  // 1. Periodic cute eye blink (lid folds down over the white bulb).
  self.blink_cooldown = self.blink_cooldown - dt
  if self.blink_cooldown <= (0.0 : Float) && self.blink_progress <= (0.0 : Float) {
    self.blink_progress = (0.16 : Float)
    self.blink_cooldown = (2.2 : Float) + hash01(elapsed * (0.37 : Float) + ph) * (3.8 : Float)
  }
  let lid_rot = if self.blink_progress > (0.0 : Float) {
    self.blink_progress = fmax((0.0 : Float), self.blink_progress - dt)
    let t = @tmath.sin(self.blink_progress / (0.16 : Float) * pi)
    @tmath.lerp_f(-pi * (0.72 : Float), (0.12 : Float), t)
  } else {
    -pi * (0.72 : Float)
  }
  let q_lid = @tmath.Quat::from_euler(@tmath.EulerOrder::XYZ, lid_rot, (0.0 : Float), (0.0 : Float))
  let q_eye_l = @tmath.Quat::from_euler(@tmath.EulerOrder::XYZ, (0.58 : Float), (0.16 : Float), (0.0 : Float))
  let q_eye_r = @tmath.Quat::from_euler(@tmath.EulerOrder::XYZ, (0.58 : Float), -(0.16 : Float), (0.0 : Float))
  scene.set_rotation(self.lid_l, q_eye_l * q_lid)
  scene.set_rotation(self.lid_r, q_eye_r * q_lid)

  // 2. Idle throat-puff croak.
  if self.state == Waiting || self.state == Stacked {
    self.croak_cooldown = self.croak_cooldown - dt
    if self.croak_cooldown <= (0.0 : Float) {
      self.croak_timer = (0.44 : Float)
      self.croak_cooldown = (3.8 : Float) + hash01(elapsed * (0.53 : Float) + ph * (1.7 : Float)) * (7.0 : Float)
    }
  }
  let croak_p = if self.croak_timer > (0.0 : Float) {
    self.croak_timer = fmax((0.0 : Float), self.croak_timer - dt)
    @tmath.sin(self.croak_timer / (0.44 : Float) * pi)
  } else {
    (0.0 : Float)
  }
  let throat_scale = if croak_p > (0.0 : Float) {
    @tmath.Vec3::new(
      (0.55 : Float) + croak_p * (0.95 : Float),
      (0.55 : Float) + croak_p * (0.85 : Float),
      (0.55 : Float) + croak_p * (1.15 : Float),
    )
  } else {
    @tmath.Vec3::splat((0.55 : Float) + (0.08 : Float) * @tmath.sin(elapsed * (3.2 : Float) + ph))
  }
  scene.set_scale(self.throat, throat_scale)
  let croak_bounce = croak_p * (0.08 : Float)

  // 3. Limb poses + squash & stretch per state.
  let pose = fn(
    id : @t3d.NodeId,
    x : Float,
    y : Float,
    z : Float,
    rx : Float,
    ry : Float,
    rz : Float,
  ) -> Unit {
    scene.set_position(id, @tmath.Vec3::new(x, y, z))
    scene.set_rotation(id, @tmath.Quat::from_euler(@tmath.EulerOrder::XYZ, rx, ry, rz))
  }
  let breathe = @tmath.sin(elapsed * (2.8 : Float) + ph) * (0.035 : Float)
  match self.state {
    Spawning => {
      let u = @tmath.clamp_f(self.spawn_timer / (0.38 : Float), (0.0 : Float), (1.0 : Float))
      let bounce = (1.0 : Float) + @tmath.sin(u * pi * (2.2 : Float)) * ((1.0 : Float) - u) * (0.35 : Float)
      let s = @tmath.smoothstep((0.0 : Float), (0.55 : Float), u) * bounce
      scene.set_scale(
        self.visual,
        @tmath.Vec3::new(s * ((1.15 : Float) - (0.15 : Float) * u), s * ((0.8 : Float) + (0.2 : Float) * u), s * ((1.15 : Float) - (0.15 : Float) * u)),
      )
      scene.set_euler(self.visual, (0.0 : Float), (0.0 : Float), (0.0 : Float))
    }
    HoppingToStack | HoppingToPad | Delivering => {
      let u = @tmath.clamp_f(self.hop_timer / fmax((0.01 : Float), self.hop_duration), (0.0 : Float), (1.0 : Float))
      let stretch = @tmath.sin(u * pi)
      let sxz = (1.0 : Float) - stretch * (0.16 : Float)
      let sy = (1.0 : Float) + stretch * (0.26 : Float)
      scene.set_scale(self.visual, @tmath.Vec3::new(sxz, sy, sxz))
      scene.set_euler(self.visual, ((0.5 : Float) - u) * (0.52 : Float), (0.0 : Float), (0.0 : Float))
      pose(self.leg_l, -(0.36 : Float), (0.12 : Float), (0.18 : Float), (1.9 : Float), (0.15 : Float), (0.35 : Float))
      pose(self.leg_r, (0.36 : Float), (0.12 : Float), (0.18 : Float), (1.9 : Float), -(0.15 : Float), -(0.35 : Float))
    }
    Falling => {
      let kick = @tmath.sin(elapsed * (28.0 : Float) + ph)
      scene.set_scale(self.visual, @tmath.Vec3::new((0.95 : Float), (1.08 : Float), (0.95 : Float)))
      scene.set_euler(self.visual, kick * (0.12 : Float), (0.0 : Float), kick * (0.2 : Float))
      pose(self.leg_l, -(0.42 : Float), (0.14 : Float), (0.14 : Float), (1.6 : Float) + kick * (0.8 : Float), (0.25 : Float), (0.72 : Float))
      pose(self.leg_r, (0.42 : Float), (0.14 : Float), (0.14 : Float), (1.6 : Float) - kick * (0.8 : Float), -(0.25 : Float), -(0.72 : Float))
      pose(self.arm_l, -(0.32 : Float), (0.16 : Float), -(0.26 : Float), (0.2 : Float) + kick * (0.5 : Float), (0.0 : Float), (0.9 : Float))
      pose(self.arm_r, (0.32 : Float), (0.16 : Float), -(0.26 : Float), (0.2 : Float) - kick * (0.5 : Float), (0.0 : Float), -(0.9 : Float))
    }
    Swimming => {
      let stroke = @tmath.sin(elapsed * (11.0 : Float) + ph)
      scene.set_scale(self.visual, @tmath.Vec3::new((1.0 : Float) + stroke * (0.05 : Float), (0.9 : Float), (1.08 : Float) - stroke * (0.05 : Float)))
      scene.set_euler(self.visual, -(0.22 : Float), (0.0 : Float), (0.0 : Float))
      pose(self.leg_l, -(0.38 : Float), (0.16 : Float), (0.18 : Float), (1.85 : Float) + stroke * (0.5 : Float), (0.35 : Float) + stroke * (0.25 : Float), (0.58 : Float))
      pose(self.leg_r, (0.38 : Float), (0.16 : Float), (0.18 : Float), (1.85 : Float) + stroke * (0.5 : Float), -(0.35 : Float) - stroke * (0.25 : Float), -(0.58 : Float))
    }
    Stacked => {
      // Stacked frogs dangle their chunky back legs & little arms outward.
      let dangle = @tmath.sin(elapsed * (3.6 : Float) + ph) * (0.18 : Float)
      scene.set_scale(
        self.visual,
        @tmath.Vec3::new(
          (1.0 : Float) + breathe + croak_bounce * (0.4 : Float),
          (1.0 : Float) - breathe + croak_bounce,
          (1.0 : Float) + breathe + croak_bounce * (0.4 : Float),
        ),
      )
      scene.set_euler(self.visual, (0.0 : Float), (0.0 : Float), (0.0 : Float))
      pose(self.leg_l, -(0.46 : Float), (0.12 : Float), (0.06 : Float), (0.35 : Float) + dangle, (0.15 : Float), (0.92 : Float) + dangle * (0.4 : Float))
      pose(self.leg_r, (0.46 : Float), (0.12 : Float), (0.06 : Float), (0.35 : Float) - dangle, -(0.15 : Float), -(0.92 : Float) + dangle * (0.4 : Float))
      pose(self.arm_l, -(0.32 : Float), (0.16 : Float), -(0.26 : Float), (0.25 : Float), (0.0 : Float), (0.68 : Float))
      pose(self.arm_r, (0.32 : Float), (0.16 : Float), -(0.26 : Float), (0.25 : Float), (0.0 : Float), -(0.68 : Float))
    }
    _ => {
      // Seated on lily pad: legs tucked, stubby hands forward.
      scene.set_scale(
        self.visual,
        @tmath.Vec3::new(
          (1.0 : Float) + breathe + croak_bounce * (0.5 : Float),
          (1.0 : Float) - breathe + croak_bounce,
          (1.0 : Float) + breathe + croak_bounce * (0.5 : Float),
        ),
      )
      scene.set_euler(self.visual, (0.0 : Float), (0.0 : Float), (0.0 : Float))
      pose(self.leg_l, -(0.38 : Float), (0.17 : Float), (0.12 : Float), (0.95 : Float), (0.25 : Float), (0.42 : Float))
      pose(self.leg_r, (0.38 : Float), (0.17 : Float), (0.12 : Float), (0.95 : Float), -(0.25 : Float), -(0.42 : Float))
      pose(self.arm_l, -(0.32 : Float), (0.16 : Float), -(0.26 : Float), (0.45 : Float), (0.0 : Float), (0.38 : Float))
      pose(self.arm_r, (0.32 : Float), (0.16 : Float), -(0.26 : Float), (0.45 : Float), (0.0 : Float), -(0.38 : Float))
    }
  }
}

///|
/// Happy croak: puff the throat sac (reference `Frog.triggerCroak`).
pub fn Frog::trigger_croak(self : Frog) -> Unit {
  self.croak_timer = (0.42 : Float)
}

///|
struct StackNode {
  frog : Frog
  mut lean_x : Float
  mut lean_z : Float
  mut vel_x : Float
  mut vel_z : Float
  yaw : Float
}

///|
pub(all) struct StackDrop {
  frog : Frog
  launch : @tmath.Vec3
}

///|
/// Damped spring-chain frog totem attached to the boat's stack anchor.
pub struct FrogStack {
  nodes : Array[StackNode]
  mut grace : Float
  mut wobble : Float
  mut prev_vx : Float
  mut prev_vz : Float
  mut over_threshold : Float
}

///|
pub fn FrogStack::new() -> FrogStack {
  {
    nodes: [],
    grace: (0.0 : Float),
    wobble: (0.0 : Float),
    prev_vx: (0.0 : Float),
    prev_vz: (0.0 : Float),
    over_threshold: (0.0 : Float),
  }
}

///|
pub fn FrogStack::height(self : FrogStack) -> Int {
  self.nodes.length()
}

///|
pub fn FrogStack::top(self : FrogStack) -> Frog? {
  if self.nodes.length() == 0 {
    None
  } else {
    Some(self.nodes[self.nodes.length() - 1].frog)
  }
}

///|
pub fn FrogStack::color_stack(self : FrogStack) -> Array[Int] {
  let out : Array[Int] = []
  for n in self.nodes {
    out.push(n.frog.color)
  }
  out
}

///|
pub fn FrogStack::push(self : FrogStack, scene : @t3d.Scene, frog : Frog, anchor : @t3d.NodeId) -> Unit {
  frog.state = Stacked
  frog.pad_id = -1
  let _ = scene.set_parent(frog.node, Some(anchor))
  let idx = self.nodes.length()
  let yaws = [(0.22 : Float), -(0.28 : Float), (0.36 : Float), -(0.32 : Float), (0.20 : Float), -(0.38 : Float), (0.30 : Float), -(0.24 : Float)]
  let below = if idx > 0 {
    Some(self.nodes[idx - 1])
  } else {
    None
  }
  self.nodes.push({
    frog,
    lean_x: match below {
      Some(b) => b.lean_x * (0.45 : Float)
      None => (0.0 : Float)
    },
    lean_z: match below {
      Some(b) => b.lean_z * (0.45 : Float)
      None => (0.0 : Float)
    },
    vel_x: (hash01(fi(idx) * (3.1 : Float)) - (0.5 : Float)) * (0.35 : Float),
    vel_z: (hash01(fi(idx) * (7.7 : Float)) - (0.5 : Float)) * (0.35 : Float),
    yaw: yaws[idx % yaws.length()],
  })
  self.grace = @tmath.max_f(self.grace, (0.42 : Float))
  self.over_threshold = (0.0 : Float)
}

///|
/// Local-space landing point for the next frog on the tower spine.
pub fn FrogStack::next_landing_local(self : FrogStack) -> @tmath.Vec3 {
  let mut cum_x = (0.0 : Float)
  let mut cum_z = (0.0 : Float)
  let mut cur = @tmath.Vec3::zero()
  for n in self.nodes {
    cum_x = cum_x + n.lean_x
    cum_z = cum_z + n.lean_z
    let step_x = @tmath.sin(cum_x) * FROG_STACK_STEP
    let step_z = @tmath.sin(cum_z) * FROG_STACK_STEP
    let step_y = @tmath.cos(@tmath.min_f((1.25 : Float), @tmath.sqrt(cum_x * cum_x + cum_z * cum_z))) *
      FROG_STACK_STEP
    cur = @tmath.Vec3::new(cur.x + step_x, cur.y + step_y, cur.z + step_z)
  }
  cur
}

///|
pub fn FrogStack::pop_top(self : FrogStack, scene : @t3d.Scene, parent : @t3d.NodeId) -> Frog? {
  let node = self.nodes.pop()
  match node {
    Some(n) =>
      match scene.world_transform(n.frog.node) {
        w => {
          let _ = scene.set_parent(n.frog.node, Some(parent), keep_world=false)
          scene.set_position(n.frog.node, w.translation)
          Some(n.frog)
        }
      }
    None => None
  }
}

///|
pub fn FrogStack::clear(self : FrogStack, scene : @t3d.Scene, parent : @t3d.NodeId) -> Unit {
  while self.nodes.length() > 0 {
    let _ = self.pop_top(scene, parent)
  }
  self.wobble = (0.0 : Float)
  self.over_threshold = (0.0 : Float)
}

///|
/// Integrate the tower and position every frog on the spine. Returns a drop
/// event when the tip leans past its height-scaled balance threshold.
pub fn FrogStack::update(
  self : FrogStack,
  scene : @t3d.Scene,
  dt : Float,
  elapsed : Float,
  boat : Boat,
  camera_pos : @tmath.Vec3,
  world_parent : @t3d.NodeId,
) -> StackDrop? {
  let clamped_dt = @tmath.min_f(dt, (0.05 : Float))
  self.grace = @tmath.max_f((0.0 : Float), self.grace - clamped_dt)
  if self.nodes.length() == 0 {
    self.wobble = (0.0 : Float)
    self.prev_vx = boat.vx
    self.prev_vz = boat.vz
    return None
  }

  let ax = (boat.vx - self.prev_vx) / @tmath.max_f(clamped_dt, (0.008 : Float))
  let az = (boat.vz - self.prev_vz) / @tmath.max_f(clamped_dt, (0.008 : Float))
  self.prev_vx = boat.vx
  self.prev_vz = boat.vz

  let fwd = boat.forward()
  let right = @tmath.Vec2::new(-fwd.y, fwd.x)
  let accel_fwd = @tmath.clamp_f(ax * fwd.x + az * fwd.y, -(18.0 : Float), (18.0 : Float))
  let accel_right = @tmath.clamp_f(ax * right.x + az * right.y, -(18.0 : Float), (18.0 : Float))
  let speed = boat.speed()
  let turn_force = boat.angular_velocity * ((1.55 : Float) + speed * (0.42 : Float)) + accel_right * (0.22 : Float)
  let surge_force = accel_fwd * (0.16 : Float)
  let count = self.nodes.length()
  let height_scale = (1.0 : Float) + @tmath.max_f((0.0 : Float), fi(count - 1)) * (0.16 : Float)

  for i = 0; i < count; i = i + 1 {
    let node = self.nodes[i]
    let prev = if i > 0 {
      Some(self.nodes[i - 1])
    } else {
      None
    }
    let seg_factor = (1.0 : Float) + fi(i) * (0.14 : Float)
    let stiffness = @tmath.max_f((9.5 : Float), (22.0 : Float) - fi(i) * (1.15 : Float))
    let damping = @tmath.max_f((2.1 : Float), (4.4 : Float) - fi(i) * (0.16 : Float))
    let fidx = fi(i)
    let base_x = turn_force * (0.115 : Float) * height_scale * ((0.65 : Float) + fidx * (0.22 : Float))
    let base_z = surge_force * (0.115 : Float) * height_scale * ((0.65 : Float) + fidx * (0.20 : Float))
    let sway_x = if count >= 3 {
      @tmath.sin(elapsed * (2.3 : Float) + fidx * (0.55 : Float)) * (0.045 : Float) * @tmath.min_f((10.0 : Float), fi(count - 2))
    } else {
      (0.0 : Float)
    }
    let sway_z = if count >= 3 {
      @tmath.cos(elapsed * (1.9 : Float) + fidx * (0.48 : Float)) * (0.032 : Float) * @tmath.min_f((10.0 : Float), fi(count - 2))
    } else {
      (0.0 : Float)
    }
    let (couple_x, couple_z) = match prev {
      Some(p) =>
        (
          p.lean_x * (0.32 : Float) - p.vel_x * (0.055 : Float) * seg_factor,
          p.lean_z * (0.32 : Float) - p.vel_z * (0.055 : Float) * seg_factor,
        )
      None => ((0.0 : Float), (0.0 : Float))
    }
    let accel_x = -stiffness * (node.lean_x - couple_x) - damping * node.vel_x + base_x + sway_x
    let accel_z = -stiffness * (node.lean_z - couple_z) - damping * node.vel_z + base_z + sway_z
    node.vel_x = node.vel_x + accel_x * clamped_dt
    node.vel_z = node.vel_z + accel_z * clamped_dt
    node.lean_x = @tmath.clamp_f(node.lean_x + node.vel_x * clamped_dt, -(0.45 : Float), (0.45 : Float))
    node.lean_z = @tmath.clamp_f(node.lean_z + node.vel_z * clamped_dt, -(0.45 : Float), (0.45 : Float))
  }

  // Walk the spine bottom -> top and seat each frog.
  let cam_dx = camera_pos.x - boat.px
  let cam_dz = camera_pos.z - boat.pz
  let cam_yaw = if cam_dx * cam_dx + cam_dz * cam_dz > (1.0e-4 : Float) {
    @tmath.atan2(-cam_dx, -cam_dz)
  } else {
    (3.141592653589793 : Float)
  }
  let base_local_yaw = cam_yaw - boat.heading

  let mut cum_x = (0.0 : Float)
  let mut cum_z = (0.0 : Float)
  let mut cur_x = (0.0 : Float)
  let mut cur_y = (0.0 : Float)
  let mut cur_z = (0.0 : Float)
  for i = 0; i < count; i = i + 1 {
    let node = self.nodes[i]
    cum_x = cum_x + node.lean_x
    cum_z = cum_z + node.lean_z
    scene.set_position(node.frog.node, @tmath.Vec3::new(cur_x, cur_y, cur_z))
    scene.set_euler(
      node.frog.node,
      cum_z,
      base_local_yaw + node.yaw,
      -cum_x,
    )
    let step_x = @tmath.sin(cum_x) * FROG_STACK_STEP
    let step_z = @tmath.sin(cum_z) * FROG_STACK_STEP
    let step_y = @tmath.cos(@tmath.min_f((1.25 : Float), @tmath.sqrt(cum_x * cum_x + cum_z * cum_z))) *
      FROG_STACK_STEP
    cur_x = cur_x + step_x
    cur_y = cur_y + step_y
    cur_z = cur_z + step_z
  }

  let tip = @tmath.sqrt(cum_x * cum_x + cum_z * cum_z)
  let threshold = @tmath.max_f((0.48 : Float), (1.18 : Float) - @tmath.max_f((0.0 : Float), fi(count - 3)) * (0.052 : Float))
  self.wobble = if count >= 3 {
    tip / threshold
  } else {
    tip / (1.5 : Float)
  }

  if count >= 3 && self.grace <= (0.0 : Float) && tip > threshold {
    self.over_threshold = self.over_threshold + clamped_dt
    if self.over_threshold >= (0.075 : Float) {
      self.over_threshold = (0.0 : Float)
      let lean_len = @tmath.max_f((0.001 : Float), tip)
      let lx = cum_x / lean_len
      let lz = cum_z / lean_len
      let dir_x = lx * right.x - lz * fwd.x
      let dir_z = lx * right.y - lz * fwd.y
      let horiz = (3.1 : Float) + fi(count) * (0.14 : Float)
      match self.pop_top(scene, world_parent) {
        Some(f) => {
          for n in self.nodes {
            n.vel_x = n.vel_x * (0.45 : Float)
            n.vel_z = n.vel_z * (0.45 : Float)
            n.lean_x = n.lean_x * (0.65 : Float)
            n.lean_z = n.lean_z * (0.65 : Float)
          }
          self.grace = (0.38 : Float)
          return Some({
            frog: f,
            launch: @tmath.Vec3::new(
              boat.vx * (0.45 : Float) + dir_x * horiz,
              (3.2 : Float) + @tmath.min_f(fi(count) * (0.12 : Float), (1.4 : Float)),
              boat.vz * (0.45 : Float) + dir_z * horiz,
            ),
          })
        }
        None => ()
      }
    }
  } else {
    self.over_threshold = @tmath.max_f((0.0 : Float), self.over_threshold - clamped_dt * (2.0 : Float))
  }
  None
}

///|
/// Gameplay events emitted by the frog manager during one frame; the game
/// coordinator drains them to award score and show toasts.
pub struct GameEvents {
  mut pickups : Int
  mut tallest : Int
  mut falls : Int
  mut deliveries : Int
  mut last_chain : Int
  mut last_points : Int
  mut last_color : Int
}

///|
pub fn GameEvents::new() -> GameEvents {
  {
    pickups: 0,
    tallest: 0,
    falls: 0,
    deliveries: 0,
    last_chain: 0,
    last_points: 0,
    last_color: -1,
  }
}

///|
pub struct FrogManager {
  group : @t3d.NodeId
  assets : FrogAssets
  frogs : Array[Frog]
  stack : FrogStack
  pond : PondData
  homes : Homes
  mut events : GameEvents
  free_pads : Array[LilyPad]
  mut spawn_timer : Float
  mut delivery_timer : Float
  mut chain_count : Int
  mut chain_color : Int
  mut home_index : Int
  mut color_seed : Int
  mut next_id : Int
}

///|
pub fn FrogManager::new(
  renderer : @t3d.Renderer3D,
  scene : @t3d.Scene,
  pond : PondData,
  homes : Homes,
  theme : Theme,
) -> FrogManager raise {
  let group = scene.add_group(name="FrogManager")
  let assets = FrogAssets::new(renderer, theme)
  let free_pads : Array[LilyPad] = []
  for pad in pond.pads {
    if !pad.is_home {
      free_pads.push(pad)
    }
  }
  {
    group,
    assets,
    frogs: [],
    stack: FrogStack::new(),
    pond,
    homes,
    events: GameEvents::new(),
    free_pads,
    spawn_timer: (1.2 : Float),
    delivery_timer: (0.0 : Float),
    chain_count: 0,
    chain_color: -1,
    home_index: -1,
    color_seed: 0,
    next_id: 0,
  }
}

///|
fn next_balanced_color(self : FrogManager) -> Int {
  let jitter = if hash01(fi(self.color_seed) * (2.3 : Float)) < (0.5 : Float) {
    0
  } else {
    1
  }
  let color = (self.color_seed + jitter) % 4
  self.color_seed = (self.color_seed + 1) % 4
  color
}

///|
fn is_pad_occupied(self : FrogManager, pad_id : Int) -> Bool {
  for f in self.frogs {
    if f.pad_id == pad_id {
      return true
    }
  }
  false
}

///|
fn available_pads(self : FrogManager) -> Array[LilyPad] {
  let out : Array[LilyPad] = []
  for pad in self.free_pads {
    if !self.is_pad_occupied(pad.id) {
      out.push(pad)
    }
  }
  out
}

///|
fn spawn_on_pad(
  self : FrogManager,
  renderer : @t3d.Renderer3D,
  scene : @t3d.Scene,
  pad : LilyPad,
  color : Int,
  pop : Bool,
  ripples : Ripples,
) -> Frog raise {
  let frog = Frog::new(renderer, scene, self.assets, color, self.group)
  frog.pad_id = pad.id
  frog.state = if pop { Spawning } else { Waiting }
  frog.spawn_timer = (0.0 : Float)
  frog.idle_phase = hash01(fi(self.next_id) * (5.7 : Float)) * (6.283185307179586 : Float)
  frog.blink_cooldown = (1.4 : Float) + hash01(fi(self.next_id) * (3.3 : Float)) * (3.2 : Float)
  frog.croak_cooldown = (2.5 : Float) + hash01(fi(self.next_id) * (7.9 : Float)) * (6.0 : Float)
  self.next_id = self.next_id + 1
  scene.set_position(frog.node, @tmath.Vec3::new(pad.x, (0.05 : Float), pad.z))
  scene.set_euler(
    frog.node,
    (0.0 : Float),
    (3.141592653589793 : Float) + (hash01(fi(self.next_id) * (9.1 : Float)) - (0.5 : Float)) * (1.45 : Float),
    (0.0 : Float),
  )
  self.frogs.push(frog)
  if pop {
    ripples.disturb(pad.x, pad.z, -(0.28 : Float), (0.55 : Float))
  }
  frog
}

///|
/// Makes all frogs on pads and on the boat croak happily (reference
/// `FrogManager.croakAll`).
pub fn FrogManager::croak_all(self : FrogManager) -> Unit {
  for f in self.frogs {
    if f.state == Waiting || f.state == Stacked {
      f.trigger_croak()
    }
  }
}

///|
pub fn FrogManager::reset_for_new_run(
  self : FrogManager,
  renderer : @t3d.Renderer3D,
  scene : @t3d.Scene,
  boat : Boat,
  ripples : Ripples,
) -> Unit raise {
  self.stack.clear(scene, self.group)
  for f in self.frogs {
    scene.destroy_node(f.node)
  }
  self.frogs.clear()
  self.spawn_timer = (1.2 : Float)
  self.delivery_timer = (0.0 : Float)
  self.chain_count = 0
  self.chain_color = -1
  self.home_index = -1
  self.color_seed = 0

  let sorted = self.free_pads.copy()
  sorted.sort_by(fn(a, b) {
    let da = @tmath.sqrt((a.x - boat.px) * (a.x - boat.px) + (a.z - boat.pz) * (a.z - boat.pz))
    let db = @tmath.sqrt((b.x - boat.px) * (b.x - boat.px) + (b.z - boat.pz) * (b.z - boat.pz))
    if da < db {
      -1
    } else if da > db {
      1
    } else {
      0
    }
  })

  // Four close pads get one frog of each colour; seven more spread out.
  let close_count = @tmath.min_f((4.0 : Float), fi(sorted.length())).to_int()
  for i = 0; i < close_count; i = i + 1 {
    let _ = self.spawn_on_pad(renderer, scene, sorted[i], i % 4, false, ripples)
  }
  let mut k = 0
  let mut idx = 4
  while k < 7 && idx < sorted.length() {
    let _ = self.spawn_on_pad(renderer, scene, sorted[idx], self.next_balanced_color(), false, ripples)
    idx = idx + 1
    k = k + 1
  }
}

///|
fn find_nearest_free_pad(self : FrogManager, x : Float, z : Float) -> LilyPad? {
  let mut best : LilyPad? = None
  let mut best_d = (1.0e9 : Float)
  for p in self.free_pads {
    if self.is_pad_occupied(p.id) {
      continue
    }
    let d = @tmath.sqrt((p.x - x) * (p.x - x) + (p.z - z) * (p.z - z))
    if d < best_d {
      best_d = d
      best = Some(p)
    }
  }
  best
}

///|
fn flush_chain(self : FrogManager) -> Unit {
  if self.chain_count > 0 {
    let n = self.chain_count
    let points = n * (n + 1) / 2
    self.events.last_chain = n
    self.events.last_points = points
    self.events.last_color = self.chain_color
    self.chain_count = 0
    self.chain_color = -1
    self.home_index = -1
  }
}

///|
fn wave_bob(x : Float, z : Float, elapsed : Float) -> Float {
  @tmath.sin(x * (0.42 : Float) + z * (0.28 : Float) + elapsed * (1.35 : Float)) * (0.02 : Float) +
  @tmath.cos(x * (0.31 : Float) - z * (0.49 : Float) + elapsed * (1.05 : Float)) * (0.015 : Float)
}

///|
pub fn FrogManager::update(
  self : FrogManager,
  renderer : @t3d.Renderer3D,
  scene : @t3d.Scene,
  dt : Float,
  elapsed : Float,
  active : Bool,
  boat : Boat,
  ripples : Ripples,
  camera_pos : @tmath.Vec3,
  anchor : @t3d.NodeId,
) -> Unit raise {
  let clamped_dt = @tmath.min_f(dt, (0.05 : Float))

  // 1. Spawner: keep the pond populated up to 14 waiting frogs.
  if active {
    self.spawn_timer = self.spawn_timer - clamped_dt
    if self.spawn_timer <= (0.0 : Float) {
      self.spawn_timer = (2.45 : Float)
      let mut waiting = 0
      for f in self.frogs {
        if f.state == Waiting || f.state == Spawning || f.state == Swimming {
          waiting = waiting + 1
        }
      }
      if waiting < MAX_WAITING_FROGS {
        let avail = self.available_pads()
        let safe : Array[LilyPad] = []
        for p in avail {
          let dx = p.x - boat.px
          let dz = p.z - boat.pz
          if @tmath.sqrt(dx * dx + dz * dz) > (4.5 : Float) {
            safe.push(p)
          }
        }
        let pool = if safe.length() > 0 { safe } else { avail }
        if pool.length() > 0 {
          let pick = (hash01(elapsed * (91.7 : Float)) * fi(pool.length())).to_int()
          let index = if pick >= pool.length() { pool.length() - 1 } else { pick }
          let _ = self.spawn_on_pad(
            renderer,
            scene,
            pool[index],
            self.next_balanced_color(),
            true,
            ripples,
          )
        }
      }
    }
  }

  // 2. Spring tower + fall-off.
  match self.stack.update(scene, clamped_dt, elapsed, boat, camera_pos, self.group) {
    Some(drop) =>
      if active {
        drop.frog.state = Falling
        drop.frog.fall_vy = drop.launch.y
        drop.frog.hop_target = @tmath.Vec3::new(drop.launch.x, (0.0 : Float), drop.launch.z)
        drop.frog.fall_spin = (hash01(elapsed * (17.3 : Float)) - (0.5 : Float)) * (9.0 : Float)
        scene.set_position(drop.frog.node, @tmath.Vec3::new(boat.px, (1.2 : Float), boat.pz))
        self.events.falls = self.events.falls + 1
      }
    None => ()
  }

  // 3. Home delivery chains.
  if active {
    let mut near = -1
    for i = 0; i < self.homes.sites.length(); i = i + 1 {
      let site = self.homes.sites[i]
      let dx = boat.px - site.x
      let dz = boat.pz - site.z
      let d = @tmath.sqrt(dx * dx + dz * dz)
      let radius = if self.home_index == i {
        DELIVERY_RADIUS + DELIVERY_HYSTERESIS
      } else {
        DELIVERY_RADIUS
      }
      if d <= radius {
        near = i
        break
      }
    }
    let mut delivered_now = false
    match self.stack.top() {
      Some(top) =>
        if near != -1 && top.color == self.homes.sites[near].color {
          self.delivery_timer = self.delivery_timer - clamped_dt
          if self.delivery_timer <= (0.0 : Float) {
            self.delivery_timer = DELIVERY_INTERVAL
            match self.stack.pop_top(scene, self.group) {
              Some(f) => {
                let site = self.homes.sites[near]
                f.state = Delivering
                f.hop_start = scene.position(f.node)
                f.hop_target = @tmath.Vec3::new(
                  site.x + (hash01(elapsed * (13.1 : Float)) - (0.5 : Float)) * (0.7 : Float),
                  (0.08 : Float),
                  site.z + (hash01(elapsed * (29.7 : Float)) - (0.5 : Float)) * (0.7 : Float),
                )
                f.hop_timer = (0.0 : Float)
                f.hop_duration = (0.34 : Float)
                f.hop_arc = (1.45 : Float)
                if self.home_index != near {
                  self.flush_chain()
                  self.home_index = near
                  self.chain_color = site.color
                }
                self.chain_count = self.chain_count + 1
                self.events.deliveries = self.events.deliveries + 1
                delivered_now = true
              }
              None => ()
            }
          }
        } else {
          self.delivery_timer = (0.0 : Float)
          if !delivered_now {
            self.flush_chain()
          }
        }
      None => {
        self.delivery_timer = (0.0 : Float)
        self.flush_chain()
      }
    }
  }

  // 4. Per-frog state machines.
  let mut i = self.frogs.length() - 1
  while i >= 0 {
    let f = self.frogs[i]
    match f.state {
      Spawning => {
        f.spawn_timer = f.spawn_timer + clamped_dt
        let pad = if f.pad_id >= 0 && f.pad_id < self.pond.pads.length() {
          Some(self.pond.pads[f.pad_id])
        } else {
          None
        }
        match pad {
          Some(p) =>
            scene.set_position(
              f.node,
              @tmath.Vec3::new(
                p.x,
                (0.05 : Float) + wave_bob(p.x, p.z, elapsed) - pad_press(boat, p.x, p.z, p.radius),
                p.z,
              ),
            )
          None => ()
        }
        if f.spawn_timer >= (0.38 : Float) {
          f.state = Waiting
        }
      }
      Waiting => {
        if f.pad_id >= 0 && f.pad_id < self.pond.pads.length() {
          let pad = self.pond.pads[f.pad_id]
          scene.set_position(
            f.node,
            @tmath.Vec3::new(
              pad.x,
              (0.05 : Float) + wave_bob(pad.x, pad.z, elapsed) - pad_press(boat, pad.x, pad.z, pad.radius),
              pad.z,
            ),
          )
          // Look curiously at the boat when it drifts near.
          let dx = boat.px - pad.x
          let dz = boat.pz - pad.z
          let dist = @tmath.sqrt(dx * dx + dz * dz)
          if dist < (7.5 : Float) && dist > (0.1 : Float) {
            let look = @tmath.atan2(-dx, -dz)
            scene.set_euler(f.node, (0.0 : Float), look, (0.0 : Float))
          }
          if active && dist <= PICKUP_RADIUS {
            f.state = HoppingToStack
            f.pad_id = -1
            f.hop_start = scene.position(f.node)
            f.hop_timer = (0.0 : Float)
            f.hop_duration = (0.30 : Float)
            f.hop_arc = (1.2 : Float) + @tmath.min_f(fi(self.stack.height()) * (0.25 : Float), (2.2 : Float))
            ripples.disturb(pad.x, pad.z, -(0.32 : Float), (0.52 : Float))
          }
        }
      }
      HoppingToStack => {
        f.hop_timer = f.hop_timer + clamped_dt
        let u = @tmath.min_f((1.0 : Float), f.hop_timer / f.hop_duration)
        let landing = self.stack.next_landing_local()
        let target = scene.local_to_world(anchor, landing)
        let pos = @tmath.Vec3::new(
          @tmath.lerp_f(f.hop_start.x, target.x, u),
          @tmath.lerp_f(f.hop_start.y, target.y, u) + @tmath.sin(u * (3.141592653589793 : Float)) * f.hop_arc,
          @tmath.lerp_f(f.hop_start.z, target.z, u),
        )
        scene.set_position(f.node, pos)
        scene.set_euler(f.node, (0.0 : Float), boat.heading, (0.0 : Float))
        if u >= (1.0 : Float) {
          self.stack.push(scene, f, anchor)
          self.events.pickups = self.events.pickups + 1
          let h = self.stack.height()
          if h > self.events.tallest {
            self.events.tallest = h
          }
        }
      }
      Falling => {
        let pos = scene.position(f.node)
        f.fall_vy = f.fall_vy - (13.5 : Float) * clamped_dt
        let nx = pos.x + f.hop_target.x * clamped_dt
        let nz = pos.z + f.hop_target.z * clamped_dt
        let ny = pos.y + f.fall_vy * clamped_dt
        scene.set_position(f.node, @tmath.Vec3::new(nx, ny, nz))
        scene.set_euler(f.node, (0.0 : Float), (0.0 : Float), f.hop_timer)
        f.hop_timer = f.hop_timer + f.fall_spin * clamped_dt
        if ny <= (0.02 : Float) {
          scene.set_position(f.node, @tmath.Vec3::new(nx, -(0.02 : Float), nz))
          f.state = Swimming
          f.swim_timer = (0.0 : Float)
          ripples.disturb(nx, nz, -(0.48 : Float), (0.62 : Float))
          match self.find_nearest_free_pad(nx, nz) {
            Some(pad) => f.pad_id = pad.id
            None => f.pad_id = -1
          }
        }
      }
      Swimming => {
        f.swim_timer = f.swim_timer + clamped_dt
        if f.pad_id < 0 {
          match self.find_nearest_free_pad(scene.position(f.node).x, scene.position(f.node).z) {
            Some(p) => f.pad_id = p.id
            None => ()
          }
        }
        if f.pad_id >= 0 && f.pad_id < self.pond.pads.length() {
          let pad = self.pond.pads[f.pad_id]
          let pos = scene.position(f.node)
          let dx = pad.x - pos.x
          let dz = pad.z - pos.z
          let dist = @tmath.sqrt(dx * dx + dz * dz)
          if dist < (0.9 : Float) {
            f.state = HoppingToPad
            f.hop_start = pos
            f.hop_target = @tmath.Vec3::new(pad.x, (0.05 : Float), pad.z)
            f.hop_timer = (0.0 : Float)
            f.hop_duration = (0.28 : Float)
            f.hop_arc = (0.72 : Float)
          } else if dist > (0.001 : Float) {
            let speed = (2.65 : Float)
            let nx = pos.x + (dx / dist) * speed * clamped_dt
            let nz = pos.z + (dz / dist) * speed * clamped_dt
            scene.set_position(
              f.node,
              @tmath.Vec3::new(nx, -(0.02 : Float) + wave_bob(nx, nz, elapsed), nz),
            )
            scene.set_euler(f.node, (0.0 : Float), @tmath.atan2(-dx, -dz), (0.0 : Float))
            if f.swim_timer >= (0.28 : Float) {
              f.swim_timer = (0.0 : Float)
              ripples.disturb(nx, nz, -(0.18 : Float), (0.36 : Float))
            }
          }
        }
      }
      HoppingToPad => {
        f.hop_timer = f.hop_timer + clamped_dt
        let u = @tmath.min_f((1.0 : Float), f.hop_timer / f.hop_duration)
        scene.set_position(
          f.node,
          @tmath.Vec3::new(
            @tmath.lerp_f(f.hop_start.x, f.hop_target.x, u),
            @tmath.lerp_f(f.hop_start.y, f.hop_target.y, u) +
            @tmath.sin(u * (3.141592653589793 : Float)) * f.hop_arc,
            @tmath.lerp_f(f.hop_start.z, f.hop_target.z, u),
          ),
        )
        if u >= (1.0 : Float) {
          f.state = Waiting
          ripples.disturb(f.hop_target.x, f.hop_target.z, -(0.24 : Float), (0.48 : Float))
        }
      }
      Delivering => {
        f.hop_timer = f.hop_timer + clamped_dt
        let u = @tmath.min_f((1.0 : Float), f.hop_timer / f.hop_duration)
        if u < (1.0 : Float) {
          scene.set_position(
            f.node,
            @tmath.Vec3::new(
              @tmath.lerp_f(f.hop_start.x, f.hop_target.x, u),
              @tmath.lerp_f(f.hop_start.y, f.hop_target.y, u) +
              @tmath.sin(u * (3.141592653589793 : Float)) * f.hop_arc,
              @tmath.lerp_f(f.hop_start.z, f.hop_target.z, u),
            ),
          )
          scene.set_euler(f.node, (0.0 : Float), f.hop_timer * (5.0 : Float), (0.0 : Float))
        } else {
          f.swim_timer = f.swim_timer + clamped_dt
          let fade = @tmath.min_f((1.0 : Float), f.swim_timer / (0.36 : Float))
          let s = @tmath.max_f((0.01 : Float), (1.0 : Float) - fade)
          scene.set_position(
            f.node,
            @tmath.Vec3::new(
              f.hop_target.x,
              f.hop_target.y + @tmath.sin(fade * (3.141592653589793 : Float)) * (0.32 : Float),
              f.hop_target.z,
            ),
          )
          scene.set_uniform_scale(f.node, s)
          if fade >= (1.0 : Float) {
            f.state = Delivered
            scene.destroy_node(f.node)
            let _ = self.frogs.remove(i)
          }
        }
      }
      _ => ()
    }
    f.update_visual(scene, clamped_dt, elapsed)
    i = i - 1
  }
}

///|
pub struct HomeSite {
  color : Int
  x : Float
  z : Float
  ring : @t3d.NodeId
  flag : @t3d.NodeId
  group : @t3d.NodeId
  sign : @t3d.NodeId
  radius : Float
  mut pulse : Float
  phase : Float
}

///|
/// The four colour-coded home pads: flower wreath, pennant flag and a glowing
/// delivery ring that brightens when the matching frog rides the top.
pub struct Homes {
  group : @t3d.NodeId
  sites : Array[HomeSite]
}

///|
pub fn Homes::new(
  renderer : @t3d.Renderer3D,
  scene : @t3d.Scene,
  pond : PondData,
  theme : Theme,
) -> Homes raise {
  let group = scene.add_group(name="FrogHomes")
  let sites : Array[HomeSite] = []

  let pole_mat = renderer.create_material(
    @t3d.MaterialDesc::standard(mat_rgba(theme.home_pole), roughness=(0.78 : Float)),
  )
  let white_mat = renderer.create_material(
    @t3d.MaterialDesc::standard(mat_rgba(theme.home_emblem_bg), roughness=(0.55 : Float)),
  )
  let center_mat = renderer.create_material(
    @t3d.MaterialDesc::standard(mat_rgba(theme.home_flower_center), roughness=(0.45 : Float)).with_emissive(
      scale3(srgb_v3(theme.home_flower_center), 0.35),
    ),
  )
  let flower_mesh = renderer.upload_mesh(
    @tgeo.cone(radius=(0.24 : Float), height=(0.14 : Float), radial_segments=6),
  )
  let center_mesh = renderer.upload_mesh(
    @tgeo.sphere(radius=(0.085 : Float), width_segments=7, height_segments=5),
  )
  let pole_mesh = renderer.upload_mesh(
    @tgeo.cylinder(radius_top=(0.045 : Float), radius_bottom=(0.058 : Float), height=(1.75 : Float), radial_segments=7),
  )
  let flag_mesh = renderer.upload_mesh(
    @tgeo.plane(width=(0.88 : Float), height=(0.52 : Float), width_segments=4, height_segments=1),
  )
  let ring_mesh = renderer.upload_mesh(
    @tgeo.torus(radius=(3.2 : Float), tube=(0.045 : Float), radial_segments=6, tubular_segments=64),
  )
  let emblem_mesh = renderer.upload_mesh(
    @tgeo.cylinder(radius_top=(0.22 : Float), radius_bottom=(0.22 : Float), height=(0.06 : Float), radial_segments=12),
  )
  for pad in pond.pads {
    if !pad.is_home || pad.home_color < 0 {
      continue
    }
    let color = pad.home_color
    let spec = frog_hat_color(theme, color)
    let color_mat = renderer.create_material(
      @t3d.MaterialDesc::standard(mat_rgba(spec), roughness=(0.42 : Float)).with_emissive(scale3(srgb_v3(spec), 0.42)),
    )
    let ring_mat = renderer.create_material(
      @t3d.MaterialDesc::standard(mat_rgba(spec), roughness=(0.5 : Float))
        .with_emissive(scale3(srgb_v3(spec), 1.6))
        .with_alpha(@t3d.AlphaMode::Blend),
    )
    let home_group = scene.add_group(parent=group, name="Home")
    scene.set_position(home_group, @tmath.Vec3::new(pad.x, (0.0 : Float), pad.z))

    // Glowing delivery ring on the water.
    let ring = renderer.create_mesh_node(
      scene,
      ring_mesh,
      ring_mat,
      transform=@tmath.Transform::from_translation(@tmath.Vec3::new((0.0 : Float), (0.045 : Float), (0.0 : Float))),
      name="HomeRing",
      parent=home_group,
    )

    // Flower wreath.
    for i = 0; i < 8; i = i + 1 {
      let a = fi(i) / (8.0 : Float) * (6.283185307179586 : Float) + pad.rotation + (0.35 : Float)
      let r = pad.radius * (0.78 : Float)
      let fx = @tmath.cos(a) * r
      let fz = @tmath.sin(a) * r
      let petal = renderer.create_mesh_node(
        scene,
        flower_mesh,
        color_mat,
        transform=@tmath.Transform::from_translation(@tmath.Vec3::new(fx, (0.06 : Float), fz)),
        parent=home_group,
      )
      scene.set_euler(petal, (3.141592653589793 : Float), a, (0.0 : Float))
      let _center = renderer.create_mesh_node(
        scene,
        center_mesh,
        center_mat,
        transform=@tmath.Transform::from_translation(@tmath.Vec3::new(fx, (0.14 : Float), fz)),
        parent=home_group,
      )
    }

    // Signpost + pennant.
    let sign = scene.add_group(parent=home_group, name="HomeSign")
    scene.set_position(sign, @tmath.Vec3::new((0.0 : Float), (0.05 : Float), -pad.radius * (0.52 : Float)))
    let _pole = renderer.create_mesh_node(
      scene,
      pole_mesh,
      pole_mat,
      transform=@tmath.Transform::from_translation(@tmath.Vec3::new((0.0 : Float), (0.88 : Float), (0.0 : Float))),
      parent=sign,
    )
    let flag_mat = renderer.create_material(
      @t3d.MaterialDesc::standard(mat_rgba(spec), roughness=(0.5 : Float))
        .with_emissive(scale3(srgb_v3(spec), 0.25))
        .with_double_sided(true),
    )
    let flag = renderer.create_mesh_node(
      scene,
      flag_mesh,
      flag_mat,
      transform=@tmath.Transform::from_translation(@tmath.Vec3::new((0.46 : Float), (1.48 : Float), (0.0 : Float))),
      name="HomeFlag",
      parent=sign,
    )
    scene.set_euler(flag, (0.0 : Float), (0.25 : Float), (0.0 : Float))
    let _disc = renderer.create_mesh_node(
      scene,
      emblem_mesh,
      white_mat,
      transform=@tmath.Transform::from_translation(@tmath.Vec3::new((0.0 : Float), (1.02 : Float), (0.06 : Float))),
      parent=sign,
    )
    let _dot = renderer.create_mesh_node(
      scene,
      emblem_mesh,
      color_mat,
      transform=@tmath.Transform::from_translation(@tmath.Vec3::new((0.0 : Float), (1.02 : Float), (0.075 : Float))),
      parent=sign,
    )

    sites.push({
      color,
      x: pad.x,
      z: pad.z,
      ring,
      flag,
      group: home_group,
      sign: sign,
      radius: pad.radius,
      pulse: (0.0 : Float),
      phase: fi(color) * (1.4 : Float),
    })
  }
  { group, sites }
}

///|
pub fn Homes::update(
  self : Homes,
  scene : @t3d.Scene,
  dt : Float,
  elapsed : Float,
  top_color : Int,
  boat : Boat,
) -> Unit {
  for site in self.sites {
    // Sink the home wreath/ring/signpost under the hull while the boat rows
    // over the pad, exactly like the loose lily pads.
    let press = pad_press(boat, site.x, site.z, site.radius)
    scene.set_position(site.group, @tmath.Vec3::new(site.x, -press, site.z))
    // The 1.75-unit signpost is too tall to duck under the keel with the rest
    // of the wreath, so it dives deeper and its pennant clears the hull.
    scene.set_position(
      site.sign,
      @tmath.Vec3::new((0.0 : Float), (0.05 : Float) - press * (2.6 : Float), -site.radius * (0.52 : Float)),
    )
    let target = if top_color == site.color { (1.0 : Float) } else { (0.0 : Float) }
    site.pulse = @tmath.lerp_f(site.pulse, target, (1.0 : Float) - @tmath.exp(-(5.0 : Float) * dt))
    let scale = (1.0 : Float) + site.pulse * (0.08 : Float) + @tmath.sin(elapsed * (2.8 : Float) + site.phase) * (0.01 : Float)
    scene.set_uniform_scale(site.ring, scale)
    scene.set_euler(site.flag, (0.0 : Float), (0.25 : Float) + @tmath.sin(elapsed * (3.4 : Float) + site.phase) * (0.22 : Float), (0.0 : Float))
  }
}

///|
#derive(Eq)
pub(all) enum GameState {
  Title
  Playing
  Ended
}

///|
#derive(Eq)
pub(all) enum GameMode {
  Day
  Zen
}

///|
pub struct Game {
  mut state : GameState
  mut mode : GameMode
  mut day_progress : Float
  mut day_elapsed : Float
  mut score : Int
  mut frogs_ferried : Int
  mut tallest_stack : Int
  mut best_chain : Int
  mut best_score : Int
  homes : Homes
  manager : FrogManager
  sun : @t3d.NodeId
  hemi : @t3d.NodeId
  ripples : Ripples
  theme : Theme
  mut toast : String
  mut toast_timer : Float
  mut toast_r : Float
  mut toast_g : Float
  mut toast_b : Float
}

///|
pub fn Game::new(
  renderer : @t3d.Renderer3D,
  scene : @t3d.Scene,
  pond : PondData,
  boat : Boat,
  ripples : Ripples,
  theme : Theme,
) -> Game raise {
  let homes = Homes::new(renderer, scene, pond, theme)
  let manager = FrogManager::new(renderer, scene, pond, homes, theme)
  let sun = scene.add_directional_light(
    direction=@tmath.Vec3::new(-(0.45 : Float), -(1.0 : Float), (0.35 : Float)).normalize(),
    intensity=(3.1 : Float),
    color=srgb_v3(theme.morning.sun_color),
    shadow=true,
  )
  let hemi = scene.add_hemisphere_light(
    srgb_v3(theme.morning.hemi_sky),
    srgb_v3(theme.morning.hemi_ground),
    intensity=(0.66 : Float),
  )
  let game : Game = {
    state: Title,
    mode: Day,
    day_progress: (0.0 : Float),
    day_elapsed: (0.0 : Float),
    score: 0,
    frogs_ferried: 0,
    tallest_stack: 0,
    best_chain: 0,
    best_score: 0,
    homes,
    manager,
    sun,
    hemi,
    ripples,
    theme,
    toast: "",
    toast_timer: (0.0 : Float),
    toast_r: (1.0 : Float),
    toast_g: (1.0 : Float),
    toast_b: (1.0 : Float),
  }
  game
}

///|
fn Game::show_toast(self : Game, msg : String, color : @tmath.Vec3) -> Unit {
  self.toast = msg
  self.toast_timer = (2.4 : Float)
  self.toast_r = color.x
  self.toast_g = color.y
  self.toast_b = color.z
}

///|
pub fn Game::start_run(self : Game, mode : GameMode) -> Unit {
  self.mode = mode
  self.state = Playing
  self.day_elapsed = (0.0 : Float)
  self.day_progress = (0.0 : Float)
  self.score = 0
  self.frogs_ferried = 0
  self.tallest_stack = 0
  self.best_chain = 0
}

///|
pub fn Game::return_to_title(self : Game) -> Unit {
  self.state = Title
  self.day_progress = (0.0 : Float)
  self.day_elapsed = (0.0 : Float)
}

///|
pub fn Game::finish_day(self : Game) -> Unit {
  if self.state != Playing {
    return
  }
  self.state = Ended
  if self.score > self.best_score {
    self.best_score = self.score
  }
}

///|
/// The interpolated day-cycle lighting for the current progress.
pub struct DayLight {
  bg : @tmath.Vec3
  fog : @tmath.Vec3
  sun_color : @tmath.Vec3
  sun_intensity : Float
  hemi_sky : @tmath.Vec3
  hemi_ground : @tmath.Vec3
  hemi_intensity : Float
  sun_offset : @tmath.Vec3
}

///|
fn Game::light(self : Game) -> DayLight {
  let p = @tmath.clamp_f(self.day_progress, (0.0 : Float), (1.0 : Float))
  let th = self.theme
  let sun_offset = @tmath.Vec3::new(
    @tmath.lerp_f(th.sun_start.x, th.sun_end.x, p),
    @tmath.lerp_f(th.sun_start.y, th.sun_end.y, @tmath.pow(p, (1.05 : Float))),
    @tmath.lerp_f(th.sun_start.z, th.sun_end.z, p),
  )
  if p < (0.50 : Float) {
    let t = p / (0.50 : Float)
    {
      bg: lerp_v3(th.morning.bg, th.golden.bg, t),
      fog: lerp_v3(th.morning.fog, th.golden.fog, t),
      sun_color: lerp_v3(th.morning.sun_color, th.golden.sun_color, t),
      sun_intensity: @tmath.lerp_f(th.morning.sun_intensity, th.golden.sun_intensity, t),
      hemi_sky: lerp_v3(th.morning.hemi_sky, th.golden.hemi_sky, t),
      hemi_ground: lerp_v3(th.morning.hemi_ground, th.golden.hemi_ground, t),
      hemi_intensity: @tmath.lerp_f(th.morning.hemi_intensity, th.golden.hemi_intensity, t),
      sun_offset,
    }
  } else if p < (0.92 : Float) {
    let t = (p - (0.50 : Float)) / (0.42 : Float)
    {
      bg: lerp_v3(th.golden.bg, th.twilight.bg, t),
      fog: lerp_v3(th.golden.fog, th.twilight.fog, t),
      sun_color: lerp_v3(th.golden.sun_color, th.twilight.sun_color, t),
      sun_intensity: @tmath.lerp_f(th.golden.sun_intensity, th.twilight.sun_intensity, t),
      hemi_sky: lerp_v3(th.golden.hemi_sky, th.twilight.hemi_sky, t),
      hemi_ground: lerp_v3(th.golden.hemi_ground, th.twilight.hemi_ground, t),
      hemi_intensity: @tmath.lerp_f(th.golden.hemi_intensity, th.twilight.hemi_intensity, t),
      sun_offset,
    }
  } else {
    let t = (p - (0.92 : Float)) / (0.08 : Float)
    {
      bg: lerp_v3(th.twilight.bg, th.blue_hour.bg, t),
      fog: lerp_v3(th.twilight.fog, th.blue_hour.fog, t),
      sun_color: lerp_v3(th.twilight.sun_color, th.blue_hour.sun_color, t),
      sun_intensity: @tmath.lerp_f(th.twilight.sun_intensity, th.blue_hour.sun_intensity, t),
      hemi_sky: lerp_v3(th.twilight.hemi_sky, th.blue_hour.hemi_sky, t),
      hemi_ground: lerp_v3(th.twilight.hemi_ground, th.blue_hour.hemi_ground, t),
      hemi_intensity: @tmath.lerp_f(th.twilight.hemi_intensity, th.blue_hour.hemi_intensity, t),
      sun_offset,
    }
  }
}

///|
pub fn Game::bg_color(self : Game) -> @tmath.Vec3 {
  self.light().bg
}

///|
pub fn Game::fog_color(self : Game) -> @tmath.Vec3 {
  self.light().fog
}

///|
pub fn Game::sun_color(self : Game) -> @tmath.Vec3 {
  self.light().sun_color
}

///|
pub fn Game::sun_intensity(self : Game) -> Float {
  self.light().sun_intensity
}

///|
pub fn Game::hemi_sky(self : Game) -> @tmath.Vec3 {
  self.light().hemi_sky
}

///|
pub fn Game::hemi_ground(self : Game) -> @tmath.Vec3 {
  self.light().hemi_ground
}

///|
pub fn Game::hemi_intensity(self : Game) -> Float {
  self.light().hemi_intensity
}

///|
pub fn Game::sun_dir(self : Game) -> @tmath.Vec3 {
  let o = self.light().sun_offset
  @tmath.Vec3::new(-o.x, -o.y, -o.z).normalize()
}

///|
pub fn Game::dusk_factor(self : Game) -> Float {
  let p = @tmath.clamp_f(self.day_progress, (0.0 : Float), (1.0 : Float))
  if p < (0.5 : Float) {
    p / (0.5 : Float) * (0.18 : Float)
  } else if p < (0.9 : Float) {
    @tmath.lerp_f((0.18 : Float), (0.70 : Float), (p - (0.5 : Float)) / (0.4 : Float))
  } else {
    @tmath.lerp_f((0.70 : Float), (0.88 : Float), (p - (0.9 : Float)) / (0.1 : Float))
  }
}

///|
pub fn Game::golden_factor(self : Game) -> Float {
  let p = self.day_progress
  @tmath.smoothstep((0.25 : Float), (0.50 : Float), p) * ((1.0 : Float) - @tmath.smoothstep((0.55 : Float), (0.85 : Float), p))
}

///|
pub fn Game::caustics_intensity(self : Game) -> Float {
  @tmath.lerp_f(
    self.theme.caustics.day_intensity,
    self.theme.caustics.dusk_intensity,
    @tmath.smoothstep((0.55 : Float), (0.96 : Float), self.day_progress),
  )
}

///|
pub fn Game::sky_reflect(self : Game) -> @tmath.Vec3 {
  let w = self.theme.water
  let p = @tmath.clamp_f(self.day_progress, (0.0 : Float), (1.0 : Float))
  if p < (0.50 : Float) {
    lerp_v3(w.sky_reflect_day, w.sky_reflect_golden, p / (0.50 : Float))
  } else if p < (0.90 : Float) {
    lerp_v3(w.sky_reflect_golden, w.sky_reflect_twilight, (p - (0.50 : Float)) / (0.40 : Float))
  } else {
    lerp_v3(w.sky_reflect_twilight, w.sky_reflect_blue_hour, (p - (0.90 : Float)) / (0.10 : Float))
  }
}

///|
pub fn Game::glint_intensity(self : Game) -> Float {
  let p = @tmath.clamp_f(self.day_progress, (0.0 : Float), (1.0 : Float))
  if p < (0.50 : Float) {
    (1.0 : Float)
  } else if p < (0.90 : Float) {
    @tmath.lerp_f((1.0 : Float), (0.85 : Float), (p - (0.50 : Float)) / (0.40 : Float))
  } else {
    @tmath.lerp_f((0.85 : Float), (0.68 : Float), (p - (0.90 : Float)) / (0.10 : Float))
  }
}

///|
/// Phase lighting forwarded to the scene lights.
pub fn Game::apply_day_cycle(self : Game, scene : @t3d.Scene, boat : Boat) -> Unit {
  let l = self.light()
  let dir = @tmath.Vec3::new(-l.sun_offset.x, -l.sun_offset.y, -l.sun_offset.z).normalize()
  scene.set_payload(
    self.sun,
    @t3d.NodePayload::Light(
      @t3d.Light::directional(dir, l.sun_intensity, shadow=@t3d.ShadowDesc::default()),
    ),
  )
  scene.set_payload(
    self.hemi,
    @t3d.NodePayload::Light(
      @t3d.Light::hemisphere(srgb_v3(l.hemi_sky), srgb_v3(l.hemi_ground), l.hemi_intensity),
    ),
  )
  let _ = boat
}

///|
pub fn Game::update(
  self : Game,
  renderer : @t3d.Renderer3D,
  scene : @t3d.Scene,
  dt : Float,
  elapsed : Float,
  boat : Boat,
  camera_pos : @tmath.Vec3,
  anchor : @t3d.NodeId,
) -> Unit raise {
  let clamped_dt = @tmath.min_f(dt, (0.05 : Float))
  if self.state == Playing && self.mode == Day {
    self.day_elapsed = self.day_elapsed + clamped_dt
    self.day_progress = @tmath.min_f((1.0 : Float), self.day_elapsed / (180.0 : Float))
    if self.day_elapsed >= (180.0 : Float) {
      self.finish_day()
    }
  }
  self.apply_day_cycle(scene, boat)

  let active = self.state == Playing
  self.manager.update(
    renderer,
    scene,
    clamped_dt,
    elapsed,
    active,
    boat,
    self.ripples,
    camera_pos,
    anchor,
  )
  let top_color = match self.manager.stack.top() {
    Some(f) => f.color
    None => -1
  }
  self.homes.update(scene, clamped_dt, elapsed, top_color, boat)

  // Drain this frame's gameplay events into score and toasts.
  let ev = self.manager.events
  if ev.pickups > 0 && ev.tallest > self.tallest_stack {
    self.tallest_stack = ev.tallest
    if ev.tallest >= 5 && ev.tallest % 3 == 0 {
      self.show_toast("\{ev.tallest}-frog tower!", @tmath.Vec3::new((1.0 : Float), (0.95 : Float), (0.6 : Float)))
    }
  }
  if ev.falls > 0 {
    self.show_toast("Plop! Steer gently!", @tmath.Vec3::new((0.3 : Float), (0.62 : Float), (0.88 : Float)))
  }
  self.frogs_ferried = self.frogs_ferried + ev.deliveries
  if ev.last_chain > 0 {
    self.score = self.score + ev.last_points
    if ev.last_chain > self.best_chain {
      self.best_chain = ev.last_chain
    }
    let spec = frog_hat_color(self.theme, ev.last_color)
    let msg = if ev.last_chain > 1 {
      "\{ev.last_chain}x chain! +\{ev.last_points} pts"
    } else {
      "+\{ev.last_points} delivered!"
    }
    self.show_toast(msg, spec)
  }
  self.manager.events = GameEvents::new()

  if self.toast_timer > (0.0 : Float) {
    self.toast_timer = @tmath.max_f((0.0 : Float), self.toast_timer - clamped_dt)
  }
}