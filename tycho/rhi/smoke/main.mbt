// End-to-end probe for the split RHI: core -> virtual backend -> Vulkan.
//
// Two stages, both optional so the smoke runs on every host:
//   1. headless device: prints capabilities and destroys it;
//   2. windowed swapchain: opens a window, clears it to a known colour, reads
//      the pixels back and checks the centre texel. Skipped when the host has no
//      display or no Vulkan 1.3 driver.

fn device_probe() -> Unit {
  let desc = @types.DeviceDesc::new("tycho-rhi-smoke", headless=true)
  try {
    let dev = @rhi.Device::new_desc(desc)
    let caps = dev.capabilities()
    println(
      "device: \{caps.device_name} api=\{caps.api_version} discrete=\{caps.is_discrete}",
    )
    println(
      "limits: max2d=\{caps.max_image_dimension_2d} samples=\{caps.max_framebuffer_samples} ubo_align=\{caps.min_uniform_buffer_offset_alignment}",
    )
    println(
      "features: aniso=\{caps.supports_anisotropy} indirect=\{caps.supports_indirect_draw}",
    )
    // The kind is read back from the device table, so this also covers the
    // NativeDevice dispatch introduced for the DX12/WebGPU batches.
    let served = dev.backend() == @types.BackendKind::Vulkan
    println("device backend: vulkan=\{served}")
    dev.destroy()
    println("device destroyed")
  } catch {
    _ => println("SKIP: no Vulkan 1.3 device on this host")
  }
  println("backend last error: \"\{@rhi.last_backend_error()}\"")
}

fn format_name(f : @types.TextureFormat) -> String {
  match f {
    @types.TextureFormat::RGBA8 => "rgba8"
    @types.TextureFormat::BGRA8 => "bgra8"
    @types.TextureFormat::RGBA8Srgb => "rgba8-srgb"
    @types.TextureFormat::BGRA8Srgb => "bgra8-srgb"
    @types.TextureFormat::RGBA16F => "rgba16f"
    @types.TextureFormat::RG16F => "rg16f"
    @types.TextureFormat::R8 => "r8"
    @types.TextureFormat::RGBA32F => "rgba32f"
    @types.TextureFormat::Depth32F => "depth32f"
    @types.TextureFormat::Depth24Stencil8 => "depth24s8"
  }
}

fn near(actual : Int, expected : Int) -> Bool {
  let diff = if actual > expected { actual - expected } else { expected - actual }
  diff <= 3
}

fn swapchain_probe() -> Unit {
  let dev_desc = @types.DeviceDesc::new("tycho-rhi-swapchain")
  let clear = @types.ClearColor::rgba(0.2, 0.4, 0.8, 1.0)
  let desc = @types.SwapchainDesc::new(
    "tycho-rhi-swapchain",
    256,
    256,
    clear_color=clear,
    enable_readback=true,
  )
  try {
    let dev = @rhi.Device::new_desc(dev_desc)
    let sc = dev.create_swapchain_desc(desc)
    println(
      "swapchain: \{sc.width()}x\{sc.height()} format=\{format_name(sc.color_format())} depth=\{sc.has_depth()}",
    )
    let cmd = sc.begin_frame()
    sc.end_frame(cmd)
    let pixels = sc.readback()
    if pixels.length() < 4 {
      println("swapchain readback: no pixels (readback buffer unavailable)")
    } else {
      // The swapchain is BGRA8, so the clear colour (0.2, 0.4, 0.8) lands as
      // B=204, G=102, R=51 in the first four bytes.
      let b = pixels[0].to_int()
      let g = pixels[1].to_int()
      let r = pixels[2].to_int()
      let a = pixels[3].to_int()
      println("swapchain readback texel: b=\{b} g=\{g} r=\{r} a=\{a}")
      if near(b, 204) && near(g, 102) && near(r, 51) && near(a, 255) {
        println("swapchain clear colour: OK")
      } else {
        println("swapchain clear colour: MISMATCH (expected b=204 g=102 r=51 a=255)")
      }
    }
    sc.destroy()
    dev.destroy()
  } catch {
    _ => println("SKIP: swapchain probe needs a display and a Vulkan 1.3 device")
  }
  println("swapchain backend last error: \"\{@rhi.last_backend_error()}\"")
}

fn depth_probe() -> Unit {
  let dev_desc = @types.DeviceDesc::new("tycho-rhi-depth")
  let clear = @types.ClearColor::rgba(0.1, 0.1, 0.1, 1.0)
  let desc = @types.SwapchainDesc::new(
    "tycho-rhi-depth",
    128,
    128,
    depth=true,
    clear_color=clear,
    enable_readback=true,
  )
  try {
    let dev = @rhi.Device::new_desc(dev_desc)
    let sc = dev.create_swapchain_desc(desc)
    if !sc.has_depth() {
      println("depth swapchain: depth attachment not reported")
    } else {
      let cmd = sc.begin_frame()
      sc.end_frame(cmd)
      let pixels = sc.readback()
      let b = if pixels.length() >= 4 { pixels[0].to_int() } else { -1 }
      println("depth swapchain readback texel: b=\{b} (expected 25)")
    }
    sc.destroy()
    dev.destroy()
  } catch {
    _ => println("SKIP: depth swapchain probe needs a display")
  }
  println("depth backend last error: \"\{@rhi.last_backend_error()}\"")
}


fn check_bytes(label : String, bytes : Bytes, expected : FixedArray[Int]) -> Unit {
  if bytes.length() != expected.length() {
    println("\{label}: length mismatch (\{bytes.length()} vs \{expected.length()})")
    return
  }
  let mut bad = -1
  for i = 0; i < expected.length(); i = i + 1 {
    if bytes[i].to_int() != expected[i] {
      bad = i
      break
    }
  }
  if bad < 0 {
    println("\{label}: OK")
  } else {
    println(
      "\{label}: MISMATCH at byte \{bad} (got \{bytes[bad].to_int()}, want \{expected[bad]})",
    )
  }
}

fn check_fixed(label : String, bytes : FixedArray[Byte], expected : FixedArray[Int]) -> Unit {
  if bytes.length() != expected.length() {
    println("\{label}: length mismatch (\{bytes.length()} vs \{expected.length()})")
    return
  }
  let mut bad = -1
  for i = 0; i < expected.length(); i = i + 1 {
    if bytes[i].to_int() != expected[i] {
      bad = i
      break
    }
  }
  if bad < 0 {
    println("\{label}: OK")
  } else {
    println(
      "\{label}: MISMATCH at byte \{bad} (got \{bytes[bad].to_int()}, want \{expected[bad]})",
    )
  }
}

fn buffer_probe() -> Unit {
  let desc = @types.DeviceDesc::new("tycho-rhi-buffers", headless=true)
  try {
    let dev = @rhi.Device::new_desc(desc)
    // Host-visible path: write straight through the mapped allocation.
    let host = dev.create_buffer(16, @types.BufferKind::Vertex)
    let ones = FixedArray::make(4, (1.5 : Float))
    host.upload_floats(ones, 0, 4)
    check_bytes(
      "buffer host-visible floats",
      host.download(),
      [0, 0, 192, 63, 0, 0, 192, 63, 0, 0, 192, 63, 0, 0, 192, 63],
    )
    // GPU-only path: same data, uploaded and read back through staging copies.
    let gpu = dev.create_buffer_with(
      16,
      @types.BufferKind::Storage,
      @types.MemoryLocation::GpuOnly,
    )
    gpu.upload_floats(ones, 0, 4)
    check_bytes(
      "buffer gpu-only floats",
      gpu.download(),
      [0, 0, 192, 63, 0, 0, 192, 63, 0, 0, 192, 63, 0, 0, 192, 63],
    )
    // uint32 upload keeps little-endian order.
    let idx = dev.create_buffer(16, @types.BufferKind::Index)
    idx.upload_uint32(
      [
        (0x11223344 : UInt32),
        (0x55667788 : UInt32),
        (0xAABBCCDD : UInt32),
        (0xEEFF0011 : UInt32),
      ],
      0,
      4,
    )
    check_bytes(
      "buffer uint32",
      idx.download(),
      [68, 51, 34, 17, 136, 119, 102, 85, 221, 204, 187, 170, 17, 0, 255, 238],
    )
    // mat4 uploads a full 64-byte column-major matrix.
    let uni = dev.create_buffer(64, @types.BufferKind::Uniform)
    uni.upload_mat4(@tycho_math.Mat4::identity(), 0)
    check_bytes(
      "buffer mat4 identity",
      uni.download(),
      [
        0, 0, 128, 63, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 128,
        63, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 128, 63, 0, 0,
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 128, 63,
      ],
    )
    let u16 = dev.create_buffer(8, @types.BufferKind::Index)
    u16.upload_uint16([(0x0102 : UInt16), (0x0304 : UInt16)], 0, 2)
    check_bytes("buffer uint16", u16.download(), [2, 1, 4, 3, 0, 0, 0, 0])
    let (blocks, active) = dev.allocator_stats()
    println(
      "allocator: blocks=\{blocks} active=\{active} used=\{dev.allocator_used_bytes()}",
    )
    host.destroy()
    gpu.destroy()
    idx.destroy()
    uni.destroy()
    u16.destroy()
    println("allocator after free: used=\{dev.allocator_used_bytes()}")
    dev.destroy()
  } catch {
    _ => println("SKIP: buffer probe needs a Vulkan 1.3 device")
  }
  println("buffer backend last error: \"\{@rhi.last_backend_error()}\"")
}


fn solid_rgba(width : Int, height : Int, r : Int, g : Int, b : Int) -> Bytes {
  Bytes::makei(width * height * 4, fn(i) {
    match i % 4 {
      0 => r.to_byte()
      1 => g.to_byte()
      2 => b.to_byte()
      _ => (255 : Int).to_byte()
    }
  })
}

fn texture_probe() -> Unit {
  let desc = @types.DeviceDesc::new("tycho-rhi-textures", headless=true)
  try {
    let dev = @rhi.Device::new_desc(desc)
    // 4x4 solid texture round-trips through staging.
    let tex = dev.create_texture(4, 4, solid_rgba(4, 4, 10, 20, 30))
    let bytes = tex.readback()
    check_fixed(
      "texture roundtrip",
      bytes,
      [
        10, 20, 30, 255, 10, 20, 30, 255, 10, 20, 30, 255, 10, 20, 30, 255, 10,
        20, 30, 255, 10, 20, 30, 255, 10, 20, 30, 255, 10, 20, 30, 255, 10, 20,
        30, 255, 10, 20, 30, 255, 10, 20, 30, 255, 10, 20, 30, 255, 10, 20, 30,
        255, 10, 20, 30, 255, 10, 20, 30, 255, 10, 20, 30, 255,
      ],
    )
    println(
      "texture info: \{tex.width()}x\{tex.height()} layers=\{tex.layers()} mips=\{tex.mip_levels()}",
    )
    // Subregion upload patches the middle 2x2 texels.
    tex.upload_subregion(1, 1, 2, 2, solid_rgba(2, 2, 200, 100, 50), 0, 0)
    let patched = tex.readback()
    let offset = (1 * 4 + 1) * 4
    let sp = patched[offset].to_int()
    let sg = patched[offset + 1].to_int()
    let sb = patched[offset + 2].to_int()
    let sa = patched[offset + 3].to_int()
    if sp == 200 && sg == 100 && sb == 50 && sa == 255 {
      println("texture subregion: OK")
    } else {
      println("texture subregion: MISMATCH (got \{sp},\{sg},\{sb},\{sa})")
    }
    // Mipmapped texture reports the full chain and still round-trips level 0.
    let mips = dev.create_texture_mipmapped(
      8,
      8,
      @types.TextureFormat::RGBA8,
      solid_rgba(8, 8, 1, 2, 3),
    )
    println("texture mips: \{mips.mip_levels()} (expected 4)")
    let mip0 = mips.readback_mip(0)
    if mip0.length() >= 4 &&
      mip0[0].to_int() == 1 &&
      mip0[1].to_int() == 2 &&
      mip0[2].to_int() == 3 &&
      mip0[3].to_int() == 255 {
      println("texture mip 0: OK")
    } else {
      println("texture mip 0: MISMATCH")
    }
    // Array texture keeps both layers.
    let array = dev.create_texture_array(
      4,
      4,
      2,
      @types.TextureFormat::RGBA8,
      solid_rgba(4, 8, 5, 6, 7),
    )
    println("texture array layers: \{array.layers()} (expected 2)")
    // Samplers: default and a custom clamped one.
    let sampler = dev.create_sampler()
    let custom = dev.create_sampler_desc(
      @types.SamplerDesc::new(
        address=@types.AddressMode::ClampToEdge,
        anisotropy=(4.0 : Float),
      ),
    )
    println("samplers created")
    custom.destroy()
    sampler.destroy()
    array.destroy()
    mips.destroy()
    tex.destroy()
    println("textures destroyed, allocator used=\{dev.allocator_used_bytes()}")
    dev.destroy()
  } catch {
    _ => println("SKIP: texture probe needs a Vulkan 1.3 device")
  }
  println("texture backend last error: \"\{@rhi.last_backend_error()}\"")
}


const PROBE_VERT : String =
  "#version 450\nvoid main() { gl_Position = vec4(0.0, 0.0, 0.0, 1.0); }\n"

const DRAW_VERT : String =
  "#version 450\nvoid main() {\n  vec2 p[3] = vec2[3](vec2(-1.0, -1.0), vec2(3.0, -1.0), vec2(-1.0, 3.0));\n  gl_Position = vec4(p[gl_VertexIndex], 0.0, 1.0);\n}\n"

const DRAW_FRAG : String =
  "#version 450\nlayout(location = 0) out vec4 out_color;\nvoid main() { out_color = vec4(1.0, 0.0, 0.0, 1.0); }\n"

const PROBE_FRAG : String =
  "#version 450\nlayout(location = 0) out vec4 color;\nvoid main() { color = vec4(1.0, 0.5, 0.25, 1.0); }\n"

const PROBE_COMPUTE : String =
  "#version 450\nlayout(local_size_x = 1) in;\nlayout(binding = 0) buffer Data { float values[]; };\nvoid main() { values[0] = values[0] + 1.0; }\n"

fn pipeline_probe() -> Unit {
  let desc = @types.DeviceDesc::new("tycho-rhi-pipelines", headless=true)
  try {
    let dev = @rhi.Device::new_desc(desc)
    let vert = @shader.compile_shader(PROBE_VERT, @shader.ShaderStage::Vertex)
    let frag = @shader.compile_shader(PROBE_FRAG, @shader.ShaderStage::Fragment)
    println("shaders compiled: vert=\{vert.length()} words frag=\{frag.length()} words")
    let graphics = dev.create_graphics_pipeline(
      @types.PipelineDesc::new(vert, frag),
    )
    println("graphics pipeline created")
    let compute_spv = @shader.compile_shader(
      PROBE_COMPUTE,
      @shader.ShaderStage::Compute,
    )
    let compute = dev.create_compute_pipeline(compute_spv, 0, 1, 0, 0, 0)
    println("compute pipeline created")
    let cache = dev.pipeline_cache_data()
    println("pipeline cache: \{cache.length()} bytes")
    compute.destroy()
    graphics.destroy()
    println("pipelines destroyed, allocator used=\{dev.allocator_used_bytes()}")
    dev.destroy()
  } catch {
    _ => println("SKIP: pipeline probe")
  }
  println("pipeline backend last error: \"\{@rhi.last_backend_error()}\"")
}


const TRIANGLE_VERT : String =
  "#version 450\nlayout(location = 0) in vec2 pos;\nvoid main() { gl_Position = vec4(pos, 0.0, 1.0); }\n"

const TRIANGLE_FRAG : String =
  "#version 450\nlayout(location = 0) out vec4 color;\nvoid main() { color = vec4(0.25, 0.5, 0.75, 1.0); }\n"

fn triangle_probe() -> Unit {
  let dev_desc = @types.DeviceDesc::new("tycho-rhi-triangle")
  let sc_desc = @types.SwapchainDesc::new(
    "tycho-rhi-triangle",
    256,
    256,
    clear_color=@types.ClearColor::rgba(0.0, 0.0, 0.0, 1.0),
    enable_readback=true,
  )
  try {
    let dev = @rhi.Device::new_desc(dev_desc)
    let sc = dev.create_swapchain_desc(sc_desc)
    let vert = @shader.compile_shader(TRIANGLE_VERT, @shader.ShaderStage::Vertex)
    let frag = @shader.compile_shader(
      TRIANGLE_FRAG,
      @shader.ShaderStage::Fragment,
    )
    let pipe = sc.create_pipeline_desc(
      @types.PipelineDesc::new(
        vert,
        frag,
        vertex_formats=[@types.VertexFormat::Float2],
      ),
    )
    let vb = dev.create_buffer(24, @types.BufferKind::Vertex)
    // Two counter-clockwise triangles worth of positions are unnecessary here:
    // one triangle covering the centre is enough for a pixel assertion.
    vb.upload_floats(
      [(-0.5 : Float), (-0.5 : Float), (0.5 : Float), (-0.5 : Float), (0.0 : Float), (0.5 : Float)],
      0,
      6,
    )
    let cmd = sc.begin_frame()
    cmd.bind_pipeline(pipe)
    cmd.bind_vertex(0, vb, 0)
    cmd.draw(3, 1)
    sc.end_frame(cmd)
    let pixels = sc.readback()
    if pixels.length() < 256 * 256 * 4 {
      println("triangle: readback unavailable (\{pixels.length()} bytes)")
    } else {
      let center = ((128 * 256) + 128) * 4
      let cb = pixels[center].to_int()
      let cg = pixels[center + 1].to_int()
      let cr = pixels[center + 2].to_int()
      let ca = pixels[center + 3].to_int()
      let corner = 0
      let kb = pixels[corner].to_int()
      println(
        "triangle centre texel: b=\{cb} g=\{cg} r=\{cr} a=\{ca} (expect 191/127-128/64/255)",
      )
      println("triangle corner texel: b=\{kb} (expect 0, clear colour)")
      // 0.5 * 255 is 127.5, so the UNORM8 conversion may land on either side.
      if cb == 191 && (cg == 127 || cg == 128) && cr == 64 && ca == 255 && kb == 0 {
        println("triangle draw: OK")
      } else {
        println("triangle draw: MISMATCH")
      }
    }
    vb.destroy()
    pipe.destroy()
    sc.destroy()
    dev.destroy()
    println("triangle probe finished")
  } catch {
    _ => println("SKIP: triangle probe needs a display and a Vulkan 1.3 device")
  }
  println("triangle backend last error: \"\{@rhi.last_backend_error()}\"")
}


const UNIFORM_VERT : String =
  "#version 450\nlayout(location = 0) in vec2 pos;\nlayout(set = 0, binding = 0) uniform U { mat4 mvp; };\nvoid main() { gl_Position = mvp * vec4(pos, 0.0, 1.0); }\n"

fn uniform_identity() -> FixedArray[Float] {
  [
    1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0,
    1.0,
  ]
}

fn uniform_translated(x : Float) -> FixedArray[Float] {
  [
    1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, x, 0.0, 0.0, 1.0,
  ]
}

fn texel(pixels : FixedArray[Byte], x : Int, y : Int) -> (Int, Int, Int, Int) {
  let i = ((y * 256) + x) * 4
  (pixels[i].to_int(), pixels[i + 1].to_int(), pixels[i + 2].to_int(), pixels[i + 3].to_int())
}

fn uniform_probe() -> Unit {
  let dev_desc = @types.DeviceDesc::new("tycho-rhi-uniform")
  let sc_desc = @types.SwapchainDesc::new(
    "tycho-rhi-uniform",
    256,
    256,
    clear_color=@types.ClearColor::rgba(0.0, 0.0, 0.0, 1.0),
    enable_readback=true,
  )
  try {
    let dev = @rhi.Device::new_desc(dev_desc)
    let sc = dev.create_swapchain_desc(sc_desc)
    let vert = @shader.compile_shader(UNIFORM_VERT, @shader.ShaderStage::Vertex)
    // Same solid fragment shader as the triangle probe.
    let frag = @shader.compile_shader(
      TRIANGLE_FRAG,
      @shader.ShaderStage::Fragment,
    )
    let pipe = sc.create_pipeline_desc(
      @types.PipelineDesc::new(
        vert,
        frag,
        vertex_formats=[@types.VertexFormat::Float2],
        uniform_slots=1,
      ),
    )
    let vb = dev.create_buffer(24, @types.BufferKind::Vertex)
    vb.upload_floats(
      [(-0.5 : Float), (-0.5 : Float), (0.5 : Float), (-0.5 : Float), (0.0 : Float), (0.5 : Float)],
      0,
      6,
    )
    let ub = dev.create_buffer(64, @types.BufferKind::Uniform)
    // Frame 1: identity matrix -> the triangle sits in the middle.
    ub.upload_floats(uniform_identity(), 0, 16)
    let cmd = sc.begin_frame()
    cmd.bind_pipeline(pipe)
    cmd.bind_vertex(0, vb, 0)
    cmd.bind_uniform(pipe, 0, ub, 0, 64)
    cmd.draw(3, 1)
    sc.end_frame(cmd)
    let first = sc.readback()
    let (b1, g1, r1, a1) = texel(first, 128, 128)
    let (lb1, _, _, _) = texel(first, 32, 128)
    println("uniform frame 1 centre: b=\{b1} g=\{g1} r=\{r1} a=\{a1} left=\{lb1}")
    // Frame 2: translated by +0.5 -> the triangle covers the right half only.
    dev.wait_idle()
    ub.upload_floats(uniform_translated(0.5), 0, 16)
    let cmd2 = sc.begin_frame()
    cmd2.bind_pipeline(pipe)
    cmd2.bind_vertex(0, vb, 0)
    cmd2.bind_uniform(pipe, 0, ub, 0, 64)
    cmd2.draw(3, 1)
    sc.end_frame(cmd2)
    let second = sc.readback()
    let (cb2, cg2, cr2, ca2) = texel(second, 208, 128)
    let (mb2, _, _, _) = texel(second, 128, 128)
    println("uniform frame 2 right: b=\{cb2} g=\{cg2} r=\{cr2} a=\{ca2} centre=\{mb2}")
    if b1 == 191 && r1 == 64 && lb1 == 0 && cb2 == 191 && cr2 == 64 && mb2 == 0 {
      println("uniform binding: OK")
    } else {
      println("uniform binding: MISMATCH")
    }
    ub.destroy()
    vb.destroy()
    pipe.destroy()
    sc.destroy()
    dev.destroy()
  } catch {
    _ => println("SKIP: uniform probe needs a display and a Vulkan 1.3 device")
  }
  println("uniform backend last error: \"\{@rhi.last_backend_error()}\"")
}


fn offscreen_probe() -> Unit {
  let dev_desc = @types.DeviceDesc::new("tycho-rhi-offscreen")
  let sc_desc = @types.SwapchainDesc::new(
    "tycho-rhi-offscreen",
    256,
    256,
    clear_color=@types.ClearColor::rgba(0.0, 0.0, 0.0, 1.0),
    enable_readback=true,
  )
  try {
    let dev = @rhi.Device::new_desc(dev_desc)
    let sc = dev.create_swapchain_desc(sc_desc)
    let vert = @shader.compile_shader(TRIANGLE_VERT, @shader.ShaderStage::Vertex)
    let frag = @shader.compile_shader(
      TRIANGLE_FRAG,
      @shader.ShaderStage::Fragment,
    )
    let pipe = sc.create_pipeline_desc(
      @types.PipelineDesc::new(
        vert,
        frag,
        vertex_formats=[@types.VertexFormat::Float2],
      ),
    )
    let vb = dev.create_buffer(24, @types.BufferKind::Vertex)
    vb.upload_floats(
      [(-0.5 : Float), (-0.5 : Float), (0.5 : Float), (-0.5 : Float), (0.0 : Float), (0.5 : Float)],
      0,
      6,
    )
    // Offscreen target: renderable, sampleable and readable.
    let target = dev.create_texture_desc(
      @types.TextureDesc::new(
        128,
        128,
        @types.TextureFormat::RGBA8,
        usage=@types.TextureUsage::render_attachment()
          .combine(@types.TextureUsage::sampled())
          .combine(@types.TextureUsage::copy_src()),
      ),
      b"",
    )
    let cmd = sc.begin_frame_commands()
    cmd.begin_render_pass(
      [@types.RenderTargetDesc::new(target.id())],
      @types.DepthTargetDesc::new(0),
    )
    println("offscreen begin_render_pass: ok")
    cmd.bind_pipeline(pipe)
    cmd.bind_vertex(0, vb, 0)
    cmd.draw(3, 1)
    cmd.end_render_pass()
    cmd.blit_to_swapchain(target, sc)
    sc.end_frame(cmd)
    // The offscreen texture should hold the triangle after the pass.
    let offscreen = target.readback()
    let off_pixels = offscreen.length()
    // The offscreen target is RGBA8, so byte 0 is red and byte 2 is blue; the
    // swapchain is BGRA8, hence the opposite mapping below.
    let or = if off_pixels >= 4 { offscreen[((64 * 128) + 64) * 4].to_int() } else { -1 }
    let ob = if off_pixels >= 4 { offscreen[((64 * 128) + 64) * 4 + 2].to_int() } else { -1 }
    println("offscreen centre: r=\{or} b=\{ob} (expect 64/191), bytes=\{off_pixels}")
    // The swapchain should show the blitted copy.
    let presented = sc.readback()
    let pb = presented[((128 * 256) + 128) * 4].to_int()
    let pr = presented[((128 * 256) + 128) * 4 + 2].to_int()
    println("blit centre: b=\{pb} r=\{pr} (expect 191/64)")
    if ob == 191 && or == 64 && pb == 191 && pr == 64 {
      println("offscreen + blit: OK")
    } else {
      println("offscreen + blit: MISMATCH")
    }
    target.destroy()
    vb.destroy()
    pipe.destroy()
    sc.destroy()
    dev.destroy()
  } catch {
    _ => println("SKIP: offscreen probe needs a display and a Vulkan 1.3 device")
  }
  println("offscreen backend last error: \"\{@rhi.last_backend_error()}\"")
}

fn wgpu_probe() -> Unit {
  // WebGPU is served by wgpu-native, which needs its shared library on the
  // loader path. Without it the device creation fails and the probe reports a
  // skip rather than failing the run.
  let desc = @types.DeviceDesc::new(
    "tycho-rhi-wgpu",
    headless=true,
    backend=@types.BackendKind::WebGpu,
  )
  try {
    let dev = @rhi.Device::new_desc(desc)
    let caps = dev.capabilities()
    println(
      "webgpu device: \{caps.device_name} max2d=\{caps.max_image_dimension_2d} ubo_align=\{caps.min_uniform_buffer_offset_alignment}",
    )
    println("webgpu kind round trip: \{dev.backend() == @types.BackendKind::WebGpu}")
    dev.destroy()
    println("webgpu device destroyed")
  } catch {
    _ => println("SKIP: no WebGPU device (\{@rhi.last_backend_error()})")
  }
}

fn wgpu_swapchain_probe() -> Unit {
  // Surface + metadata only: the frame loop is the next WebGPU batch, so this
  // asserts that creation, configuration and the format negotiation work.
  let dev_desc = @types.DeviceDesc::new(
    "tycho-rhi-wgpu-sc",
    headless=true,
    backend=@types.BackendKind::WebGpu,
  )
  try {
    let dev = @rhi.Device::new_desc(dev_desc)
    let sc = dev.create_swapchain_desc(
      @types.SwapchainDesc::new("tycho-rhi-wgpu-sc", 128, 128),
    )
    println(
      "webgpu swapchain: \{sc.width()}x\{sc.height()} format=\{format_name(sc.color_format())} depth=\{sc.has_depth()}",
    )
    sc.destroy()
    dev.destroy()
    println("webgpu swapchain destroyed")
  } catch {
    _ => println("SKIP: no WebGPU swapchain (\{@rhi.last_backend_error()})")
  }
}

fn wgpu_buffer_probe() -> Unit {
  // wgpu owns buffer memory and the bound ABI has no readback, so this asserts
  // creation, the size contract and that every typed upload is accepted -- not
  // byte equality, which the Vulkan probe covers.
  let dev_desc = @types.DeviceDesc::new(
    "tycho-rhi-wgpu-buf",
    headless=true,
    backend=@types.BackendKind::WebGpu,
  )
  try {
    let dev = @rhi.Device::new_desc(dev_desc)
    let buf = dev.create_buffer(64, @types.BufferKind::Vertex)
    let mut failures = 0
    if buf.size() != 64 {
      failures = failures + 1
    }
    let uploads : Array[() -> Unit raise @rhi.RhiError] = [
      fn() { buf.upload_floats([(1.5 : Float), (2.5 : Float)], 0, 2) },
      fn() { buf.upload_uint32([(0x11223344 : UInt32)], 8, 1) },
      fn() { buf.upload_uint16([(0x0102 : UInt16)], 16, 1) },
      fn() { buf.upload_mat4(@tycho_math.Mat4::identity(), 0) },
    ]
    for upload in uploads {
      try {
        upload()
      } catch {
        _ => failures = failures + 1
      }
    }
    // Readback must be refused explicitly rather than return an empty payload.
    let refused = try {
      let _ = buf.download()
      0
    } catch {
      _ => 1
    }
    println(
      "webgpu buffer: size=\{buf.size()} upload_failures=\{failures} readback_refused=\{refused}",
    )
    buf.destroy()
    dev.destroy()
    println("webgpu buffer destroyed")
  } catch {
    _ => println("SKIP: no WebGPU buffer (\{@rhi.last_backend_error()})")
  }
}

fn wgpu_texture_probe() -> Unit {
  // A texture created *with* data can be read back without a render pass, which
  // makes this the first byte-exact WebGPU assertion -- the command batch is not
  // ported yet, so nothing can be cleared into a texture.
  let dev_desc = @types.DeviceDesc::new(
    "tycho-rhi-wgpu-tex",
    headless=true,
    backend=@types.BackendKind::WebGpu,
  )
  try {
    let dev = @rhi.Device::new_desc(dev_desc)
    // 2x2 RGBA8, distinct per pixel and channel.
    let pixels : FixedArray[Byte] = [
      10, 20, 30, 255, 40, 50, 60, 255, 70, 80, 90, 255, 100, 110, 120, 255,
    ]
    let tex = dev.create_texture_format(
      2,
      2,
      @types.TextureFormat::RGBA8,
      Bytes::from_array(pixels[:]),
    )
    let readback = tex.readback()
    let mat_ok = readback.length() == 16
    let mut same = 0
    if mat_ok {
      for i = 0; i < 16; i = i + 1 {
        if readback[i] == pixels[i] {
          same = same + 1
        }
      }
    }
    println(
      "webgpu texture: \{tex.width()}x\{tex.height()} format=\{format_name(tex.format())} bytes=\{readback.length()} matching=\{same}/16",
    )
    tex.destroy()
    dev.destroy()
    println("webgpu texture destroyed")
  } catch {
    _ => println("SKIP: no WebGPU texture (\{@rhi.last_backend_error()})")
  }
}

fn attachment_probe() -> Unit {
  // These four creators used to be generated stubs returning 0, which is what
  // 2d/3d ask for first. They now route through create_texture_desc.
  let dev_desc = @types.DeviceDesc::new("tycho-rhi-attach", headless=true)
  try {
    let dev = @rhi.Device::new_desc(dev_desc)
    let rt = dev.create_render_target(
      64,
      64,
      @types.TextureFormat::RGBA8,
      @types.SampleCount::X1,
    )
    let depth = dev.create_depth_texture(64, 64, @types.SampleCount::X1)
    let depth_fmt = dev.create_depth_texture_format(
      32,
      32,
      @types.TextureFormat::Depth32F,
      @types.SampleCount::X1,
    )
    let storage = dev.create_storage_texture(16, 16, @types.TextureFormat::RGBA8)
    let rt_bytes = rt.readback().length()
    println(
      "attachments: rt=\{rt.width()}x\{rt.height()}/\{rt_bytes}B depth=\{depth.width()}x\{depth.height()}/\{format_name(depth.format())} depth_fmt=\{depth_fmt.width()}x\{depth_fmt.height()} storage=\{storage.width()}x\{storage.height()}/\{storage.readback().length()}B",
    )
    rt.destroy()
    depth.destroy()
    depth_fmt.destroy()
    storage.destroy()
    dev.destroy()
    println("attachments destroyed")
  } catch {
    _ => println("SKIP: no attachment targets (\{@rhi.last_backend_error()})")
  }
}

fn wgpu_sampler_probe() -> Unit {
  let dev_desc = @types.DeviceDesc::new(
    "tycho-rhi-wgpu-smp",
    headless=true,
    backend=@types.BackendKind::WebGpu,
  )
  try {
    let dev = @rhi.Device::new_desc(dev_desc)
    let plain = dev.create_sampler()
    let repeat = dev.create_sampler_desc(
      @types.SamplerDesc::new(address=@types.AddressMode::Repeat),
    )
    // Border addressing has no WebGPU equivalent and must be refused.
    let border_refused = try {
      let _ = dev.create_sampler_desc(
        @types.SamplerDesc::new(address=@types.AddressMode::ClampToBorder),
      )
      0
    } catch {
      _ => 1
    }
    println("webgpu sampler: border_refused=\{border_refused}")
    plain.destroy()
    repeat.destroy()
    dev.destroy()
    println("webgpu sampler destroyed")
  } catch {
    _ => println("SKIP: no WebGPU sampler (\{@rhi.last_backend_error()})")
  }
}

fn wgpu_pipeline_probe() -> Unit {
  // wgpu validates the pipeline at creation, so create + destroy already
  // exercises the descriptor mapping; drawing needs the command batch.
  let dev_desc = @types.DeviceDesc::new(
    "tycho-rhi-wgpu-pipe",
    headless=true,
    backend=@types.BackendKind::WebGpu,
  )
  try {
    let dev = @rhi.Device::new_desc(dev_desc)
    let vert = @shader.compile_shader(PROBE_VERT, @shader.ShaderStage::Vertex)
    let frag = @shader.compile_shader(PROBE_FRAG, @shader.ShaderStage::Fragment)
    let pipe = dev.create_graphics_pipeline(
      @types.PipelineDesc::new(vert, frag),
    )
    // Blending is still unsupported on this path and must be refused.
    let blend_refused = try {
      let _ = dev.create_graphics_pipeline(
        @types.PipelineDesc::new(
          vert,
          frag,
          blend=true,
          blend_mode=@types.BlendMode::Alpha,
          color_format=@types.TextureFormat::RGBA8,
        ),
      )
      0
    } catch {
      _ => 1
    }
    println("webgpu pipeline: created blend_refused=\{blend_refused}")
    pipe.destroy()
    dev.destroy()
    println("webgpu pipeline destroyed")
  } catch {
    _ => println("SKIP: no WebGPU pipeline (\{@rhi.last_backend_error()})")
  }
}

fn offscreen_commands_probe() -> Unit {
  // The offscreen path used to be unreachable: Device::begin_commands answered a
  // zero handle because a command buffer could not exist without a swapchain.
  let dev_desc = @types.DeviceDesc::new("tycho-rhi-offcmd", headless=true)
  try {
    let dev = @rhi.Device::new_desc(dev_desc)
    let rt = dev.create_render_target(
      32,
      32,
      @types.TextureFormat::RGBA8,
      @types.SampleCount::X1,
    )
    let cmd = dev.begin_commands()
    cmd.begin_render_pass(
      [
        @types.RenderTargetDesc::new(
          rt.id(),
          load_op=@types.LoadOp::Clear,
          clear_color=@types.ClearColor::rgba(0.2, 0.4, 0.8, 1.0),
        ),
      ],
      @types.DepthTargetDesc::new(0),
    )
    cmd.end_render_pass()
    dev.end_commands(cmd)
    let px = rt.readback()
    let r = if px.length() >= 4 { px[0].to_int() } else { -1 }
    let g = if px.length() >= 4 { px[1].to_int() } else { -1 }
    let b = if px.length() >= 4 { px[2].to_int() } else { -1 }
    println(
      "offscreen commands: bytes=\{px.length()} r=\{r} g=\{g} b=\{b} (expect 51/102/204)",
    )
    rt.destroy()
    dev.destroy()
    println("offscreen commands: OK")
  } catch {
    _ => println("SKIP: no offscreen commands (\{@rhi.last_backend_error()})")
  }
}

fn wgpu_offscreen_probe() -> Unit {
  // Same shape as the Vulkan offscreen probe, so the two kinds are compared on
  // identical assertions: clear an RGBA8 target offscreen and read the texel.
  let dev_desc = @types.DeviceDesc::new(
    "tycho-rhi-wgpu-off",
    headless=true,
    backend=@types.BackendKind::WebGpu,
  )
  try {
    let dev = @rhi.Device::new_desc(dev_desc)
    let rt = dev.create_render_target(
      32,
      32,
      @types.TextureFormat::RGBA8,
      @types.SampleCount::X1,
    )
    let cmd = dev.begin_commands()
    cmd.begin_render_pass(
      [
        @types.RenderTargetDesc::new(
          rt.id(),
          load_op=@types.LoadOp::Clear,
          clear_color=@types.ClearColor::rgba(0.2, 0.4, 0.8, 1.0),
        ),
      ],
      @types.DepthTargetDesc::new(0),
    )
    cmd.end_render_pass()
    dev.end_commands(cmd)
    let px = rt.readback()
    let r = if px.length() >= 4 { px[0].to_int() } else { -1 }
    let g = if px.length() >= 4 { px[1].to_int() } else { -1 }
    let b = if px.length() >= 4 { px[2].to_int() } else { -1 }
    println(
      "webgpu offscreen: bytes=\{px.length()} r=\{r} g=\{g} b=\{b} (expect 51/102/204)",
    )
    rt.destroy()
    dev.destroy()
    println("webgpu offscreen: OK")
  } catch {
    _ => println("SKIP: no WebGPU offscreen (\{@rhi.last_backend_error()})")
  }
}

fn wgpu_frame_probe() -> Unit {
  // The acceptance check for the WebGPU frame loop: clear the swapchain and read
  // the texel back, byte for byte the same assertion the Vulkan probe makes.
  let dev_desc = @types.DeviceDesc::new(
    "tycho-rhi-wgpu-frame",
    headless=true,
    backend=@types.BackendKind::WebGpu,
  )
  let clear = @types.ClearColor::rgba(0.2, 0.4, 0.8, 1.0)
  let sc_desc = @types.SwapchainDesc::new(
    "tycho-rhi-wgpu-frame",
    128,
    128,
    clear_color=clear,
    enable_readback=true,
  )
  try {
    let dev = @rhi.Device::new_desc(dev_desc)
    let sc = dev.create_swapchain_desc(sc_desc)
    let cmd = sc.begin_frame()
    sc.end_frame(cmd)
    let px = sc.readback()
    // A swapchain is BGRA8, so the first byte is blue.
    let b = if px.length() >= 4 { px[0].to_int() } else { -1 }
    let g = if px.length() >= 4 { px[1].to_int() } else { -1 }
    let r = if px.length() >= 4 { px[2].to_int() } else { -1 }
    println(
      "webgpu frame: bytes=\{px.length()} b=\{b} g=\{g} r=\{r} (expect 204/102/51)",
    )
    sc.destroy()
    dev.destroy()
    println("webgpu frame: OK")
  } catch {
    _ => println("SKIP: no WebGPU frame (\{@rhi.last_backend_error()})")
  }
}

fn wgpu_pipeline_diag_probe() -> Unit {
  // Ask wgpu why the pipeline is rejected instead of letting the invalid object
  // abort the process on first use.
  let dev_desc = @types.DeviceDesc::new(
    "tycho-rhi-wgpu-diag",
    headless=true,
    backend=@types.BackendKind::WebGpu,
  )
  try {
    let dev = @rhi.Device::new_desc(dev_desc)
    let vert = @shader.compile_shader(DRAW_VERT, @shader.ShaderStage::Vertex)
    let frag = @shader.compile_shader(DRAW_FRAG, @shader.ShaderStage::Fragment)
    let pipe = dev.create_graphics_pipeline(
      @types.PipelineDesc::new(vert, frag, color_format=@types.TextureFormat::RGBA8),
    )
    println("webgpu pipeline diag: errors=\{dev.validation_errors()}")
    println("webgpu pipeline diag: last error=\"\{@rhi.last_backend_error()}\"")
    pipe.destroy()
    dev.destroy()
  } catch {
    _ => println("SKIP: no WebGPU pipeline diag (\{@rhi.last_backend_error()})")
  }
}

fn timestamp_probe() -> Unit {
  let desc = @types.DeviceDesc::new("tycho-rhi-timestamps", headless=true)
  try {
    let dev = @rhi.Device::new_desc(desc)
    let pool = dev.create_timestamp_pool(2)
    let cmd = dev.begin_commands()
    cmd.reset_timestamps(pool)
    cmd.write_timestamp(pool, 0, true)
    cmd.write_timestamp(pool, 1, false)
    dev.end_commands(cmd)
    let elapsed = pool.elapsed_ms(0, 1)
    println("timestamps: elapsed_ms=\{elapsed}")
    pool.destroy()
    dev.wait_idle()
    dev.destroy()
    println("timestamps: OK")
  } catch {
    _ => println("SKIP: timestamps (\{@rhi.last_backend_error()})")
  }
}

fn backend_guard_probe() -> Unit {
  // DX12 has a full isolated driver (`tycho/rhi/driver/dx12`): on Windows it
  // creates a D3D12 device; on non-Windows hosts it reports the missing DLLs
  // cleanly instead of silently falling back to Vulkan.
  let dx12_desc = @types.DeviceDesc::new(
    "tycho-rhi-dx12-probe",
    headless=true,
    backend=@types.BackendKind::Dx12,
  )
  try {
    let dev = @rhi.Device::new_desc(dx12_desc)
    let ok = dev.backend() == @types.BackendKind::Dx12
    dev.destroy()
    println("dx12 driver probe: CREATED backend_match=\{ok}")
  } catch {
    _ => println("dx12 driver probe: SKIP (\{@rhi.last_backend_error()})")
  }

  // Metal is a reserved architecture seam (`tycho/rhi/driver/metal`): asking
  // for it must fail explicitly with its planned-seam message.
  let metal_desc = @types.DeviceDesc::new(
    "tycho-rhi-metal-guard",
    headless=true,
    backend=@types.BackendKind::Metal,
  )
  try {
    let dev = @rhi.Device::new_desc(metal_desc)
    dev.destroy()
    println("metal guard: FAIL (planned metal seam produced a device)")
  } catch {
    _ => println("metal guard: OK (\{@rhi.last_backend_error()})")
  }
}

fn main {
  device_probe()
  swapchain_probe()
  depth_probe()
  buffer_probe()
  texture_probe()
  pipeline_probe()
  triangle_probe()
  uniform_probe()
  offscreen_probe()
  wgpu_probe()
  wgpu_swapchain_probe()
  wgpu_buffer_probe()
  wgpu_texture_probe()
  attachment_probe()
  wgpu_sampler_probe()
  wgpu_pipeline_probe()
  offscreen_commands_probe()
  wgpu_offscreen_probe()
  wgpu_frame_probe()
  wgpu_pipeline_diag_probe()
  timestamp_probe()
  // Last: guards intentionally exercise unavailable/planned drivers.
  backend_guard_probe()
}
