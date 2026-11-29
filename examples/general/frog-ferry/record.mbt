// Promo-video recorder: an autopiloted play session rendered frame by frame.
//
// The example is a test first, so the video is produced from the same headless
// render path the assertions use. `FROG_FERRY_RECORD=<dir>` swaps the single
// verification frame for a scripted run that writes `<dir>/frame_0000.png` …
// (`FROG_FERRY_RECORD_FRAMES=<n>` overrides the default 900 frames = 15 s at
// 60 fps). The frames are then encoded outside the example:
//
//     moon build --target native examples/general/frog-ferry
//     rm -rf /tmp/frog-ferry-frames && mkdir -p /tmp/frog-ferry-frames
//     FROG_FERRY_RECORD=/tmp/frog-ferry-frames \
//       ./_build/native/debug/build/laplaceliu/tycho_vulkan_examples/general/frog-ferry/frog-ferry
//     ffmpeg -framerate 60 -i /tmp/frog-ferry-frames/frame_%04d.png \
//       -c:v libx264 -pix_fmt yuv420p -crf 24 -movflags +faststart \
//       examples/general/frog-ferry/frog-ferry.mp4
//
// Nothing is added to the shared `@exwin` CLI contract: recording is a
// documentation hook owned by this example.

///|
const RECORD_DT : Float = (0.01666667 : Float)

///|
const RECORD_DEFAULT_FRAMES : Int = 900

///|
const PI_F : Float = (3.141592653589793 : Float)

///|
const TAU_F : Float = (6.283185307179586 : Float)

///|
/// How tall the frog tower grows before the pilot starts ferrying.
const PILOT_TARGET_HEIGHT : Int = 5

///|
fn pad4(frame : Int) -> String {
  let mut out = frame.to_string()
  while out.length() < 4 {
    out = "0" + out
  }
  out
}

///|
fn env_text(key : String) -> String {
  match @env.get_env_var(key) {
    Some(v) => v
    None => ""
  }
}

///|
fn env_int(key : String, fallback : Int) -> Int {
  let text = env_text(key)
  let mut n = 0
  let mut digits = 0
  for c in text {
    let d = c.to_int() - 48
    if d >= 0 && d <= 9 && digits < 8 {
      n = n * 10 + d
      digits = digits + 1
    }
  }
  if digits > 0 {
    n
  } else {
    fallback
  }
}

///|
/// Upload the per-frame custom uniforms shared by the verified frame and the
/// recorded frames.
fn upload_frame_uniforms(
  renderer : @t3d.Renderer3D,
  theme : Theme,
  game : Game,
  boat : Boat,
  floor_shader : @t3d.CustomShader,
  water_shader : @t3d.CustomShader,
  elapsed : Float,
) -> Unit raise {
  let sun_dir = game.sun_dir()
  renderer.set_custom_uniforms(floor_shader, floor_uniforms(theme, game, boat, sun_dir, elapsed))
  renderer.set_custom_uniforms(water_shader, water_uniforms(theme, game, boat, sun_dir, elapsed))
  renderer.set_background(lin_rgba(srgb_v3(game.bg_color())))
  renderer.set_fog(
    @t3d.fog_linear(srgb_v3(game.fog_color()), near=theme.fog_near, far=theme.fog_far),
  )
}

///|
/// Autopilot state: `mode` 0 gathers frogs, 1 ferries the tower home.
/// `home_color` is sticky so a new frog hopping on mid-trip cannot make the
/// pilot change its mind and oscillate between home pads.
/// `stuck` / `escape` nudge the hull off a shoal when the pond traps it.
struct Pilot {
  mut mode : Int
  mut home_color : Int
  mut stuck : Float
  mut escape : Float
}

///|
fn Pilot::new() -> Pilot {
  { mode: 0, home_color: -1, stuck: (0.0 : Float), escape: (0.0 : Float) }
}

///|
fn Pilot::carries(stack : FrogStack, color : Int) -> Bool {
  for c in stack.color_stack() {
    if c == color {
      return true
    }
  }
  false
}

///|
fn Pilot::home_of(game : Game, color : Int) -> (Float, Float)? {
  for site in game.homes.sites {
    if site.color == color {
      return Some((site.x, site.z))
    }
  }
  None
}

///|
/// Row like a player: pick up waiting frogs (preferring the colour on top of
/// the tower, which chains the deliveries), then ferry the stack home.
fn Pilot::steer(self : Pilot, game : Game, boat : Boat) -> (Float, Float) {
  let stack = game.manager.stack
  let top_color = match stack.top() {
    Some(f) => f.color
    None => -1
  }
  if self.mode == 0 && stack.height() >= PILOT_TARGET_HEIGHT {
    self.mode = 1
    self.home_color = top_color
  }
  if self.mode == 1 {
    if stack.height() == 0 {
      self.mode = 0
      self.home_color = -1
    } else {
      // The tower is a stack, so only the top frog can be dropped off. The
      // latched home is re-read from the top only once the boat is back at it
      // (or the colour is gone), so a frog hopping on mid-trip cannot send the
      // pilot ping-ponging between two homes.
      let mut latch_d = (1.0e9 : Float)
      match Pilot::home_of(game, self.home_color) {
        Some(p) => {
          let lx = p.0 - boat.px
          let lz = p.1 - boat.pz
          latch_d = @tmath.sqrt(lx * lx + lz * lz)
        }
        None => latch_d = (0.0 : Float)
      }
      if !Pilot::carries(stack, self.home_color) ||
        (latch_d < (3.0 : Float) && top_color >= 0 && top_color != self.home_color) {
        self.home_color = top_color
      }
    }
  }

  let mut target : (Float, Float)? = None
  if self.mode == 1 && self.home_color >= 0 {
    target = Pilot::home_of(game, self.home_color)
  }
  match target {
    Some(_) => ()
    None => {
      self.mode = 0
      let mut best_same : (Float, Float)? = None
      let mut best_any : (Float, Float)? = None
      let mut same_d = (1.0e9 : Float)
      let mut any_d = (1.0e9 : Float)
      for frog in game.manager.frogs {
        let pickable = frog.state == Waiting || frog.state == Spawning
        if pickable && frog.pad_id >= 0 && frog.pad_id < game.manager.pond.pads.length() {
          let pad = game.manager.pond.pads[frog.pad_id]
          let dx = pad.x - boat.px
          let dz = pad.z - boat.pz
          let d = @tmath.sqrt(dx * dx + dz * dz)
          if d < any_d {
            any_d = d
            best_any = Some((pad.x, pad.z))
          }
          if frog.color == top_color && d < same_d {
            same_d = d
            best_same = Some((pad.x, pad.z))
          }
        }
      }
      target = match best_same {
        Some(p) => Some(p)
        None => best_any
      }
    }
  }

  let (tx, tz) = match target {
    Some(p) => p
    None => (boat.px, boat.pz)
  }
  let dx = tx - boat.px
  let dz = tz - boat.pz
  let dist = @tmath.sqrt(dx * dx + dz * dz)
  let mut dir_x = if dist > (1.0e-3 : Float) { dx / dist } else { (0.0 : Float) }
  let mut dir_z = if dist > (1.0e-3 : Float) { dz / dist } else { (0.0 : Float) }
  // While carrying, swing wide around pads that still hold a frog: hopping on
  // mid-trip would hide the frog we are about to deliver under a new one.
  if self.mode == 1 && dist > (1.0e-3 : Float) {
    let hull_x = boat.px + boat.vx * (0.55 : Float)
    let hull_z = boat.pz + boat.vz * (0.55 : Float)
    let mut push_x = (0.0 : Float)
    let mut push_z = (0.0 : Float)
    for frog in game.manager.frogs {
      let pickable = frog.state == Waiting || frog.state == Spawning
      if pickable && frog.pad_id >= 0 && frog.pad_id < game.manager.pond.pads.length() {
        let pad = game.manager.pond.pads[frog.pad_id]
        let px = pad.x - hull_x
        let pz = pad.z - hull_z
        let d = @tmath.sqrt(px * px + pz * pz)
        if d > (0.05 : Float) && d < (6.5 : Float) && px * dir_x + pz * dir_z > (0.0 : Float) {
          let w = ((1.0 : Float) - d / (6.5 : Float)) * (3.2 : Float)
          push_x = push_x - px / d * w
          push_z = push_z - pz / d * w
        }
      }
    }
    let nx = dir_x + push_x
    let nz = dir_z + push_z
    let nlen = @tmath.sqrt(nx * nx + nz * nz)
    if nlen > (1.0e-3 : Float) {
      dir_x = nx / nlen
      dir_z = nz / nlen
    }
  }
  let desired = @tmath.atan2(-dir_x, -dir_z)
  let mut err = desired - boat.heading
  while err > PI_F {
    err = err - TAU_F
  }
  while err < -PI_F {
    err = err + TAU_F
  }
  let align = (1.0 : Float) - (0.5 : Float) * (@tmath.abs_f(err) / PI_F)
  let mut steer = @tmath.clamp_f(err * (1.7 : Float), -(0.8 : Float), (0.8 : Float))
  let mut throttle = if dist < (1.7 : Float) {
    (0.0 : Float)
  } else {
    @tmath.clamp_f(dist * (0.5 : Float), (0.22 : Float), (0.95 : Float)) * align
  }

  if self.escape > (0.0 : Float) {
    self.escape = self.escape - RECORD_DT
    throttle = (0.85 : Float)
    steer = @tmath.clamp_f(err * (2.2 : Float), -(1.0 : Float), (1.0 : Float))
  } else if throttle > (0.2 : Float) && boat.speed() < (0.12 : Float) {
    self.stuck = self.stuck + RECORD_DT
    if self.stuck > (1.1 : Float) {
      self.stuck = (0.0 : Float)
      self.escape = (0.9 : Float)
    }
  } else {
    self.stuck = (0.0 : Float)
  }
  (throttle, steer)
}

///|
/// Render `frames` autopiloted frames of the pond into `dir` as PNGs. Every
/// frame goes through the same 3D pass + 2D HUD composite as the verified
/// screenshot, so the video shows exactly what the example asserts on.
pub fn record_sequence(
  dir : String,
  frames : Int,
  dev : @tycho.Device,
  renderer : @t3d.Renderer3D,
  g2d : @g2d.Renderer2D,
  scene : @t3d.Scene,
  theme : Theme,
  game : Game,
  boat : Boat,
  pond : PondData,
  ripples : Ripples,
  pads : PadField,
  wildlife : Wildlife,
  camera : CameraRig,
  floor_shader : @t3d.CustomShader,
  water_shader : @t3d.CustomShader,
  width : Int,
  height : Int,
) -> Unit raise {
  let dt = RECORD_DT
  let rt = dev.create_render_target(width, height, @tycho.TextureFormat::RGBA8Srgb)
  boat.reset_pose()
  let _ = game.start_run(GameMode::Day)
  // Golden hour: warm water, long shadows, the lantern starting to glow.
  game.day_elapsed = (0.34 : Float) * (180.0 : Float)
  game.day_progress = (0.34 : Float)
  game.manager.reset_for_new_run(renderer, scene, boat, ripples)
  camera.snap_to(scene, boat.position())
  camera.zoom(-(7.0 : Float))
  let pilot = Pilot::new()
  let fw = fi(width)
  let fh = fi(height)
  for frame = 0; frame < frames; frame = frame + 1 {
    let elapsed = fi(frame) * dt
    let (throttle, steer) = pilot.steer(game, boat)
    boat.update(scene, dt, elapsed, throttle, steer, ripples, pond)
    ripples.update(dt)
    pads.update(scene, elapsed, boat)
    wildlife.update(scene, elapsed, game.day_progress)
    camera.update(scene, dt, boat.position(), boat.vx, boat.vz)
    game.update(
      renderer,
      scene,
      dt,
      elapsed,
      boat,
      camera.position(scene),
      boat.stack_anchor,
    )
    upload_frame_uniforms(renderer, theme, game, boat, floor_shader, water_shader, elapsed)
    try {
      boat.set_dusk_lantern(renderer, theme, game.day_progress)
    } catch {
      _ => ()
    }
    renderer.render_offscreen(rt, scene, camera.cam)
    let hud = build_hud(game, theme, fw, fh)
    g2d.render_offscreen(
      rt,
      hud,
      clear_color=@g2d.Color::transparent(),
      load_op=@tycho.LoadOp::Load,
    )
    let px = rt.readback()
    let _ = @shader.save_png(dir + "/frame_" + pad4(frame) + ".png", width, height, px)
    if frame % 60 == 0 {
      println(
        "[general/frog-ferry] record frame=\{frame} mode=\{pilot.mode} stack=\{game.manager.stack.height()} ferried=\{game.frogs_ferried} score=\{game.score}",
      )
    }
  }
  rt.destroy()
  println(
    "[general/frog-ferry] record done frames=\{frames} ferried=\{game.frogs_ferried} score=\{game.score} chain=\{game.best_chain}",
  )
}

///|
/// `FROG_FERRY_RECORD` directory, or "" when the example should verify instead.
pub fn record_dir() -> String {
  env_text("FROG_FERRY_RECORD")
}

///|
pub fn record_frames() -> Int {
  env_int("FROG_FERRY_RECORD_FRAMES", RECORD_DEFAULT_FRAMES)
}
