// Diorama follow camera — ported from the reference `src/core/CameraRig.ts`:
// 35° FOV, 52° downward pitch, (14.5 : Float) .. 26 units of zoom, smooth exponential
// follow with a gentle velocity look-ahead.

///|
pub struct CameraRig {
  cam : @t3d.CameraId
  mut tx : Float
  mut tz : Float
  mut look_x : Float
  mut look_z : Float
  mut cur_dist : Float
  mut target_dist : Float
}

///|
const PITCH : Float = (0.9075712110370514 : Float)

///|
const MIN_DIST : Float = (14.5 : Float)

///|
const MAX_DIST : Float = (26.0 : Float)

///|
pub fn CameraRig::new(scene : @t3d.Scene, aspect : Float) -> CameraRig {
  let cam = scene.add_camera(
    @t3d.Camera::perspective_deg((35.0 : Float), aspect, near=(0.5 : Float), far=(240.0 : Float)),
  )
  let rig : CameraRig = {
    cam,
    tx: (0.0 : Float),
    tz: (0.0 : Float),
    look_x: (0.0 : Float),
    look_z: (0.0 : Float),
    cur_dist: MAX_DIST,
    target_dist: MAX_DIST,
  }
  rig
}

///|
fn offset_of(dist : Float) -> @tmath.Vec3 {
  @tmath.Vec3::new((0.0 : Float), @tmath.sin(PITCH) * dist, @tmath.cos(PITCH) * dist)
}

///|
pub fn CameraRig::node(self : CameraRig) -> @t3d.NodeId {
  self.cam.node()
}

///|
pub fn CameraRig::snap_to(
  self : CameraRig,
  scene : @t3d.Scene,
  focus : @tmath.Vec3,
) -> Unit {
  self.tx = focus.x
  self.tz = focus.z
  self.look_x = (0.0 : Float)
  self.look_z = (0.0 : Float)
  self.cur_dist = self.target_dist
  let target = @tmath.Vec3::new(self.tx, (0.25 : Float), self.tz)
  scene.set_position(self.cam.node(), target + offset_of(self.cur_dist))
  scene.look_at(self.cam.node(), target)
}

///|
pub fn CameraRig::zoom(self : CameraRig, delta : Float) -> Unit {
  self.target_dist = @tmath.clamp_f(self.target_dist + delta, MIN_DIST, MAX_DIST)
}

///|
pub fn CameraRig::update(
  self : CameraRig,
  scene : @t3d.Scene,
  dt : Float,
  focus : @tmath.Vec3,
  vx : Float,
  vz : Float,
) -> Unit {
  let clamped_dt = @tmath.min_f(dt, (0.05 : Float))
  let zoom_lerp = (1.0 : Float) - @tmath.exp(-(8.0 : Float) * clamped_dt)
  if @tmath.abs_f(self.cur_dist - self.target_dist) > (0.002 : Float) {
    self.cur_dist = @tmath.lerp_f(self.cur_dist, self.target_dist, zoom_lerp)
  }

  let desired_look_x = @tmath.clamp_f(vx * (0.36 : Float), -(2.5 : Float), (2.5 : Float))
  let desired_look_z = @tmath.clamp_f(vz * (0.36 : Float), -(2.5 : Float), (2.5 : Float))
  let look_lerp = (1.0 : Float) - @tmath.exp(-(2.8 : Float) * clamped_dt)
  self.look_x = @tmath.lerp_f(self.look_x, desired_look_x, look_lerp)
  self.look_z = @tmath.lerp_f(self.look_z, desired_look_z, look_lerp)

  let follow_lerp = (1.0 : Float) - @tmath.exp(-(4.6 : Float) * clamped_dt)
  self.tx = @tmath.lerp_f(self.tx, focus.x + self.look_x, follow_lerp)
  self.tz = @tmath.lerp_f(self.tz, focus.z + self.look_z, follow_lerp)

  let target = @tmath.Vec3::new(self.tx, (0.25 : Float), self.tz)
  scene.set_position(self.cam.node(), target + offset_of(self.cur_dist))
  scene.look_at(self.cam.node(), target)
}

///|
pub fn CameraRig::resize(
  self : CameraRig,
  scene : @t3d.Scene,
  width : Float,
  height : Float,
) -> Unit {
  let aspect = width / @tmath.max_f((1.0 : Float), height)
  match scene.camera(self.cam) {
    Some(c) => scene.set_camera(self.cam, c.with_aspect(aspect))
    None => ()
  }
}

///|
pub fn CameraRig::position(self : CameraRig, scene : @t3d.Scene) -> @tmath.Vec3 {
  scene.position(self.cam.node())
}