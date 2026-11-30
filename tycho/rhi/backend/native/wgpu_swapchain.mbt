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
  mut width : Int
  mut height : Int
  format : @types.TextureFormat
  present_mode : @wgpu.PresentMode
  clear_color : @types.ClearColor
  has_depth : Bool
  depth_format : @types.TextureFormat
  enable_readback : Bool
  mut pixels : FixedArray[Byte]?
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
      pixels: None,
    },
  )
}

fn destroy_wgpu_swapchain(state : WgpuSwapState) -> Unit {
  let _ = state.device.wait_idle()
  state.surface.destroy()
  @win.destroy(state.window)
}

// ---------------------------------------------------------------- frame loop

// The back buffer has to be read back before `present`: after the present the
// acquired texture is no longer valid, which is the ordering the legacy backend
// also had to respect.
fn begin_wgpu_frame(sc : WgpuSwapState) -> UInt64 {
  let list = try {
    sc.device.create_command_list()
  } catch {
    e => {
      set_error(wgpu_error_text("creating a WebGPU command list", e))
      return (0 : UInt64)
    }
  }
  let target = try {
    sc.surface.acquire(sc.device)
  } catch {
    e => {
      list.destroy()
      set_error(wgpu_error_text("acquiring the WebGPU back buffer", e))
      return (0 : UInt64)
    }
  }
  let cmd = store_wgpu_frame_cmd(sc.device, list, target)
  match peek_native_cmd(cmd) {
    Some(Wgpu(c)) =>
      wgpu_begin_pass_on(c, target, @types.LoadOp::Clear, sc.clear_color, None, None)
    Some(Vk(_)) | None => ()
  }
  cmd
}

fn end_wgpu_frame(sc : WgpuSwapState, cmd_id : UInt64) -> Int32 {
  let c = match peek_native_cmd(cmd_id) {
    Some(Wgpu(c)) => c
    Some(Vk(_)) | None => {
      set_error("end_frame: unknown WebGPU command id")
      return (-1 : Int32)
    }
  }
  let target = match take_wgpu_frame_target(c) {
    Some(target) => target
    None => {
      set_error("no WebGPU back buffer is acquired for this frame")
      return (-1 : Int32)
    }
  }
  let code = finish_wgpu_commands(c)
  if code != 0 {
    target.destroy()
    return code
  }
  g_cmds.val[cmd_id.to_int() - 1] = None
  if sc.enable_readback {
    sc.pixels = Some(
      readback_wgpu_texture(
        {
          tex: target,
          device: sc.device,
          width: sc.width,
          height: sc.height,
          format: sc.format,
          is_depth: false,
          samples: 1,
        },
      ),
    )
  }
  target.destroy()
  try {
    sc.surface.present()
  } catch {
    e => {
      set_error(wgpu_error_text("presenting the WebGPU frame", e))
      return (-1 : Int32)
    }
  }
  (0 : Int32)
}

fn readback_wgpu_swapchain(sc : WgpuSwapState) -> FixedArray[Byte] {
  match sc.pixels {
    Some(pixels) => pixels
    None => FixedArray::make(0, (0 : Byte))
  }
}

fn sync_wgpu_swapchain_size(sc : WgpuSwapState) -> Int32 {
  let (width, height) = @win.framebuffer_size(sc.window)
  if width <= 0 || height <= 0 || (width == sc.width && height == sc.height) {
    return (0 : Int32)
  }
  try {
    sc.surface.configure(
      sc.device,
      width,
      height,
      wgpu_format_of(sc.format),
      present_mode=sc.present_mode,
      copy_src=sc.enable_readback,
    )
  } catch {
    e => {
      set_error(wgpu_error_text("reconfiguring the WebGPU surface", e))
      return (-1 : Int32)
    }
  }
  sc.width = width
  sc.height = height
  (0 : Int32)
}
