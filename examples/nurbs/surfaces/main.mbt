// nurbs/surfaces — a rendered NURBS CAD gallery.
//
// Four surfaces are built with the math-only tycho_nurbs kernel (extrude,
// revolve, sweep, loft), tessellated through the tycho_nurbs_mesh adapter into
// MeshData, and rendered with tycho_3d: PBR materials, a sun + ambient light, a
// procedural environment, a ground plane, a wireframe overlay showing the
// tessellation, and an interactive OrbitCamera. Headless by default (render +
// readback + pixel/picking assertions + screenshot); `--window` opens the
// interactive orbit view.

///|
fn kv(knots : FixedArray[Double]) -> @nurbs.KnotVector {
  match @nurbs.KnotVector::new(knots) {
    Some(k) => k
    None => panic()
  }
}

///|
fn curve3(
  degree : Int,
  knots : FixedArray[Double],
  pts : FixedArray[@f64.DVec3],
) -> @nurbs.NurbsCurve3 {
  match @nurbs.NurbsCurve3::from_points(degree, kv(knots), pts) {
    Some(c) => c
    None => panic()
  }
}

///|
fn line3(a : @f64.DVec3, b : @f64.DVec3) -> @nurbs.NurbsCurve3 {
  curve3(1, [0.0, 0.0, 1.0, 1.0], [a, b])
}

///|
/// Full circle as a rational quadratic NURBS curve (9 control points, 4 arcs).
fn circle3(radius : Double) -> @nurbs.NurbsCurve3 {
  let k = kv([0.0, 0.0, 0.0, 0.25, 0.25, 0.5, 0.5, 0.75, 0.75, 1.0, 1.0, 1.0])
  let r = radius
  let w = 0.7071067811865476
  let pts : FixedArray[@f64.DVec3] = [
    @f64.DVec3::new(r, 0.0, 0.0),
    @f64.DVec3::new(r, r, 0.0),
    @f64.DVec3::new(0.0, r, 0.0),
    @f64.DVec3::new(-r, r, 0.0),
    @f64.DVec3::new(-r, 0.0, 0.0),
    @f64.DVec3::new(-r, -r, 0.0),
    @f64.DVec3::new(0.0, -r, 0.0),
    @f64.DVec3::new(r, -r, 0.0),
    @f64.DVec3::new(r, 0.0, 0.0),
  ]
  let weights : FixedArray[Double] = [1.0, w, 1.0, w, 1.0, w, 1.0, w, 1.0]
  match @nurbs.NurbsCurve3::from_points_weights(2, k, pts, weights) {
    Some(c) => c
    None => panic()
  }
}

///|
/// Upload a tessellated NURBS surface as a standing PBR node (local +Z -> world
/// +Y) and return its scene node.
fn add_surface(
  renderer : @t3d.Renderer3D,
  scene : @t3d.Scene,
  mesh : @tgeo.MeshData,
  r : Float,
  g : Float,
  b : Float,
  metallic : Float,
  roughness : Float,
  x : Float,
  name : String,
) -> @t3d.NodeId raise {
  let mat = renderer.create_material(
    @t3d.MaterialDesc::pbr(@t3d.srgb(r, g, b), metallic=metallic, roughness=roughness),
  )
  let handle = renderer.upload_mesh(mesh)
  let node = scene.create_node(
    transform=@tmath.Transform::new(
      @tmath.Vec3::new(x, -0.5, 0.0),
      @tmath.Quat::from_rotation_x(-@tmath.FRAC_PI_2),
      @tmath.Vec3::one(),
    ),
    payload=@t3d.NodePayload::Mesh(@t3d.MeshInstance::new(handle, mat)),
  )
  scene.set_name(node, name)
  scene.set_local_bounds(node, renderer.mesh_bounds(handle))
  node
}

///|
fn main {
  try {
    let opts = @exwin.Options::parse("nurbs/surfaces")
    let show_win = opts.window
    let dev = @tycho.Device::new_desc(
      @tycho.DeviceDesc::new("nurbs/surfaces", validation=true, headless=!show_win),
    )
    let renderer = @t3d.Renderer3D::new(dev)
    let scene = @t3d.Scene::new()

    let ground = renderer.add(
      scene,
      @tgeo.box(width=14.0, height=0.2, depth=10.0),
      @t3d.MaterialDesc::pbr(@t3d.srgb(0.28, 0.30, 0.34), metallic=0.0, roughness=0.9),
    )
    scene.set_position(ground, @tmath.Vec3::new(0.0, -0.6, 0.0))

    // --- Build the NURBS surfaces (math-only kernel) -----------------------
    let pi = 3.141592653589793
    // 1. Cylinder: extrude a rational circle along +Z.
    let cylinder = @nurbs.NurbsSurface3::extrude(
      circle3(0.55), @f64.DVec3::new(0.0, 0.0, 1.3),
    ).unwrap()
    // 2. Vase: revolve a cubic silhouette profile around +Z.
    let profile = curve3(
      3,
      [0.0, 0.0, 0.0, 0.0, 0.5, 1.0, 1.0, 1.0, 1.0],
      [
        @f64.DVec3::new(0.35, 0.0, 0.0),
        @f64.DVec3::new(0.55, 0.0, 0.25),
        @f64.DVec3::new(0.20, 0.0, 0.60),
        @f64.DVec3::new(0.45, 0.0, 1.00),
        @f64.DVec3::new(0.30, 0.0, 1.30),
      ],
    )
    let vase = @nurbs.NurbsSurface3::revolve(
      profile, @f64.DVec3::zero(), @f64.DVec3::unit_z(), 2.0 * pi,
    ).unwrap()
    // 3. Tube: sweep a circle along a cubic path.
    let path = curve3(
      3,
      [0.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0],
      [
        @f64.DVec3::new(0.0, 0.0, 0.0),
        @f64.DVec3::new(0.7, 0.0, 0.3),
        @f64.DVec3::new(0.7, 0.0, 1.0),
        @f64.DVec3::new(0.0, 0.0, 1.3),
      ],
    )
    let tube = @nurbs.NurbsSurface3::sweep(circle3(0.2), path, samples=10).unwrap()
    // 4. Blade: loft three ruled sections into an arched surface.
    let blade = @nurbs.NurbsSurface3::loft([
      line3(@f64.DVec3::new(-0.6, 0.0, 0.0), @f64.DVec3::new(0.6, 0.0, 0.0)),
      line3(@f64.DVec3::new(-0.5, 0.35, 0.6), @f64.DVec3::new(0.5, 0.35, 0.6)),
      line3(@f64.DVec3::new(-0.6, 0.0, 1.2), @f64.DVec3::new(0.6, 0.0, 1.2)),
    ]).unwrap()

    // --- Tessellate through the mesh adapter (Double -> Float boundary) ----
    let cyl_mesh = @nmesh.surface_to_mesh(cylinder, 32, 2).unwrap()
    let vase_mesh = @nmesh.surface_to_mesh(vase, 48, 24).unwrap()
    let tube_mesh = @nmesh.surface_to_mesh(tube, 24, 20).unwrap()
    let blade_mesh = @nmesh.surface_to_mesh(blade, 24, 8).unwrap()
    let tri_total = cyl_mesh.triangle_count() + vase_mesh.triangle_count() +
      tube_mesh.triangle_count() + blade_mesh.triangle_count()

    let _cyl_node = add_surface(renderer, scene, cyl_mesh, 0.30, 0.55, 0.95, 0.1, 0.35, -2.55, "cylinder")
    let vase_node = add_surface(renderer, scene, vase_mesh, 0.95, 0.62, 0.25, 1.0, 0.25, -0.85, "vase")
    let _tube_node = add_surface(renderer, scene, tube_mesh, 0.30, 0.80, 0.45, 0.0, 0.40, 0.85, "tube")
    let _blade_node = add_surface(renderer, scene, blade_mesh, 0.90, 0.30, 0.35, 0.2, 0.30, 2.55, "blade")

    // Wireframe overlay on the cylinder reveals the NURBS tessellation.
    let wire = renderer.upload_lines(@tgeo.wireframe(cyl_mesh))
    let _wire_node = renderer.create_line_node(
      scene,
      wire,
      material=@t3d.LineMaterial::new(color=@tmath.Vec3::new(1.0, 0.85, 0.2)),
      transform=@tmath.Transform::new(
        @tmath.Vec3::new(-2.55, -0.5, 0.0),
        @tmath.Quat::from_rotation_x(-@tmath.FRAC_PI_2),
        @tmath.Vec3::one(),
      ),
      name="cylinder_wireframe",
    )

    // --- Lighting + environment -------------------------------------------
    let sun = @tmath.Vec3::new(4.0, 3.8, -2.4).normalize()
    let _sun_node = scene.create_node(
      transform=@tmath.Transform::new(
        @tmath.Vec3::zero(),
        @tmath.Quat::from_rotation_arc(@tmath.Vec3::neg_z(), sun),
        @tmath.Vec3::one(),
      ),
      payload=@t3d.NodePayload::Light(
        @t3d.Light::directional(
          @tmath.Vec3::new(1.0, 0.96, 0.88), 3.8, shadow=@t3d.ShadowDesc::default(),
        ),
      ),
    )
    let _ambient = scene.create_node(
      payload=@t3d.NodePayload::Light(@t3d.Light::ambient(@tmath.Vec3::one(), 0.22)),
    )
    let env_cube = @t3d.procedural_environment_cubemap(dev, sun)
    renderer.set_environment(env_cube, sun)

    let orbit = @t3d.OrbitCamera::new(
      target=@tmath.Vec3::new(0.0, 0.35, 0.0), distance=6.3, yaw=0.30, pitch=0.26,
    )
    let fov : Float = 2.0 * @tmath.atan((1.0 : Float) / (1.8 : Float))
    let cam = @t3d.Camera::perspective(fov, (800.0 : Float) / (600.0 : Float), near=0.1)
    let cam_node = scene.add_camera(cam, transform=orbit.transform())

    if !show_win {
      let rt = dev.create_render_target(800, 600, @tycho.TextureFormat::RGBA8Srgb)
      renderer.render_offscreen(rt, scene, cam_node)
      let px = rt.readback()
      let mut lit = 0
      let mut i = 0
      while i + 3 < px.length() {
        if px[i].to_int() + px[i + 1].to_int() + px[i + 2].to_int() > 30 {
          lit = lit + 1
        }
        i = i + 4
      }
      // End-to-end picking: project the vase centre and expect that node back.
      let mut pick_ok = false
      let world = orbit.transform().to_affine3()
      match cam.view_proj(world) {
        Some(vp) => {
          let centre = scene.world_transform(vase_node).translation
          let clip = vp.mul_vec4(@tmath.Vec4::new(centre.x, centre.y, centre.z, 1.0))
          let hit = renderer.pick(scene, cam_node.node(), clip.x / clip.w, clip.y / clip.w)
          match hit {
            Some(h) => pick_ok = h.node == vase_node
            None => ()
          }
        }
        None => ()
      }
      opts.capture(800, 600, px)
      let errs = dev.validation_errors()
      let line_segments = renderer.stats().line_segments
      println(
        "[nurbs/surfaces] \{renderer.stats().summary()} tris=\{tri_total} lit=\{lit} pick=\{pick_ok} validation=\{errs}",
      )
      if errs == 0 && lit > 10000 && pick_ok && tri_total > 0 && line_segments > 0 {
        println(
          "[nurbs/surfaces] OK — 4 NURBS surfaces (extrude/revolve/sweep/loft) tessellated to \{tri_total} tris + wireframe + orbit + picking, 0 validation errors",
        )
      } else {
        println(
          "[nurbs/surfaces] FAIL — lit=\{lit} pick=\{pick_ok} tris=\{tri_total} lines=\{line_segments} errs=\{errs}",
        )
      }
      rt.destroy()
    } else {
      let sc = @exwin_rhi.open(dev, opts)
      while true {
        let (events, stop) = @exwin_rhi.poll(sc)
        if stop {
          break
        }
        for ev in events {
          if orbit.apply(ev) {
            scene.set_transform(cam_node.node(), orbit.transform())
          }
        }
        renderer.render_swapchain(sc, scene, cam_node)
      }
      sc.destroy()
    }

    let errs = dev.validation_errors()
    renderer.destroy()
    env_cube.destroy()
    let leaks = dev.allocator_used_bytes()
    dev.destroy()
    if leaks != (0 : UInt64) {
      println("[nurbs/surfaces] LEAK — \{leaks} bytes after destroy")
    }
    if errs != 0 {
      println("[nurbs/surfaces] validation errors: \{errs}")
    }
  } catch {
    err => println("[nurbs/surfaces] FAIL — \{err}")
  }
}
