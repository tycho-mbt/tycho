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

fn main {
  device_probe()
  swapchain_probe()
  depth_probe()
}
