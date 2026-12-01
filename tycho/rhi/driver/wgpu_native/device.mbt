// Native WebGPU driver (`wgpu-native` / Dawn) — state and conversions.

priv struct WgpuDeviceState {
  device : @wgpu.Device
  caps : @types.DeviceCapabilities
}

priv struct WgpuBufferState {
  buffer : @wgpu.Buffer
  size : Int
}

priv struct WgpuTextureState {
  tex : @wgpu.Texture
  device : @wgpu.Device
  width : Int
  height : Int
  format : @types.TextureFormat
  is_depth : Bool
  samples : Int
}

priv struct WgpuSamplerState {
  sampler : @wgpu.Sampler
}

priv struct WgpuPipelineState {
  pipe : @wgpu.Pipeline
  push_binding : Int
  push_bytes : Int
  strides : FixedArray[Int]
  uniform_bindings : FixedArray[Int]
  texture_bindings : FixedArray[Int]
  texture_slots : Int
}

priv struct WgpuSwapState {
  device : WgpuDeviceState
  surface : @wgpu.Surface
  /// `0` when created over an externally owned surface (`SwapchainDesc.external_surface`).
  window : UInt64
  mut width : Int
  mut height : Int
  format : @types.TextureFormat
  present_mode : @wgpu.PresentMode
  clear_color : @types.ClearColor
  depth_format : @types.TextureFormat?
  mut depth : @wgpu.Texture?
  enable_readback : Bool
  mut pixels : FixedArray[Byte]?
}

priv struct WgpuCmdState {
  device : @wgpu.Device
  mut list : @wgpu.CommandList?
  mut bound : WgpuPipelineState?
  mut in_pass : Bool
  pending_uniforms : Array[(Int, @wgpu.Buffer, Int, Int)]
  pending_textures : Array[(Int, @wgpu.Texture, Int, @wgpu.Sampler)]
  transient_buffers : Array[@wgpu.Buffer]
  mut bind_group : @wgpu.BindGroup?
  mut target : @wgpu.Texture?
  mut error : String?
}

///|
pub struct WgpuNativeDriver {
  priv mut err : String
  priv devices : @driver.SlotTable[WgpuDeviceState]
  priv buffers : @driver.SlotTable[WgpuBufferState]
  priv textures : @driver.SlotTable[WgpuTextureState]
  priv samplers : @driver.SlotTable[WgpuSamplerState]
  priv pipelines : @driver.SlotTable[WgpuPipelineState]
  priv swaps : @driver.SlotTable[WgpuSwapState]
  priv cmds : @driver.SlotTable[WgpuCmdState]
}

///|
pub fn WgpuNativeDriver::new() -> WgpuNativeDriver {
  {
    err: "",
    devices: @driver.SlotTable::new(),
    buffers: @driver.SlotTable::new(),
    textures: @driver.SlotTable::new(),
    samplers: @driver.SlotTable::new(),
    pipelines: @driver.SlotTable::new(),
    swaps: @driver.SlotTable::new(),
    cmds: @driver.SlotTable::new(),
  }
}

fn wgpu_error_text(what : String, error : @wgpu.WgpuError) -> String {
  "\{what} failed: \{error}"
}

fn WgpuNativeDriver::fail(self : WgpuNativeDriver, msg : String) -> Unit {
  self.err = msg
}

fn wgpu_platform() -> @wgpu.Platform {
  match @win.platform() {
    @win.Platform::Windows => @wgpu.Platform::Windows
    @win.Platform::MacOS => @wgpu.Platform::MacOS
    // Android is refused in create_device before this is reached; wgpu-native
    // has no Android platform variant.
    _ => @wgpu.Platform::Linux
  }
}

fn WgpuNativeDriver::create_device(
  self : WgpuNativeDriver,
  desc : @types.DeviceDesc,
) -> UInt64 {
  if @win.platform() == @win.Platform::Android {
    self.fail(
      "the WebGPU-native backend does not support Android; use the Vulkan backend",
    )
    return (0 : UInt64)
  }
  if !@wgpu.available() {
    self.fail(
      "the WebGPU backend needs libwgpu_native or libwebgpu_dawn: \{@wgpu.last_error()}",
    )
    return (0 : UInt64)
  }
  let device = try {
    @wgpu.Device::create(desc.app_name, validation=desc.validation)
  } catch {
    e => {
      self.fail(wgpu_error_text("creating the WebGPU device", e))
      return (0 : UInt64)
    }
  }
  let caps : @types.DeviceCapabilities = {
    device_name: device.adapter_name(),
    is_discrete: true,
    api_version: (0 : UInt32),
    driver_version: (0 : UInt32),
    max_image_dimension_2d: device.max_texture_dimension_2d(),
    max_framebuffer_samples: 4,
    max_sampler_anisotropy: (16.0 : Float),
    min_uniform_buffer_offset_alignment: device.min_uniform_buffer_offset_alignment(),
    supports_anisotropy: true,
    supports_indirect_draw: false,
    supports_bindless: false,
    supports_mesh_shader: false,
    supports_ray_query: false,
  }
  self.devices.insert({ device, caps })
}
