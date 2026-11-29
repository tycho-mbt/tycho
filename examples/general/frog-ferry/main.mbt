// general/frog-ferry — a native port of the Frog Ferry pond game on tycho_3d.
//
// Headless by default: simulates the pond, runs the gameplay state machine and
// verifies the frame (water, floor, boat, frog tower) before writing the
// screenshot. `--window` opens the interactive game (WASD / arrows to row,
// Space to croak, wheel to zoom).

///|
/// A generous local bound so the custom-shader world meshes are never culled.
fn scene_aabb() -> @tmath.Aabb3 {
  @tmath.Aabb3::new(
    @tmath.Vec3::new(-HALF_WORLD, (-8.0 : Float), -HALF_WORLD),
    @tmath.Vec3::new(HALF_WORLD, (8.0 : Float), HALF_WORLD),
  )
}

///|
fn water_uniforms(
  theme : Theme,
  game : Game,
  boat : Boat,
  sun_dir : @tmath.Vec3,
  time : Float,
) -> FixedArray[Float] {
  let out = FixedArray::make(19 * 4, (0.0 : Float))
  let dusk = game.dusk_factor()
  let golden = game.golden_factor()
  let boat_speed = boat.speed()
  let fwd = boat.forward()

  out[0] = time
  out[1] = dusk
  out[2] = golden
  out[3] = boat_speed

  out[4] = boat.px
  out[5] = boat.pz
  out[6] = fwd.x
  out[7] = fwd.y

  out[8] = sun_dir.x
  out[9] = sun_dir.y
  out[10] = sun_dir.z
  out[11] = game.caustics_intensity()

  let w = theme.water
  let shallow = srgb_v3(w.shallow_day)
  let mid = srgb_v3(w.mid_day)
  let deep = srgb_v3(w.deep_day)
  let shallow_k = srgb_v3(w.shallow_dusk)
  let mid_k = srgb_v3(w.mid_dusk)
  let deep_k = srgb_v3(w.deep_dusk)
  for i = 0; i < 3; i = i + 1 {
    out[12 + i] = [shallow.x, shallow.y, shallow.z][i]
    out[16 + i] = [mid.x, mid.y, mid.z][i]
    out[20 + i] = [deep.x, deep.y, deep.z][i]
    out[24 + i] = [shallow_k.x, shallow_k.y, shallow_k.z][i]
    out[28 + i] = [mid_k.x, mid_k.y, mid_k.z][i]
    out[32 + i] = [deep_k.x, deep_k.y, deep_k.z][i]
  }
  out[15] = (1.0 : Float)
  out[19] = (1.0 : Float)
  out[23] = (1.0 : Float)
  out[27] = (1.0 : Float)
  out[31] = (1.0 : Float)
  out[35] = (1.0 : Float)

  let sky = game.sky_reflect()
  out[36] = sky.x
  out[37] = sky.y
  out[38] = sky.z
  out[39] = game.glint_intensity() * (0.25 : Float)

  let foam = theme.foam.color
  out[40] = foam.x
  out[41] = foam.y
  out[42] = foam.z
  out[43] = theme.foam.alpha_max

  let wake = theme.wake.ripple_color
  out[44] = wake.x
  out[45] = wake.y
  out[46] = wake.z
  out[47] = theme.wake.ring_strength

  let pad_tint = theme.water_pad_tint
  out[48] = pad_tint.x
  out[49] = pad_tint.y
  out[50] = pad_tint.z
  out[51] = theme.water_pad_strength

  let boat_tint = theme.water_boat_tint
  out[52] = boat_tint.x
  out[53] = boat_tint.y
  out[54] = boat_tint.z
  out[55] = theme.water_boat_strength

  out[56] = theme.foam.pad_contact_color.x
  out[57] = theme.foam.pad_contact_color.y
  out[58] = theme.foam.pad_contact_color.z
  out[59] = theme.foam.pad_contact_strength

  out[60] = w.mid_depth_range.0
  out[61] = w.mid_depth_range.1
  out[62] = w.deep_depth_range.0
  out[63] = w.deep_depth_range.1

  out[64] = w.shallow_alpha
  out[65] = w.deep_alpha
  out[66] = w.alpha_decay
  out[67] = w.shallow_clear_min

  out[68] = w.wave_glow_strength
  out[69] = w.fresnel_day
  out[70] = w.fresnel_dusk_add
  out[71] = w.upper_sheen_strength

  out[72] = w.upper_sheen_golden.x
  out[73] = w.upper_sheen_golden.y
  out[74] = w.upper_sheen_golden.z
  out[75] = w.upper_sheen_max_mix
  out
}

///|
fn floor_uniforms(
  theme : Theme,
  game : Game,
  boat : Boat,
  sun_dir : @tmath.Vec3,
  time : Float,
) -> FixedArray[Float] {
  let out = FixedArray::make(11 * 4, (0.0 : Float))
  let p = game.day_progress
  out[0] = time
  out[1] = game.caustics_intensity()
  out[2] = p
  out[3] = (0.0 : Float)

  out[4] = sun_dir.x
  out[5] = sun_dir.y
  out[6] = sun_dir.z
  out[7] = (0.0 : Float)

  let sun = srgb_v3(game.sun_color())
  out[8] = sun.x
  out[9] = sun.y
  out[10] = sun.z
  out[11] = game.sun_intensity()

  let hemi_sky = srgb_v3(game.hemi_sky())
  out[12] = hemi_sky.x
  out[13] = hemi_sky.y
  out[14] = hemi_sky.z
  out[15] = game.hemi_intensity()

  let hemi_ground = srgb_v3(game.hemi_ground())
  out[16] = hemi_ground.x
  out[17] = hemi_ground.y
  out[18] = hemi_ground.z
  out[19] = (0.0 : Float)

  let fwd = boat.forward()
  out[20] = boat.px
  out[21] = boat.pz
  out[22] = fwd.x
  out[23] = fwd.y

  out[24] = theme.caustics.scale1
  out[25] = theme.caustics.scale2
  out[26] = theme.caustics.warp_strength
  out[27] = theme.caustics.filament_width

  out[28] = theme.caustics.soft_glow_strength
  out[29] = theme.caustics.patch_min
  out[30] = theme.caustics.deep_fade_rate
  out[31] = theme.caustics.floor_strength

  out[32] = (0.55 : Float)
  out[33] = (0.86 : Float)
  out[34] = (0.88 : Float)
  out[35] = (0.0 : Float)

  out[36] = theme.fog_near
  out[37] = theme.fog_far
  out[38] = (1.0 : Float)
  out[39] = (0.0 : Float)

  let fog = srgb_v3(game.fog_color())
  out[40] = fog.x
  out[41] = fog.y
  out[42] = fog.z
  out[43] = (0.0 : Float)
  out
}

///|
fn pixel_stats(px : FixedArray[Byte]) -> (Int, Int, Int, Int) {
  let mut lit = 0
  let mut teal = 0
  let mut warm = 0
  let mut green = 0
  let n = px.length()
  let mut i = 0
  while i + 3 < n {
    let r = px[i].to_int()
    let g = px[i + 1].to_int()
    let b = px[i + 2].to_int()
    if r + g + b > 30 {
      lit = lit + 1
    }
    if g > 90 && b > 80 && g > r + 25 {
      teal = teal + 1
    }
    if r > 90 && r > g + 20 && g > b {
      warm = warm + 1
    }
    if g > 90 && g > r + 15 && g > b + 15 {
      green = green + 1
    }
    i = i + 4
  }
  (lit, teal, warm, green)
}

///|
/// Drives the real gameplay state machine: park the boat on a waiting frog's
/// pad (pickup -> spring tower), then on the matching-colour home (delivery ->
/// chain score). Returns (stack height reached, frogs ferried, score).
fn verify_gameplay(
  renderer : @t3d.Renderer3D,
  scene : @t3d.Scene,
  game : Game,
  boat : Boat,
  pond : PondData,
  ripples : Ripples,
  camera : CameraRig,
) -> (Int, Int, Int) raise {
  let dt = (1.0 : Float) / (60.0 : Float)
  let mut elapsed = (10.0 : Float)
  game.start_run(GameMode::Day)
  game.manager.reset_for_new_run(renderer, scene, boat, ripples)
  if game.manager.frogs.length() == 0 {
    return (0, 0, 0)
  }
  let target = game.manager.frogs[0]
  if target.pad_id < 0 || target.pad_id >= pond.pads.length() {
    return (0, 0, 0)
  }
  let pad = pond.pads[target.pad_id]
  boat.px = pad.x
  boat.pz = pad.z
  let mut i = 0
  while i < 90 {
    elapsed = elapsed + dt
    boat.update(scene, dt, elapsed, (0.0 : Float), (0.0 : Float), ripples, pond)
    game.update(
      renderer,
      scene,
      dt,
      elapsed,
      boat,
      camera.position(scene),
      boat.stack_anchor,
    )
    i = i + 1
  }
  let picked = game.manager.stack.height()
  let color = match game.manager.stack.top() {
    Some(f) => f.color
    None => -1
  }
  if color >= 0 && color < game.homes.sites.length() {
    let site = game.homes.sites[color]
    boat.px = site.x
    boat.pz = site.z
    let mut j = 0
    while j < 120 {
      elapsed = elapsed + dt
      boat.update(scene, dt, elapsed, (0.0 : Float), (0.0 : Float), ripples, pond)
      game.update(
        renderer,
        scene,
        dt,
        elapsed,
        boat,
        camera.position(scene),
        boat.stack_anchor,
      )
      j = j + 1
    }
  }
  (picked, game.frogs_ferried, game.score)
}

///|
fn main {
  try {
    let opts = @exwin.Options::parse("general/frog-ferry")
    let show_window = opts.window
    let dev = @tycho.Device::new_desc(
      @tycho.DeviceDesc::new("general/frog-ferry", validation=true, headless=!show_window),
    )
    let renderer = @t3d.Renderer3D::new(dev)
    let g2d = @g2d.Renderer2D::new(dev)
    let scene = @t3d.Scene::new()
    let theme = lagoon_theme()
    let pond = PondData::generate()

    // --- World data: pond map + floor albedo ---
    let pond_map = dev.create_texture_format(
      POND_MAP_SIZE,
      POND_MAP_SIZE,
      @tycho.TextureFormat::RGBA16F,
      build_pond_map_bytes(pond),
    )
    let albedo = dev.create_texture_format(
      512,
      512,
      @tycho.TextureFormat::RGBA8Srgb,
      build_floor_albedo(theme, 512),
    )
    let ripples = Ripples::new(dev)

    // --- Custom shaders: floor (lit + caustics) and water (transparent) ---
    let floor_shader = renderer.create_custom_shader(
      spv_floor_vert,
      spv_floor_frag,
      44,
      texture_slots=2,
    )
    renderer.set_custom_texture(floor_shader, 0, Some(albedo))
    renderer.set_custom_texture(floor_shader, 1, Some(pond_map))

    let water_shader = renderer.create_custom_shader(
      spv_water_vert,
      spv_water_frag,
      76,
      texture_slots=2,
      blend=true,
      depth_write=false,
      cull_mode=@tycho.CullMode::None,
    )
    renderer.set_custom_texture(water_shader, 0, Some(pond_map))
    renderer.set_custom_texture(water_shader, 1, Some(ripples.texture))

    // --- Floor ---
    let floor_mesh = renderer.upload_mesh(build_floor_mesh(152))
    let floor_mat = renderer.create_material(@t3d.MaterialDesc::custom(floor_shader))
    let floor_node = renderer.create_mesh_node(
      scene,
      floor_mesh,
      floor_mat,
      transform=@tmath.Transform::identity(),
      name="PondFloor",
    )
    scene.set_local_bounds(floor_node, Some(scene_aabb()))

    // --- Water surface ---
    let water_mesh_data = @tgeo.plane(
      width=WORLD_SIZE,
      height=WORLD_SIZE,
      width_segments=140,
      height_segments=140,
    ).transformed(
      @tmath.Affine3::from_quat(
        @tmath.Quat::from_axis_angle(
          @tmath.Vec3::new((1.0 : Float), (0.0 : Float), (0.0 : Float)),
          -(1.5707963267948966 : Float),
        ),
      ),
    )
    let water_mesh = renderer.upload_mesh(water_mesh_data)
    let water_mat = renderer.create_material(@t3d.MaterialDesc::custom(water_shader))
    let water_node = renderer.create_mesh_node(
      scene,
      water_mesh,
      water_mat,
      transform=@tmath.Transform::identity(),
      name="PondWater",
    )
    scene.set_local_bounds(water_node, Some(scene_aabb()))

    // --- Boat, camera, gameplay ---
    let boat = Boat::spawn(renderer, scene, theme)
    let aspect = fi(opts.width) / fi(opts.height)
    let camera = CameraRig::new(scene, aspect)
    camera.snap_to(scene, boat.position())

    let pads = PadField::new(renderer, scene, pond, theme)
    let props = Props::new(renderer, scene, pond, theme)
    let wildlife = Wildlife::new(renderer, scene, theme)

    let game = Game::new(renderer, scene, pond, boat, ripples, theme)
    game.manager.reset_for_new_run(renderer, scene, boat, ripples)

    renderer.set_procedural_environment(
      @tmath.Vec3::new((0.3 : Float), (1.0 : Float), -(0.6 : Float)).normalize(),
      size=64,
      samples=32,
    )
    renderer.set_background(lin_rgba(srgb_v3(theme.morning.bg)))
    renderer.set_fog(@t3d.fog_linear(srgb_v3(theme.morning.fog), near=theme.fog_near, far=theme.fog_far))

    let input = Input::new()
    let clock = @t3d.Clock::new()

    // Upload the custom uniform blocks for the current frame.
    let frame_upload = fn(elapsed : Float) -> Unit raise {
      upload_frame_uniforms(renderer, theme, game, boat, floor_shader, water_shader, elapsed)
    }

    let promo_dir = record_dir()
    if promo_dir != "" {
      // Documentation hook: autopiloted frames for the README video.
      record_sequence(
        promo_dir,
        record_frames(),
        dev,
        renderer,
        g2d,
        scene,
        theme,
        game,
        boat,
        pond,
        ripples,
        pads,
        wildlife,
        camera,
        floor_shader,
        water_shader,
        opts.width,
        opts.height,
      )
    } else if !show_window {
      // Deterministic verification run: row forward while turning, stack a
      // few frogs, then render a representative frame.
      let _ = game.start_run(GameMode::Day)
      game.day_progress = (0.18 : Float)
      game.day_elapsed = (0.18 : Float) * (180.0 : Float)
      try {
        boat.set_dusk_lantern(renderer, theme, game.day_progress)
      } catch {
        _ => ()
      }
      camera.snap_to(scene, boat.position())
      ripples.disturb(boat.px, boat.pz, -(0.18 : Float), (0.48 : Float))

      // Seed a photogenic frog tower so the verification frame always shows it.
      let hat_colors = [0, 1, 2, 3, 0]
      for c in hat_colors {
        let frog = Frog::new(renderer, scene, game.manager.assets, c, game.manager.group)
        game.manager.stack.push(scene, frog, boat.stack_anchor)
      }

      let dt = (1.0 : Float) / (60.0 : Float)
      let mut frame = 0
      while frame < 120 {
        frame = frame + 1
        let elapsed = fi(frame) * dt
        // Scripted rowing: throttle up with a gentle S-curve so the wake,
        // oars and spring tower all animate.
        let throttle = (0.85 : Float)
        let steer = @tmath.sin(elapsed * (0.8 : Float)) * (0.55 : Float)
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
        frame_upload(elapsed)
        try {
          boat.set_dusk_lantern(renderer, theme, game.day_progress)
        } catch {
          _ => ()
        }
      }

      let rt = dev.create_render_target(
        opts.width,
        opts.height,
        @tycho.TextureFormat::RGBA8Srgb,
      )
      renderer.render_offscreen(rt, scene, camera.cam)
      let px = rt.readback()
      let (lit, teal, warm, green) = pixel_stats(px)
      // Composite the 2D HUD over the 3D frame without clearing it.
      let hud = build_hud(
        game,
        theme,
        Float::from_int(opts.width.to_int()),
        Float::from_int(opts.height.to_int()),
      )
      g2d.render_offscreen(
        rt,
        hud,
        clear_color=@g2d.Color::transparent(),
        load_op=@tycho.LoadOp::Load,
      )
      let mixed = rt.readback()
      let mut hud_diff = 0
      let mut k = 0
      while k + 3 < px.length() {
        let d = (px[k].to_int() - mixed[k].to_int()).abs() +
          (px[k + 1].to_int() - mixed[k + 1].to_int()).abs() +
          (px[k + 2].to_int() - mixed[k + 2].to_int()).abs()
        if d > 24 {
          hud_diff = hud_diff + 1
        }
        k = k + 4
      }
      opts.capture(opts.width.to_int(), opts.height.to_int(), mixed)
      let errs = dev.validation_errors()
      println(
        "[general/frog-ferry] \{renderer.stats().summary()} lit=\{lit} teal=\{teal} warm=\{warm} green=\{green} hud=\{hud_diff} stack=\{game.manager.stack.height()} ferried=\{game.frogs_ferried} score=\{game.score} errs=\{errs}",
      )
      rt.destroy()

      // --- End-to-end gameplay proof: row onto a pad to pick a frog up, then
      // carry it to the matching home and score a delivery chain. ---
      let (picked, ferried, score) = verify_gameplay(
        renderer,
        scene,
        game,
        boat,
        pond,
        ripples,
        camera,
      )
      println(
        "[general/frog-ferry] gameplay picked=\{picked} ferried=\{ferried} score=\{score}",
      )
      let errs2 = dev.validation_errors()
      if errs == 0 && errs2 == 0 && teal > 8000 && warm > 300 && green > 200 &&
        hud_diff > 1000 && picked >= 1 && ferried >= 1 && score > 0 {
        println("[general/frog-ferry] OK — pond, water, boat, tower, HUD + pickup/delivery loop")
      } else {
        println(
          "[general/frog-ferry] FAIL — errs=\{errs}/\{errs2} teal=\{teal} warm=\{warm} green=\{green} hud=\{hud_diff} picked=\{picked} ferried=\{ferried} score=\{score}",
        )
      }
    } else {
      let sc = @exwin_rhi.open(dev, opts)
      input.enabled = true
      camera.snap_to(scene, boat.position())
      while true {
        let (events, stop) = @exwin_rhi.poll(sc)
        if stop {
          break
        }
        let mut click = false
        for ev in events {
          input.handle(ev)
          match ev {
            @tycho.Event::MouseDown(@tycho.MouseButton::Left, _, _) => click = true
            _ => ()
          }
        }
        let dt = clock.tick(Float::from_double(@tycho.Swapchain::time()))
        let elapsed = clock.elapsed()
        let (w, h) = sc.framebuffer_size()
        camera.resize(scene, fi(w), fi(h))

        let croak = input.take_croak()
        if game.state != GameState::Playing {
          if croak || click {
            game.start_run(GameMode::Day)
            game.manager.reset_for_new_run(renderer, scene, boat, ripples)
            camera.snap_to(scene, boat.position())
          }
        } else if croak {
          ripples.disturb(boat.px, boat.pz, -(0.3 : Float), (0.6 : Float))
          game.manager.croak_all()
        }

        let (throttle, steer) = if game.state == GameState::Playing {
          input.sample()
        } else {
          ((0.0 : Float), (0.0 : Float))
        }
        boat.update(scene, dt, elapsed, throttle, steer, ripples, pond)
        ripples.update(dt)
        pads.update(scene, elapsed, boat)
        wildlife.update(scene, elapsed, game.day_progress)
        let wheel = input.take_wheel()
        if wheel != (0.0 : Float) {
          camera.zoom(wheel * (0.012 : Float))
        }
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
        frame_upload(elapsed)
        try {
          boat.set_dusk_lantern(renderer, theme, game.day_progress)
        } catch {
          _ => ()
        }
        let cmd = sc.begin_frame_commands()
        renderer.render_swapchain_into(cmd, sc, scene, camera.cam)
        let hud = build_hud(game, theme, fi(w), fi(h))
        g2d.render_swapchain_pass(
          cmd,
          sc,
          hud,
          clear_color=@g2d.Color::transparent(),
        )
        sc.end_frame(cmd)
      }
      sc.destroy()
    }

    let errs = dev.validation_errors()
    renderer.destroy()
    g2d.destroy()
    ripples.destroy()
    pond_map.destroy()
    albedo.destroy()
    let leaks = dev.allocator_used_bytes()
    dev.destroy()
    if errs != 0 {
      println("[general/frog-ferry] validation errors: \{errs}")
    }
    if leaks != (0 : UInt64) {
      println("[general/frog-ferry] LEAK — \{leaks} bytes after destroy")
    }
  } catch {
    err => println("[general/frog-ferry] FAIL — \{err}")
  }
}