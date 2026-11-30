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
/// Exact rational circle as a 2D NURBS curve (9 control points, 4 arcs).
fn rational_circle2(radius : Double) -> @nurbs.NurbsCurve2 {
  let k = kv([0.0, 0.0, 0.0, 0.25, 0.25, 0.5, 0.5, 0.75, 0.75, 1.0, 1.0, 1.0])
  let r = radius
  let w = 0.7071067811865476
  let pts : FixedArray[@f64.DVec2] = [
    @f64.DVec2::new(r, 0.0),
    @f64.DVec2::new(r, r),
    @f64.DVec2::new(0.0, r),
    @f64.DVec2::new(-r, r),
    @f64.DVec2::new(-r, 0.0),
    @f64.DVec2::new(-r, -r),
    @f64.DVec2::new(0.0, -r),
    @f64.DVec2::new(r, -r),
    @f64.DVec2::new(r, 0.0),
  ]
  let weights : FixedArray[Double] = [1.0, w, 1.0, w, 1.0, w, 1.0, w, 1.0]
  match @nurbs.NurbsCurve2::from_points_weights(2, k, pts, weights) {
    Some(c) => c
    None => panic()
  }
}

///|
/// Degree-1 clamped knot vector for `m` control points (domain [0, m-1]).
fn clamped1_knots(m : Int) -> FixedArray[Double] {
  let n = m + 2
  let k : FixedArray[Double] = FixedArray::make(n, 0.0)
  let hi = (m - 1).to_double()
  for i = 0; i < n; i = i + 1 {
    if i <= 1 {
      k[i] = 0.0
    } else if i >= m {
      k[i] = hi
    } else {
      k[i] = (i - 1).to_double()
    }
  }
  k
}

///|
fn polar2(r : Double, a : Double) -> @f64.DVec2 {
  @f64.DVec2::new(r * @math.cos(a), r * @math.sin(a))
}

///|
/// Trapezoidal spur-gear outline (open loop: no repeated closing vertex).
fn gear_outline(teeth : Int, r_root : Double, r_tip : Double) -> Array[@f64.DVec2] {
  let pi = 3.141592653589793
  let step = 2.0 * pi / teeth.to_double()
  let root_half = step * 0.35
  let tip_half = step * 0.18
  let out : Array[@f64.DVec2] = []
  for i = 0; i < teeth; i = i + 1 {
    let c = step * i.to_double()
    out.push(polar2(r_root, c - root_half))
    out.push(polar2(r_tip, c - tip_half))
    out.push(polar2(r_tip, c + tip_half))
    out.push(polar2(r_root, c + root_half))
  }
  out
}

///|
/// Build a gear as a bored, beveled solid. This exercises the 2D NURBS path the
/// four tensor-product surfaces do not touch: NurbsCurve2 construction and a
/// point_at round-trip, an exact rational 2D circle, 2D offset, curve flatten,
/// and a Shape2D *with a hole* extruded with a bevel. Returns the mesh and
/// whether the 2D-profile assertions held.
fn build_gear() -> (@tgeo.MeshData, Bool) {
  let teeth = 12
  let poly = gear_outline(teeth, 0.52, 0.70) // 48 pts, open loop
  let n = poly.length()
  let ctrl : Array[@f64.DVec2] = []
  for i = 0; i < n; i = i + 1 {
    ctrl.push(poly[i])
  }
  ctrl.push(poly[0])
  let curve = @nurbs.NurbsCurve2::from_points(
    1, kv(clamped1_knots(n + 1)), FixedArray::from_array(ctrl),
  ).unwrap()
  // The degree-1 curve passes through every gear vertex (domain [0, n]).
  let mut rt_ok = curve.num_ctrlpts().to_int() == n + 1 && curve.degree().to_int() == 1
  for k = 0; k <= n; k = k + 1 {
    if k % 6 == 0 {
      match curve.point_at(k.to_double()) {
        Some(p) => if @nurbs.vdistance(p, ctrl[k]) > 1.0e-9 {
          rt_ok = false
        }
        None => rt_ok = false
      }
    }
  }
  // Flatten round-trip (NURBS curve -> polyline) over the full domain.
  let trimmed = @nurbs.TrimmedCurve2::new(curve, [(0.0, n.to_double())]).unwrap()
  let flat = trimmed.flatten(samples=n * 2)
  let flat_ok = flat.length() == 1 && flat[0].length() >= n
  // Central bore: exact rational 2D circle; offsetting it exercises 2D offset.
  let bore = rational_circle2(0.20)
  let offset_ok = match bore.offset(-0.03, samples=24) {
    Some(_) => true
    None => false
  }
  let bore_flat = @nurbs.TrimmedCurve2::new(bore, [(0.0, 1.0)]).unwrap().flatten(samples=32)
  let bore_poly = bore_flat[0]
  // Extrude the toothed outline with the bore as a hole and a beveled rim.
  let outer_v : Array[@tmath.Vec2] = []
  for i = 0; i < n; i = i + 1 {
    outer_v.push(poly[i].to_vec2())
  }
  let bore_v : Array[@tmath.Vec2] = []
  for i = 0; i < bore_poly.length(); i = i + 1 {
    bore_v.push(bore_poly[i].to_vec2())
  }
  let mesh = @tgeo.extrude(
    @tgeo.Shape2D::new(outer_v, holes=[bore_v]),
    options=@tgeo.ExtrudeOptions::new(
      depth=0.5,
      bevel_enabled=true,
      bevel_thickness=0.03,
      bevel_size=0.03,
      bevel_segments=2,
    ),
  )
  (mesh, rt_ok && flat_ok && offset_ok)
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
    // 5. Gear: 2D NURBS profile -> bored, beveled solid (a different path).
    let (gear_mesh, gear_ok) = build_gear()
    let tri_total = cyl_mesh.triangle_count() + vase_mesh.triangle_count() +
      tube_mesh.triangle_count() + blade_mesh.triangle_count() +
      gear_mesh.triangle_count()

    let _cyl_node = add_surface(renderer, scene, cyl_mesh, 0.30, 0.55, 0.95, 0.1, 0.35, -3.3, "cylinder")
    let vase_node = add_surface(renderer, scene, vase_mesh, 0.95, 0.62, 0.25, 1.0, 0.25, -1.65, "vase")
    let _gear_node = add_surface(renderer, scene, gear_mesh, 0.80, 0.82, 0.86, 0.9, 0.30, 0.0, "gear")
    let _tube_node = add_surface(renderer, scene, tube_mesh, 0.30, 0.80, 0.45, 0.0, 0.40, 1.65, "tube")
    let _blade_node = add_surface(renderer, scene, blade_mesh, 0.90, 0.30, 0.35, 0.2, 0.30, 3.3, "blade")

    // Wireframe overlay on the cylinder reveals the NURBS tessellation.
    let wire = renderer.upload_lines(@tgeo.wireframe(cyl_mesh))
    let _wire_node = renderer.create_line_node(
      scene,
      wire,
      material=@t3d.LineMaterial::new(color=@tmath.Vec3::new(1.0, 0.85, 0.2)),
      transform=@tmath.Transform::new(
        @tmath.Vec3::new(-3.3, -0.5, 0.0),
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
      target=@tmath.Vec3::new(0.0, 0.30, 0.0), distance=7.4, yaw=0.28, pitch=0.28,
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
        "[nurbs/surfaces] \{renderer.stats().summary()} tris=\{tri_total} gear=\{gear_ok} lit=\{lit} pick=\{pick_ok} validation=\{errs}",
      )
      if errs == 0 &&
        lit > 10000 &&
        pick_ok &&
        gear_ok &&
        tri_total > 0 &&
        line_segments > 0 {
        println(
          "[nurbs/surfaces] OK — 5 NURBS objects (extrude/revolve/sweep/loft + gear from a 2D NURBS profile with bore and bevel) tessellated to \{tri_total} tris + wireframe + orbit + picking, 0 validation errors",
        )
      } else {
        println(
          "[nurbs/surfaces] FAIL — lit=\{lit} pick=\{pick_ok} gear=\{gear_ok} tris=\{tri_total} lines=\{line_segments} errs=\{errs}",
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
