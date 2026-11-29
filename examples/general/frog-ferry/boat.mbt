// Hero rowboat — procedural hull, oars, rower, lantern, and the arcade
// physics from the reference `src/scene/Boat.ts` + `src/game/BoatSpec.ts`.
//
// Model space follows three.js: bow at -Z, stern at +Z, +Y up. The rig is
//   boat (world position + heading)
//     └ tilt (roll / pitch)  ── visual root (uniform (1.52 : Float) scale)
//     └ stack anchor (unscaled, so frogs stay a constant size)

///|
pub const BOAT_SCALE : Float = (1.52 : Float)

///|
pub const BOAT_HALF_LEN : Float = (1.76 : Float)

///|
pub const BOAT_HALF_LEN_WORLD : Float = (2.6752 : Float)

///|
pub const STACK_STEP : Float = (0.78 : Float)

///|
pub fn boat_sheer_y(t : Float) -> Float {
  let one_minus : Float = (1.0 : Float) - t
  @tmath.pow(one_minus, (2.6 : Float)) * (0.18 : Float) + @tmath.pow(t, (2.4 : Float)) * (0.11 : Float)
}

///|
pub fn boat_half_beam(t : Float) -> Float {
  if t <= (0.0 : Float) {
    (0.02 : Float)
  } else if t >= (1.0 : Float) {
    (0.44 : Float)
  } else {
    let bow = @tmath.sin(@tmath.pow(t, (0.66 : Float)) * (3.141592653589793 : Float))
    let stern = @tmath.pow(t, (2.0 : Float)) * (0.44 : Float)
    @tmath.max_f((0.02 : Float), bow * (0.80 : Float) + stern * ((1.0 : Float) - bow * (0.5 : Float)))
  }
}

///|
fn push_tri(indices : Array[UInt], a : Int, b : Int, c : Int, flip : Bool) -> Unit {
  if flip {
    indices.push(a.reinterpret_as_uint())
    indices.push(c.reinterpret_as_uint())
    indices.push(b.reinterpret_as_uint())
  } else {
    indices.push(a.reinterpret_as_uint())
    indices.push(b.reinterpret_as_uint())
    indices.push(c.reinterpret_as_uint())
  }
}

///|
/// Lapstrake-style hull shell: stations along Z × a keel→gunwale profile,
/// plus a transom cap. `inset` builds the inner shell; `flip` reverses the
/// winding (used for the inner faces).
pub fn build_hull_shell(inset : Float, flip : Bool) -> @tgeo.MeshData {
  let len_segs = 26
  let prof_segs = 10
  let cols = prof_segs * 2 + 1
  let rows = len_segs + 1
  let positions : Array[@tmath.Vec3] = []
  let uvs : Array[@tmath.Vec2] = []
  let indices : Array[UInt] = []

  for iz = 0; iz <= len_segs; iz = iz + 1 {
    let t = fi(iz) / fi(len_segs)
    let z = -BOAT_HALF_LEN + t * BOAT_HALF_LEN * (2.0 : Float)
    let w_max = @tmath.max_f((0.01 : Float), boat_half_beam(t) - inset)
    let y_top = boat_sheer_y(t) - (if inset > (0.0 : Float) { (0.02 : Float) } else { (0.0 : Float) })
    let y_keel = -(0.24 : Float) +
      inset * (0.6 : Float) +
      @tmath.pow((1.0 : Float) - t, (3.0 : Float)) * (0.2 : Float) +
      @tmath.pow(t, (3.4 : Float)) * (0.14 : Float)
    for ip = 0; ip <= prof_segs * 2; ip = ip + 1 {
      let s = fi(ip) / fi(prof_segs) - (1.0 : Float)
      let abs_s = @tmath.abs_f(s)
      let x = @tmath.sign_f(s) * w_max * @tmath.pow(abs_s, (0.72 : Float))
      let y = y_keel + (y_top - y_keel) * @tmath.pow(abs_s, (1.85 : Float))
      positions.push(@tmath.Vec3::new(x, y, z))
      uvs.push(
        @tmath.Vec2::new(
          t * (1.25 : Float),
          fi(ip) / fi(prof_segs * 2),
        ),
      )
    }
  }

  for iz = 0; iz < len_segs; iz = iz + 1 {
    for ip = 0; ip < prof_segs * 2; ip = ip + 1 {
      let a = iz * cols + ip
      let b = (iz + 1) * cols + ip
      let c = (iz + 1) * cols + ip + 1
      let d = iz * cols + ip + 1
      push_tri(indices, a, b, c, flip)
      push_tri(indices, a, c, d, flip)
    }
  }

  // Stern transom: fan the last station ring to its centre.
  let stern_base = len_segs * cols
  let center_idx = positions.length()
  let stern_keel = -(0.24 : Float) + inset * (0.6 : Float)
  positions.push(
    @tmath.Vec3::new((0.0 : Float), (stern_keel + boat_sheer_y((1.0 : Float))) * (0.5 : Float), BOAT_HALF_LEN),
  )
  uvs.push(@tmath.Vec2::new((0.0 : Float), (0.5 : Float)))
  for ip = 0; ip < prof_segs * 2; ip = ip + 1 {
    push_tri(indices, stern_base + ip, stern_base + ip + 1, center_idx, !flip)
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
/// Fractal hash in [0, 1) for cosmetic jitter without global RNG state.
fn hash01(seed : Float) -> Float {
  let n = @tmath.sin(seed * (12.9898 : Float)) * (43758.5453 : Float)
  n - n.floor()
}

///|
/// Gunwale rim: a closed tube following the sheer line.
pub fn build_rim() -> @tgeo.MeshData {
  let pts : Array[@tmath.Vec3] = []
  let segs = 26
  for iz = 0; iz < segs; iz = iz + 1 {
    let t = fi(iz) / fi(segs)
    let z = -BOAT_HALF_LEN + t * BOAT_HALF_LEN * (2.0 : Float)
    let w = boat_half_beam(t)
    let y = boat_sheer_y(t) + (0.004 : Float)
    pts.push(@tmath.Vec3::new(-w, y, z))
  }
  for iz = segs - 1; iz >= 0; iz = iz - 1 {
    let t = fi(iz) / fi(segs)
    let z = -BOAT_HALF_LEN + t * BOAT_HALF_LEN * (2.0 : Float)
    let w = boat_half_beam(t)
    let y = boat_sheer_y(t) + (0.004 : Float)
    pts.push(@tmath.Vec3::new(w, y, z))
  }
  let dense = @tgeo.catmull_rom_chain(pts, samples_per_segment=4, closed=true)
  @tgeo.tube(dense, tubular_segments=96, radius=(0.048 : Float), radial_segments=6, closed=true)
}

///|
pub struct Boat {
  node : @t3d.NodeId
  tilt : @t3d.NodeId
  rower : @t3d.NodeId
  oar_l : @t3d.NodeId
  oar_r : @t3d.NodeId
  stack_anchor : @t3d.NodeId
  lantern : @t3d.NodeId
  lantern_material : @t3d.MaterialHandle
  mut px : Float
  mut py : Float
  mut pz : Float
  mut vx : Float
  mut vz : Float
  mut heading : Float
  mut angular_velocity : Float
  mut roll : Float
  mut pitch : Float
  mut row_phase_l : Float
  mut row_phase_r : Float
  mut prev_sin_l : Float
  mut prev_sin_r : Float
  mut wake_timer : Float
  mut idle_ripple_timer : Float
}

///|
pub fn Boat::position(self : Boat) -> @tmath.Vec3 {
  @tmath.Vec3::new(self.px, self.py, self.pz)
}

///|
pub fn Boat::speed(self : Boat) -> Float {
  @tmath.sqrt(self.vx * self.vx + self.vz * self.vz)
}

///|
pub fn Boat::forward(self : Boat) -> @tmath.Vec2 {
  @tmath.Vec2::new(-@tmath.sin(self.heading), -@tmath.cos(self.heading))
}

///|
fn add_part(
  renderer : @t3d.Renderer3D,
  scene : @t3d.Scene,
  mesh : @tgeo.MeshData,
  desc : @t3d.MaterialDesc,
  parent : @t3d.NodeId,
  x : Float,
  y : Float,
  z : Float,
  name : String,
) -> @t3d.NodeId raise {
  renderer.add(
    scene,
    mesh,
    desc,
    transform=@tmath.Transform::from_translation(@tmath.Vec3::new(x, y, z)),
    parent~,
    name~,
  )
}

///|
fn set_mesh_bounds(
  renderer : @t3d.Renderer3D,
  scene : @t3d.Scene,
  node : @t3d.NodeId,
  mesh : @t3d.MeshHandle,
) -> Unit {
  match renderer.mesh_bounds(mesh) {
    Some(b) => scene.set_local_bounds(node, Some(b))
    None => ()
  }
}

///|
pub fn Boat::spawn(
  renderer : @t3d.Renderer3D,
  scene : @t3d.Scene,
  theme : Theme,
) -> Boat raise {
  let bt = theme.boat
  let node = scene.add_group(name="HeroBoat")
  let tilt = scene.add_group(parent=node, name="BoatTilt")
  let visual = scene.add_group(parent=tilt, name="BoatVisual")
  scene.set_uniform_scale(visual, BOAT_SCALE)

  let wood = renderer.create_material(
    @t3d.MaterialDesc::standard(mat_rgba(bt.outer_wood), roughness=(0.72 : Float)),
  )
  let inner_wood = renderer.create_material(
    @t3d.MaterialDesc::standard(mat_rgba(bt.inner_wood), roughness=(0.8 : Float)),
  )
  let rim_mat = renderer.create_material(
    @t3d.MaterialDesc::standard(mat_rgba(bt.rim), roughness=(0.38 : Float)),
  )
  let seat_mat = renderer.create_material(
    @t3d.MaterialDesc::standard(mat_rgba(v3((0.78 : Float), (0.62 : Float), (0.42 : Float))), roughness=(0.75 : Float)),
  )
  let brass_mat = renderer.create_material(
    @t3d.MaterialDesc::standard(mat_rgba(bt.brass), metallic=(0.85 : Float), roughness=(0.32 : Float)),
  )
  let oar_mat = renderer.create_material(
    @t3d.MaterialDesc::standard(mat_rgba(bt.oar_shaft), roughness=(0.7 : Float)),
  )
  let oar_stripe_mat = renderer.create_material(
    @t3d.MaterialDesc::standard(mat_rgba(bt.oar_stripe), roughness=(0.55 : Float)),
  )
  let tunic_mat = renderer.create_material(
    @t3d.MaterialDesc::standard(mat_rgba(bt.rower_tunic), roughness=(0.85 : Float)),
  )
  let vest_mat = renderer.create_material(
    @t3d.MaterialDesc::standard(mat_rgba(bt.rower_vest), roughness=(0.8 : Float)),
  )
  let skin_mat = renderer.create_material(
    @t3d.MaterialDesc::standard(mat_rgba(bt.rower_skin), roughness=(0.7 : Float)),
  )
  let hat_mat = renderer.create_material(
    @t3d.MaterialDesc::standard(mat_rgba(bt.hat_band), roughness=(0.6 : Float)),
  )
  let lantern_mat = renderer.create_material(
    @t3d.MaterialDesc::standard(mat_rgba(bt.lantern_globe), roughness=(0.35 : Float)).with_emissive(
      srgb_v3(bt.lantern_emissive),
    ),
  )

  // Outer + inner hull shells and the red gunwale rim.
  let outer = build_hull_shell((0.0 : Float), false)
  let outer_handle = renderer.upload_mesh(outer)
  let outer_node = renderer.create_mesh_node(
    scene,
    outer_handle,
    wood,
    transform=@tmath.Transform::identity(),
    name="HullOuter",
    parent=visual,
  )
  set_mesh_bounds(renderer, scene, outer_node, outer_handle)

  let inner = build_hull_shell((0.044 : Float), true)
  let inner_handle = renderer.upload_mesh(inner)
  let inner_node = renderer.create_mesh_node(
    scene,
    inner_handle,
    inner_wood,
    transform=@tmath.Transform::identity(),
    name="HullInner",
    parent=visual,
  )
  set_mesh_bounds(renderer, scene, inner_node, inner_handle)

  let rim_handle = renderer.upload_mesh(build_rim())
  let rim_node = renderer.create_mesh_node(
    scene,
    rim_handle,
    rim_mat,
    transform=@tmath.Transform::identity(),
    name="Gunwale",
    parent=visual,
  )
  set_mesh_bounds(renderer, scene, rim_node, rim_handle)

  // Bench, floorboards, bow deck.
  let _bench = add_part(
    renderer,
    scene,
    @tgeo.box(width=(1.18 : Float), height=(0.055 : Float), depth=(0.34 : Float)),
    @t3d.MaterialDesc::standard(mat_rgba(bt.outer_wood), roughness=(0.7 : Float)),
    visual,
    (0.0 : Float),
    (0.02 : Float),
    (0.42 : Float),
    "Bench",
  )
  let _floor = add_part(
    renderer,
    scene,
    @tgeo.box(width=(0.86 : Float), height=(0.03 : Float), depth=(2.1 : Float)),
    @t3d.MaterialDesc::standard(mat_rgba(v3((0.55 : Float), (0.36 : Float), (0.2 : Float))), roughness=(0.85 : Float)),
    visual,
    (0.0 : Float),
    -(0.16 : Float),
    (0.1 : Float),
    "Floorboards",
  )
  let _deck = add_part(
    renderer,
    scene,
    @tgeo.box(width=(0.5 : Float), height=(0.03 : Float), depth=(0.55 : Float)),
    @t3d.MaterialDesc::standard(mat_rgba(bt.outer_wood), roughness=(0.7 : Float)),
    visual,
    (0.0 : Float),
    (0.02 : Float),
    -(1.35 : Float),
    "BowDeck",
  )
  let _brass_ring = add_part(
    renderer,
    scene,
    @tgeo.torus(radius=(0.09 : Float), tube=(0.018 : Float), radial_segments=8, tubular_segments=16),
    @t3d.MaterialDesc::standard(mat_rgba(bt.brass), metallic=(0.9 : Float), roughness=(0.25 : Float)),
    visual,
    (0.0 : Float),
    (0.06 : Float),
    -(1.55 : Float),
    "BowRing",
  )

  // --- Rower: torso pivot so the rowing lean animates ---
  let rower = scene.add_group(parent=visual, name="Rower")
  scene.set_position(rower, @tmath.Vec3::new((0.0 : Float), (0.05 : Float), (0.32 : Float)))
  let _torso = add_part(
    renderer,
    scene,
    @tgeo.capsule(radius=(0.2 : Float), length=(0.3 : Float), cap_segments=4, radial_segments=10),
    @t3d.MaterialDesc::standard(mat_rgba(bt.rower_tunic), roughness=(0.85 : Float)),
    rower,
    (0.0 : Float),
    (0.26 : Float),
    (0.0 : Float),
    "Torso",
  )
  let _vest = add_part(
    renderer,
    scene,
    @tgeo.box(width=(0.3 : Float), height=(0.26 : Float), depth=(0.12 : Float)),
    @t3d.MaterialDesc::standard(mat_rgba(bt.rower_vest), roughness=(0.8 : Float)),
    rower,
    (0.0 : Float),
    (0.3 : Float),
    -(0.13 : Float),
    "Vest",
  )
  let _head = add_part(
    renderer,
    scene,
    @tgeo.sphere(radius=(0.13 : Float), width_segments=14, height_segments=10),
    @t3d.MaterialDesc::standard(mat_rgba(bt.rower_skin), roughness=(0.7 : Float)),
    rower,
    (0.0 : Float),
    (0.56 : Float),
    -(0.02 : Float),
    "Head",
  )
  let _hat_brim = add_part(
    renderer,
    scene,
    @tgeo.cylinder(radius_top=(0.22 : Float), radius_bottom=(0.23 : Float), height=(0.03 : Float), radial_segments=16),
    @t3d.MaterialDesc::standard(mat_rgba(v3((0.94 : Float), (0.85 : Float), (0.55 : Float))), roughness=(0.8 : Float)),
    rower,
    (0.0 : Float),
    (0.68 : Float),
    -(0.02 : Float),
    "HatBrim",
  )
  let _hat_band = add_part(
    renderer,
    scene,
    @tgeo.cylinder(radius_top=(0.145 : Float), radius_bottom=(0.155 : Float), height=(0.045 : Float), radial_segments=14),
    @t3d.MaterialDesc::standard(mat_rgba(bt.hat_band), roughness=(0.6 : Float)),
    rower,
    (0.0 : Float),
    (0.705 : Float),
    -(0.02 : Float),
    "HatBand",
  )
  let _hat_crown = add_part(
    renderer,
    scene,
    @tgeo.cylinder(radius_top=(0.09 : Float), radius_bottom=(0.14 : Float), height=(0.09 : Float), radial_segments=14),
    @t3d.MaterialDesc::standard(mat_rgba(v3((0.94 : Float), (0.85 : Float), (0.55 : Float))), roughness=(0.8 : Float)),
    rower,
    (0.0 : Float),
    (0.755 : Float),
    -(0.02 : Float),
    "HatCrown",
  )

  // --- Oars: a pivot at the oarlock, shaft + blade along +X. The port oar
  // reuses the same mesh yawed 180° so each blade reaches out on its own side
  // of the hull (a yaw keeps the triangle winding, unlike a -X scale). ---
  let oar_mesh = build_oar()
  let oar_handle = renderer.upload_mesh(oar_mesh)
  let oar_port_handle = renderer.upload_mesh(
    oar_mesh.transformed(
      @tmath.Affine3::from_quat(
        @tmath.Quat::from_axis_angle(
          @tmath.Vec3::new((0.0 : Float), (1.0 : Float), (0.0 : Float)),
          (3.141592653589793 : Float),
        ),
      ),
    ),
  )
  let oar_l = scene.add_group(parent=visual, name="OarPort")
  scene.set_position(oar_l, @tmath.Vec3::new(-(0.78 : Float), (0.45 : Float), -(0.33 : Float)))
  scene.set_euler(oar_l, (0.0 : Float), -(0.18 : Float), (0.24 : Float))
  let oar_l_body = renderer.create_mesh_node(
    scene,
    oar_port_handle,
    oar_mat,
    transform=@tmath.Transform::identity(),
    name="OarPortBody",
    parent=oar_l,
  )
  set_mesh_bounds(renderer, scene, oar_l_body, oar_port_handle)

  let oar_r = scene.add_group(parent=visual, name="OarStarboard")
  scene.set_position(oar_r, @tmath.Vec3::new((0.78 : Float), (0.45 : Float), -(0.33 : Float)))
  scene.set_euler(oar_r, (0.0 : Float), (0.18 : Float), -(0.24 : Float))
  let oar_r_body = renderer.create_mesh_node(
    scene,
    oar_handle,
    oar_mat,
    transform=@tmath.Transform::identity(),
    name="OarStarboardBody",
    parent=oar_r,
  )
  set_mesh_bounds(renderer, scene, oar_r_body, oar_handle)

  // --- Lantern near the bow + the dusk point light ---
  let lantern = scene.add_group(parent=visual, name="Lantern")
  scene.set_position(lantern, @tmath.Vec3::new((0.0 : Float), (0.52 : Float), -(1.42 : Float)))
  let _lantern_post = add_part(
    renderer,
    scene,
    @tgeo.cylinder(radius_top=(0.018 : Float), radius_bottom=(0.018 : Float), height=(0.34 : Float), radial_segments=6),
    @t3d.MaterialDesc::standard(mat_rgba(bt.brass), metallic=(0.9 : Float), roughness=(0.35 : Float)),
    lantern,
    (0.0 : Float),
    (0.17 : Float),
    (0.0 : Float),
    "LanternPost",
  )
  let _lantern_globe = add_part(
    renderer,
    scene,
    @tgeo.sphere(radius=(0.075 : Float), width_segments=12, height_segments=8),
    @t3d.MaterialDesc::standard(mat_rgba(bt.lantern_globe), roughness=(0.35 : Float)),
    lantern,
    (0.0 : Float),
    (0.38 : Float),
    (0.0 : Float),
    "LanternGlobe",
  )
  let _lantern_cap = add_part(
    renderer,
    scene,
    @tgeo.cone(radius=(0.09 : Float), height=(0.07 : Float), radial_segments=10),
    @t3d.MaterialDesc::standard(mat_rgba(bt.brass), metallic=(0.9 : Float), roughness=(0.35 : Float)),
    lantern,
    (0.0 : Float),
    (0.47 : Float),
    (0.0 : Float),
    "LanternCap",
  )

  // Frog stack anchor: outside the scaled visual root so frogs keep their
  // authored size; parented to the tilt group so they lean with the hull.
  let stack_anchor = scene.add_group(parent=tilt, name="FrogStackAnchor")
  scene.set_position(
    stack_anchor,
    @tmath.Vec3::new((0.0 : Float), (0.30 : Float) * BOAT_SCALE, (1.00 : Float) * BOAT_SCALE),
  )

  let boat : Boat = {
    node,
    tilt,
    rower,
    oar_l,
    oar_r,
    stack_anchor,
    lantern,
    lantern_material: lantern_mat,
    px: (0.0 : Float),
    py: (0.0 : Float),
    pz: (4.2 : Float),
    vx: (0.0 : Float),
    vz: (0.0 : Float),
    heading: (0.14 : Float),
    angular_velocity: (0.0 : Float),
    roll: (0.0 : Float),
    pitch: (0.0 : Float),
    row_phase_l: (0.0 : Float),
    row_phase_r: (0.0 : Float),
    prev_sin_l: (0.0 : Float),
    prev_sin_r: (0.0 : Float),
    wake_timer: (0.0 : Float),
    idle_ripple_timer: (0.0 : Float),
  }
  boat.sync_nodes(scene, (0.0 : Float))
  boat
}

///|
/// A single oar: shaft along +X with a striped blade and a leather grip.
pub fn build_oar() -> @tgeo.MeshData {
  let parts : Array[@tgeo.MeshData] = []
  let shaft = @tgeo.cylinder(
    radius_top=(0.022 : Float),
    radius_bottom=(0.026 : Float),
    height=(1.86 : Float),
    radial_segments=8,
  )
  // Cylinders are Y-up: rotate to lie along +X and shift so the grip sits at
  // the oarlock pivot.
  let rot = @tmath.Affine3::from_quat(
    @tmath.Quat::from_axis_angle(@tmath.Vec3::new((0.0 : Float), (0.0 : Float), (1.0 : Float)), (1.5707963267948966 : Float)),
  )
  let placed = shaft.transformed(rot).transformed(
    @tmath.Affine3::from_translation(@tmath.Vec3::new((0.93 : Float), (0.0 : Float), (0.0 : Float))),
  )
  parts.push(placed)
  let blade = @tgeo.box(width=(0.26 : Float), height=(0.014 : Float), depth=(0.13 : Float))
  parts.push(
    blade.transformed(
      @tmath.Affine3::from_translation(@tmath.Vec3::new((1.72 : Float), (0.0 : Float), (0.0 : Float))),
    ),
  )
  @tgeo.MeshData::merge(parts)
}

///|
fn Boat::sync_nodes(self : Boat, scene : @t3d.Scene, elapsed : Float) -> Unit {
  let _ = elapsed
  scene.set_position(self.node, @tmath.Vec3::new(self.px, self.py, self.pz))
  scene.set_euler(self.node, (0.0 : Float), self.heading, (0.0 : Float))
  scene.set_euler(self.tilt, self.pitch, (0.0 : Float), self.roll)
}

///|
pub fn Boat::reset_pose(self : Boat) -> Unit {
  self.px = (0.0 : Float)
  self.py = (0.0 : Float)
  self.pz = (4.2 : Float)
  self.vx = (0.0 : Float)
  self.vz = (0.0 : Float)
  self.heading = (0.14 : Float)
  self.angular_velocity = (0.0 : Float)
  self.roll = (0.0 : Float)
  self.pitch = (0.0 : Float)
  self.row_phase_l = (0.0 : Float)
  self.row_phase_r = (0.0 : Float)
  self.prev_sin_l = (0.0 : Float)
  self.prev_sin_r = (0.0 : Float)
  self.wake_timer = (0.0 : Float)
  self.idle_ripple_timer = (0.0 : Float)
}

///|
/// Arcade rowboat integration (thrust, drag, turn authority, rock/shore
/// push-out), bobbing/roll/pitch, oar strokes, wake and ripple disturbances.
pub fn Boat::update(
  self : Boat,
  scene : @t3d.Scene,
  dt : Float,
  elapsed : Float,
  throttle : Float,
  steer : Float,
  ripples : Ripples,
  pond : PondData,
) -> Unit {
  let clamped_dt = @tmath.min_f(dt, (0.05 : Float))
  let fwd = self.forward()
  let right = @tmath.Vec2::new(-fwd.y, fwd.x)

  // 1. Thrust + steering.
  let accel = if throttle >= (0.0 : Float) { (11.8 : Float) } else { (6.4 : Float) }
  self.vx = self.vx + fwd.x * throttle * accel * clamped_dt
  self.vz = self.vz + fwd.y * throttle * accel * clamped_dt

  let speed_mag = self.speed()
  let turn_authority = (2.65 : Float) + @tmath.min_f(speed_mag * (0.14 : Float), (0.65 : Float))
  let target_ang = steer * turn_authority
  self.angular_velocity = @tmath.lerp_f(
    self.angular_velocity,
    target_ang,
    (1.0 : Float) - @tmath.exp(-(7.5 : Float) * clamped_dt),
  )
  self.heading = self.heading + self.angular_velocity * clamped_dt

  // 2. Separate forward / lateral drag.
  let v_fwd = self.vx * fwd.x + self.vz * fwd.y
  let v_lat = self.vx * right.x + self.vz * right.y
  let damped_fwd = v_fwd * @tmath.exp(-(1.72 : Float) * clamped_dt)
  let damped_lat = v_lat * @tmath.exp(-(5.4 : Float) * clamped_dt)
  let clamped_fwd = @tmath.clamp_f(damped_fwd, -(3.4 : Float), (6.9 : Float))
  self.vx = fwd.x * clamped_fwd + right.x * damped_lat
  self.vz = fwd.y * clamped_fwd + right.y * damped_lat

  self.px = self.px + self.vx * clamped_dt
  self.pz = self.pz + self.vz * clamped_dt

  // 2b. Smooth push-out against emergent boulders.
  let boat_radius = (1.18 : Float) * BOAT_SCALE
  for obs in pond.obstacles {
    let (ox, oz, oradius, _oh) = obs
    let dx = self.px - ox
    let dz = self.pz - oz
    let min_dist = boat_radius + oradius * (0.92 : Float)
    let dist_sq = dx * dx + dz * dz
    if dist_sq < min_dist * min_dist && dist_sq > (1.0e-6 : Float) {
      let dist = @tmath.sqrt(dist_sq)
      let nx = dx / dist
      let nz = dz / dist
      let push = min_dist - dist
      self.px = self.px + nx * push
      self.pz = self.pz + nz * push
      let vn = self.vx * nx + self.vz * nz
      if vn < (0.0 : Float) {
        self.vx = self.vx - nx * vn * (1.15 : Float)
        self.vz = self.vz - nz * vn * (1.15 : Float)
      }
    }
  }

  // 3. Shore push-out: stay in navigable depth (-(0.34 : Float)).
  let floor_here = sample_floor_height(self.px, self.pz)
  if floor_here > -(0.34 : Float) {
    let eps = (0.65 : Float)
    let gx = sample_floor_height(self.px + eps, self.pz) -
      sample_floor_height(self.px - eps, self.pz)
    let gz = sample_floor_height(self.px, self.pz + eps) -
      sample_floor_height(self.px, self.pz - eps)
    let g_len = @tmath.sqrt(gx * gx + gz * gz)
    if g_len > (1.0e-4 : Float) {
      let nx = -gx / g_len
      let nz = -gz / g_len
      let penetration = @tmath.min_f((0.6 : Float), (floor_here + (0.34 : Float)) * (1.45 : Float))
      self.px = self.px + nx * penetration
      self.pz = self.pz + nz * penetration
      let vn = self.vx * nx + self.vz * nz
      if vn < (0.0 : Float) {
        self.vx = self.vx - nx * vn * (1.1 : Float)
        self.vz = self.vz - nz * vn * (1.1 : Float)
      }
    }
  }

  // 4. Bobbing, banking, oar strokes.
  let wave_bob = @tmath.sin(self.px * (0.42 : Float) + self.pz * (0.28 : Float) + elapsed * (1.35 : Float)) * (0.024 : Float) +
    @tmath.cos(self.px * (0.31 : Float) - self.pz * (0.49 : Float) + elapsed * (1.05 : Float)) * (0.018 : Float)
  let idle_heave = @tmath.sin(elapsed * (2.15 : Float)) * (0.018 : Float)
  self.py = wave_bob + idle_heave

  let target_roll = @tmath.clamp_f(
    self.angular_velocity * (0.095 : Float) * ((0.4 : Float) + speed_mag * (0.15 : Float)),
    -(0.22 : Float),
    (0.22 : Float),
  ) + @tmath.sin(elapsed * (1.7 : Float) + (0.5 : Float)) * (0.025 : Float)
  let target_pitch = @tmath.clamp_f(throttle * (0.055 : Float) + clamped_fwd * (0.009 : Float), -(0.08 : Float), (0.1 : Float)) +
    @tmath.cos(elapsed * (1.9 : Float)) * (0.018 : Float)
  self.roll = @tmath.lerp_f(self.roll, target_roll, (1.0 : Float) - @tmath.exp(-(8.0 : Float) * clamped_dt))
  self.pitch = @tmath.lerp_f(self.pitch, target_pitch, (1.0 : Float) - @tmath.exp(-(7.0 : Float) * clamped_dt))

  // Differential oar effort: turning left powers the starboard oar.
  let effort_l = @tmath.abs_f(throttle) * (0.85 : Float) +
    @tmath.max_f((0.0 : Float), -steer) * (0.75 : Float) + @tmath.max_f((0.0 : Float), steer) * (0.2 : Float)
  let effort_r = @tmath.abs_f(throttle) * (0.85 : Float) +
    @tmath.max_f((0.0 : Float), steer) * (0.75 : Float) + @tmath.max_f((0.0 : Float), -steer) * (0.2 : Float)

  if effort_l > (0.06 : Float) {
    self.row_phase_l = self.row_phase_l +
      clamped_dt * (5.27 : Float) * ((0.45 : Float) + @tmath.min_f(effort_l, (1.15 : Float)) * (0.85 : Float))
  } else {
    let rest = (self.row_phase_l / (6.283185307179586 : Float)).round() * (6.283185307179586 : Float)
    self.row_phase_l = @tmath.lerp_f(self.row_phase_l, rest, (1.0 : Float) - @tmath.exp(-(4.5 : Float) * clamped_dt))
  }
  if effort_r > (0.06 : Float) {
    self.row_phase_r = self.row_phase_r +
      clamped_dt * (5.27 : Float) * ((0.45 : Float) + @tmath.min_f(effort_r, (1.15 : Float)) * (0.85 : Float))
  } else {
    let rest = (self.row_phase_r / (6.283185307179586 : Float)).round() * (6.283185307179586 : Float)
    self.row_phase_r = @tmath.lerp_f(self.row_phase_r, rest, (1.0 : Float) - @tmath.exp(-(4.5 : Float) * clamped_dt))
  }

  let amp_l = @tmath.clamp_f(effort_l * (1.15 : Float), (0.0 : Float), (1.0 : Float))
  let amp_r = @tmath.clamp_f(effort_r * (1.15 : Float), (0.0 : Float), (1.0 : Float))
  let sin_l = @tmath.sin(self.row_phase_l)
  let cos_l = @tmath.cos(self.row_phase_l)
  let sin_r = @tmath.sin(self.row_phase_r)
  let cos_r = @tmath.cos(self.row_phase_r)

  scene.set_euler(self.oar_l, (0.0 : Float), -(0.18 : Float) + cos_l * (0.56 : Float) * amp_l, (0.24 : Float) - sin_l * (0.26 : Float) * amp_l)
  scene.set_euler(self.oar_r, (0.0 : Float), (0.18 : Float) - cos_r * (0.56 : Float) * amp_r, -(0.24 : Float) + sin_r * (0.26 : Float) * amp_r)
  scene.set_euler(self.rower, -(0.05 : Float) + (cos_l * amp_l + cos_r * amp_r) * (0.5 : Float) * (0.17 : Float), (0.0 : Float), (0.0 : Float))

  // 5. Ripples: oar dips, bow/stern wake, idle rings.
  if amp_l > (0.18 : Float) && self.prev_sin_l > -(0.2 : Float) && sin_l <= -(0.2 : Float) {
    ripples.disturb(
      self.px + right.x * (1.45 : Float) * BOAT_SCALE,
      self.pz + right.y * (1.45 : Float) * BOAT_SCALE,
      -(0.32 : Float) * amp_l,
      (0.34 : Float) * BOAT_SCALE,
    )
  }
  if amp_r > (0.18 : Float) && self.prev_sin_r > -(0.2 : Float) && sin_r <= -(0.2 : Float) {
    ripples.disturb(
      self.px - right.x * (1.45 : Float) * BOAT_SCALE,
      self.pz - right.y * (1.45 : Float) * BOAT_SCALE,
      -(0.32 : Float) * amp_r,
      (0.34 : Float) * BOAT_SCALE,
    )
  }
  self.prev_sin_l = sin_l
  self.prev_sin_r = sin_r

  self.wake_timer = self.wake_timer + clamped_dt
  if speed_mag > (0.3 : Float) && self.wake_timer >= (0.036 : Float) {
    self.wake_timer = (0.0 : Float)
    let norm_speed = @tmath.clamp_f(speed_mag / (6.0 : Float), (0.0 : Float), (1.1 : Float))
    ripples.disturb(
      self.px + fwd.x * (1.54 : Float) * BOAT_SCALE,
      self.pz + fwd.y * (1.54 : Float) * BOAT_SCALE,
      (0.20 : Float) * norm_speed,
      (0.29 : Float) * BOAT_SCALE,
    )
    ripples.disturb(
      self.px - fwd.x * (1.44 : Float) * BOAT_SCALE,
      self.pz - fwd.y * (1.44 : Float) * BOAT_SCALE,
      -(0.17 : Float) * norm_speed,
      (0.34 : Float) * BOAT_SCALE,
    )
  }

  self.idle_ripple_timer = self.idle_ripple_timer + clamped_dt
  if self.idle_ripple_timer >= (1.45 : Float) {
    self.idle_ripple_timer = (0.0 : Float)
    let jx = hash01(elapsed * (37.0 : Float)) - (0.5 : Float)
    let jz = hash01(elapsed * (53.0 : Float) + (7.1 : Float)) - (0.5 : Float)
    ripples.disturb(self.px + jx * (0.35 : Float), self.pz + jz * (0.35 : Float), -(0.10 : Float), (0.38 : Float))
  }

  self.sync_nodes(scene, elapsed)
}

///|
/// Lantern glow ramps with the dusk (reference smoothstep (0.56 : Float) .. (0.90 : Float)).
pub fn Boat::set_dusk_lantern(
  self : Boat,
  renderer : @t3d.Renderer3D,
  theme : Theme,
  day_progress : Float,
) -> Unit raise {
  let dusk = @tmath.smoothstep((0.56 : Float), (0.90 : Float), day_progress)
  let intensity = dusk * theme.boat.lantern_max_emissive
  let base = renderer.material(self.lantern_material)
  match base {
    Some(m) =>
      renderer.update_material(
        self.lantern_material,
        m.with_emissive(
          @tmath.Vec3::new(
            srgb_v3(theme.boat.lantern_emissive).x * intensity,
            srgb_v3(theme.boat.lantern_emissive).y * intensity,
            srgb_v3(theme.boat.lantern_emissive).z * intensity,
          ),
        ),
      )
    None => ()
  }
}