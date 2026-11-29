// 3d/custom-shader — verifies the ShaderMaterial-style custom pipeline path:
// a user SPIR-V pair registered with `create_custom_shader`, driven by
// `MaterialDesc::custom`, shares the HDR pass with PBR nodes, reads the
// FrameUBO + object records, and takes its colour from the user uniform block.

///|
fn main {
  try {
    let opts = @exwin.Options::parse("3d/custom-shader")
    let dev = @tycho.Device::new_desc(
      @tycho.DeviceDesc::new("3d/custom-shader", validation=true, headless=true),
    )
    let renderer = @t3d.Renderer3D::new(dev)
    let scene = @t3d.Scene::new()

    // Flat HDR colour from the user UBO (binding 2, one vec4).
    let (vert_spv, frag_spv) = @t3d.custom_flat_shader_spv()
    let shader = renderer.create_custom_shader(vert_spv, frag_spv, 4)
    renderer.set_custom_uniforms(
      shader,
      [(2.0 : Float), 0.5, 0.25, 1.0],
    )
    let custom_node = renderer.add(
      scene,
      @tgeo.box(width=1.6, height=1.6, depth=1.6),
      @t3d.MaterialDesc::custom(shader),
    )
    scene.set_position(custom_node, @tmath.Vec3::new(-1.0, 0.0, 0.0))

    // A PBR neighbour proves both paths coexist in one frame.
    let pbr_node = renderer.add(
      scene,
      @tgeo.sphere(radius=0.8, width_segments=24, height_segments=16),
      @t3d.MaterialDesc::standard(@t3d.hex(0x3366FF), roughness=0.4),
    )
    scene.set_position(pbr_node, @tmath.Vec3::new(1.2, 0.0, 0.0))

    let _sun = scene.add_directional_light(
      direction=@tmath.Vec3::new(-0.4, -1.0, -0.3),
      intensity=3.0,
    )
    let _ambient = scene.add_ambient_light(intensity=0.3)
    renderer.set_procedural_environment(
      @tmath.Vec3::new(0.4, 1.0, 0.3).normalize(),
      size=64,
      samples=32,
    )

    let cam = scene.add_camera(
      @t3d.Camera::perspective_deg(50.0, 800.0 / 600.0, near=0.1),
    )
    scene.set_position(cam.node(), @tmath.Vec3::new(0.0, 1.2, 5.0))
    scene.look_at(cam.node(), @tmath.Vec3::zero())

    let rt = dev.create_render_target(800, 600, @tycho.TextureFormat::RGBA8Srgb)
    renderer.render_offscreen(rt, scene, cam)
    let px = rt.readback()
    opts.capture(800, 600, px)

    // The custom box occupies the left half: find warm pixels (r > g > b)
    // there, and confirm the blue PBR sphere owns the right half.
    let mut warm = 0
    let mut blue = 0
    for y = 0; y < 600; y = y + 1 {
      for x = 0; x < 800; x = x + 1 {
        let i = (y * 800 + x) * 4
        let r = px[i].to_int()
        let g = px[i + 1].to_int()
        let b = px[i + 2].to_int()
        if x < 400 && r > 100 && r > g + 20 && g > b {
          warm = warm + 1
        }
        if x >= 400 && b > 80 && b > r + 20 {
          blue = blue + 1
        }
      }
    }
    let stats = renderer.stats()
    let errs = dev.validation_errors()
    println(
      "[3d/custom-shader] \{stats.summary()} warm=\{warm} blue=\{blue} shaders=\{renderer.custom_shader_count()}",
    )
    if errs == 0 && warm > 5000 && blue > 2000 && renderer.custom_shader_count() == 1 {
      println("[3d/custom-shader] OK — custom pipeline shares the HDR pass with PBR")
    } else {
      println(
        "[3d/custom-shader] FAIL — errs=\{errs} warm=\{warm} blue=\{blue}",
      )
    }
    rt.destroy()
    renderer.destroy()
    dev.destroy()
  } catch {
    err => println("[3d/custom-shader] FAIL — \{err}")
  }
}