// Native WebGPU driver (`wgpu-native` / Dawn) — state and device lifecycle.

priv struct WgpuDeviceState {
  device : @wgpu.Device
  caps : @types.DeviceCapabilities
  mut default_sampler : @wgpu.Sampler?
  blit_cache : Map[String, (@wgpu.Pipeline, @wgpu.Sampler)]
}

priv struct WgpuBufferState {
  device : @wgpu.Device
  buffer : @wgpu.Buffer
  size : Int
}

priv struct WgpuTextureState {
  tex : @wgpu.Texture
  device : @wgpu.Device
  width : Int
  height : Int
  layers : Int
  mip_levels : Int
  format : @types.TextureFormat
  is_depth : Bool
  samples : Int
}

priv struct WgpuSamplerState {
  sampler : @wgpu.Sampler
}

priv struct WgpuBindlessState {
  heap : @wgpu.BindlessHeap
}

priv struct WgpuFenceState {
  device : @wgpu.Device
  mut signaled : Bool
}

priv struct WgpuTimestampPoolState {
  pool : @wgpu.QueryPool
  count : Int
}

priv struct WgpuPipelineState {
  pipe : @wgpu.Pipeline
  is_compute : Bool
  plan : @wgpu_common.BindingPlan
  storage_bindings : FixedArray[Int]
  storage_image_bindings : FixedArray[Int]
  /// Exact set of `@group(0)` binding indices declared in the shader's WGSL.
  declared_bindings : Map[Int, Bool]
  has_bindless : Bool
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
  dev : WgpuDeviceState
  mut list : @wgpu.CommandList?
  mut bound : WgpuPipelineState?
  mut bound_id : UInt64
  mut cbound : WgpuPipelineState?
  mut cbound_id : UInt64
  mut in_pass : Bool
  mut in_compute : Bool
  rbinds : Map[Int, @wgpu.BindEntry]
  mut rbinds_dirty : Bool
  cbinds : Map[Int, @wgpu.BindEntry]
  mut cbinds_dirty : Bool
  mut pending_bindless : (@wgpu.BindlessHeap, Int)?
  push_shadow : FixedArray[Byte]
  transient_buffers : Array[@wgpu.Buffer]
  transient_groups : Array[@wgpu.BindGroup]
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
  priv bindless : @driver.SlotTable[WgpuBindlessState]
  priv fences : @driver.SlotTable[WgpuFenceState]
  priv timestamps : @driver.SlotTable[WgpuTimestampPoolState]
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
    bindless: @driver.SlotTable::new(),
    fences: @driver.SlotTable::new(),
    timestamps: @driver.SlotTable::new(),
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
    _ => @wgpu.Platform::Linux
  }
}

fn WgpuNativeDriver::ensure_default_sampler(
  self : WgpuNativeDriver,
  dev : WgpuDeviceState,
) -> @wgpu.Sampler? {
  match dev.default_sampler {
    Some(s) => Some(s)
    None =>
      try {
        let s = dev.device.create_sampler()
        dev.default_sampler = Some(s)
        Some(s)
      } catch {
        e => {
          self.fail(wgpu_error_text("creating default WebGPU sampler", e))
          None
        }
      }
  }
}

fn WgpuNativeDriver::destroy_device_impl(
  self : WgpuNativeDriver,
  id : UInt64,
) -> Unit {
  match self.devices.remove(id) {
    Some(state) => {
      let _ = state.device.wait_idle()
      match state.default_sampler {
        Some(s) => s.destroy()
        None => ()
      }
      state.blit_cache.each(fn(_k, pair) {
        let (p, s) = pair
        p.destroy()
        s.destroy()
      })
      state.blit_cache.clear()
      state.device.destroy()
    }
    None => ()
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
    is_discrete: device.is_discrete(),
    api_version: (0 : UInt32),
    driver_version: (0 : UInt32),
    max_image_dimension_2d: device.max_texture_dimension_2d(),
    max_framebuffer_samples: 4,
    max_sampler_anisotropy: (16.0 : Float),
    min_uniform_buffer_offset_alignment: device.min_uniform_buffer_offset_alignment(),
    supports_anisotropy: true,
    // Report honest indirect-draw capability (drawIndirect/drawIndexedIndirect
    // is core WebGPU, and non-zero firstInstance requires IndirectFirstInstance).
    supports_indirect_draw: device.supports_indirect_first_instance(),
    supports_bindless: device.supports_bindless(),
    supports_mesh_shader: false,
    // WebGPU core does not standardize hardware ray queries; report honestly.
    supports_ray_query: false,
  }
  self.devices.insert(
    { device, caps, default_sampler: None, blit_cache: Map([]) },
  )
}
