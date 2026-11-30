// Native backend — WebGPU surface / swapchain batch.
//
// A wgpu surface hangs off the *device* (`Surface::create(device, platform, ...)`),
// so unlike the Vulkan path there is no instance-level registry to thread
// through: the surface is as per-handle as a Vulkan one. That settles the open
// question in the coverage spike (risk 2) — no process-wide singleton needed.
//
// This batch covers creation, configuration, metadata and destruction. The frame
// loop (acquire / submit / present / readback) is the next batch, so those entry
// points still answer with the Vulkan-only error.

priv struct WgpuSwapState {
  device : @wgpu.Device
  surface : @wgpu.Surface
  window : UInt64
  window_id : UInt64
  width : Int
  height : Int
  format : @types.TextureFormat
  present_mode : @wgpu.PresentMode
  clear_color : @types.ClearColor
  has_depth : Bool
  depth_format : @types.TextureFormat
  enable_readback : Bool
}

fn wgpu_platform() -> @wgpu.Platform {
  match @win.platform() {
    @win.Platform::Windows => @wgpu.Platform::Windows
    @win.Platform::MacOS => @wgpu.Platform::MacOS
    @win.Platform::Linux => @wgpu.Platform::Linux
  }
}

fn wgpu_present_mode_of(mode : @types.PresentMode) -> @wgpu.PresentMode {
  match mode {
    @types.PresentMode::Fifo => @wgpu.PresentMode::Fifo
    @types.PresentMode::Mailbox => @wgpu.PresentMode::Mailbox
    @types.PresentMode::Immediate => @wgpu.PresentMode::Immediate
  }
}

fn wgpu_format_of(format : @types.TextureFormat) -> @wgpu.TextureFormat {
  match format {
    @types.TextureFormat::RGBA8 => @wgpu.TextureFormat::RGBA8
    @types.TextureFormat::BGRA8 => @wgpu.TextureFormat::BGRA8
    @types.TextureFormat::RGBA8Srgb => @wgpu.TextureFormat::RGBA8Srgb
    @types.TextureFormat::BGRA8Srgb => @wgpu.TextureFormat::BGRA8Srgb
    @types.TextureFormat::RGBA16F => @wgpu.TextureFormat::RGBA16F
    @types.TextureFormat::RG16F => @wgpu.TextureFormat::RG16F
    @types.TextureFormat::R8 => @wgpu.TextureFormat::R8
    @types.TextureFormat::RGBA32F => @wgpu.TextureFormat::RGBA32F
    @types.TextureFormat::Depth32F => @wgpu.TextureFormat::Depth32F
    @types.TextureFormat::Depth24Stencil8 => @wgpu.TextureFormat::Depth24Stencil8
  }
}

fn wgpu_format_rhi(format : @wgpu.TextureFormat) -> @types.TextureFormat {
  match format {
    @wgpu.TextureFormat::RGBA8 => @types.TextureFormat::RGBA8
    @wgpu.TextureFormat::BGRA8 => @types.TextureFormat::BGRA8
    @wgpu.TextureFormat::RGBA8Srgb => @types.TextureFormat::RGBA8Srgb
    @wgpu.TextureFormat::BGRA8Srgb => @types.TextureFormat::BGRA8Srgb
    @wgpu.TextureFormat::RGBA16F => @types.TextureFormat::RGBA16F
    @wgpu.TextureFormat::RG16F => @types.TextureFormat::RG16F
    @wgpu.TextureFormat::R8 => @types.TextureFormat::R8
    @wgpu.TextureFormat::RGBA32F => @types.TextureFormat::RGBA32F
    @wgpu.TextureFormat::Depth32F => @types.TextureFormat::Depth32F
    @wgpu.TextureFormat::Depth24Stencil8 => @types.TextureFormat::Depth24Stencil8
  }
}

fn create_wgpu_swapchain(
  state : WgpuDeviceState,
  desc : @types.SwapchainDesc,
) -> UInt64 {
  let window = @win.create(desc.width, desc.height, desc.title)
  if window == (0 : UInt64) {
    set_error("no native window for the WebGPU surface")
    return (0 : UInt64)
  }
  let surface = try {
    @wgpu.Surface::create(
      state.device,
      wgpu_platform(),
      @win.is_wayland(),
      @win.native_display(window),
      @win.native_handle(window),
    )
  } catch {
    e => {
      @win.destroy(window)
      set_error(wgpu_error_text("creating the WebGPU surface", e))
      return (0 : UInt64)
    }
  }
  // WebGPU surfaces advertise what they accept, so ask instead of assuming:
  // X11/Vulkan commonly prefers BGRA8, Metal RGBA8.
  let format = wgpu_format_rhi(surface.preferred_format(@wgpu.TextureFormat::RGBA8))
  let present_mode = wgpu_present_mode_of(desc.present_mode)
  try {
    surface.configure(
      state.device,
      desc.width,
      desc.height,
      wgpu_format_of(format),
      present_mode~,
      copy_src=desc.enable_readback,
    )
  } catch {
    e => {
      surface.destroy()
      @win.destroy(window)
      set_error(wgpu_error_text("configuring the WebGPU surface", e))
      return (0 : UInt64)
    }
  }
  store_wgpu_swap(
    {
      device: state.device,
      surface,
      window,
      window_id: (0 : UInt64),
      width: desc.width,
      height: desc.height,
      format,
      present_mode,
      clear_color: desc.clear_color,
      has_depth: desc.depth,
      depth_format: desc.depth_format,
      enable_readback: desc.enable_readback,
    },
  )
}

fn destroy_wgpu_swapchain(state : WgpuSwapState) -> Unit {
  let _ = state.device.wait_idle()
  state.surface.destroy()
  @win.destroy(state.window)
}
