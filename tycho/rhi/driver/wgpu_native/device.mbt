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

fn is_depth_format(fmt : @types.TextureFormat) -> Bool {
  match fmt {
    @types.TextureFormat::Depth32F | @types.TextureFormat::Depth24Stencil8 => true
    _ => false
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

fn wgpu_present_mode_of(mode : @types.PresentMode) -> @wgpu.PresentMode {
  match mode {
    @types.PresentMode::Fifo => @wgpu.PresentMode::Fifo
    @types.PresentMode::Mailbox => @wgpu.PresentMode::Mailbox
    @types.PresentMode::Immediate => @wgpu.PresentMode::Immediate
  }
}

fn wgpu_buffer_usage(usage : @types.BufferUsage) -> @wgpu.BufferUsage {
  let mut out = @wgpu.BufferUsage::none()
  if usage.contains(@types.BufferUsage::vertex()) {
    out = out.combine(@wgpu.BufferUsage::vertex())
  }
  if usage.contains(@types.BufferUsage::index()) {
    out = out.combine(@wgpu.BufferUsage::index())
  }
  if usage.contains(@types.BufferUsage::uniform()) {
    out = out.combine(@wgpu.BufferUsage::uniform())
  }
  if usage.contains(@types.BufferUsage::storage()) {
    out = out.combine(@wgpu.BufferUsage::storage())
  }
  if usage.contains(@types.BufferUsage::indirect()) {
    out = out.combine(@wgpu.BufferUsage::indirect())
  }
  if usage.contains(@types.BufferUsage::copy_src()) {
    out = out.combine(@wgpu.BufferUsage::copy_src())
  }
  if usage.contains(@types.BufferUsage::copy_dst()) {
    out = out.combine(@wgpu.BufferUsage::copy_dst())
  }
  out
}

fn wgpu_texture_usage(usage : @types.TextureUsage) -> @wgpu.TextureUsage {
  let mut out = @wgpu.TextureUsage::none()
  if usage.contains(@types.TextureUsage::render_attachment()) {
    out = out.combine(@wgpu.TextureUsage::render_attachment())
  }
  if usage.contains(@types.TextureUsage::copy_src()) {
    out = out.combine(@wgpu.TextureUsage::copy_src())
  }
  if usage.contains(@types.TextureUsage::copy_dst()) {
    out = out.combine(@wgpu.TextureUsage::copy_dst())
  }
  if usage.contains(@types.TextureUsage::sampled()) {
    out = out.combine(@wgpu.TextureUsage::sampled())
  }
  if usage.contains(@types.TextureUsage::storage()) {
    out = out.combine(@wgpu.TextureUsage::storage())
  }
  out
}

fn wgpu_filter(filter : @types.Filter) -> @wgpu.Filter {
  match filter {
    @types.Filter::Nearest => @wgpu.Filter::Nearest
    @types.Filter::Linear => @wgpu.Filter::Linear
  }
}

fn wgpu_compare_op(op : @types.CompareOp) -> @wgpu.CompareOp {
  match op {
    @types.CompareOp::Never => @wgpu.CompareOp::Never
    @types.CompareOp::Less => @wgpu.CompareOp::Less
    @types.CompareOp::Equal => @wgpu.CompareOp::Equal
    @types.CompareOp::LessEqual => @wgpu.CompareOp::LessEqual
    @types.CompareOp::Greater => @wgpu.CompareOp::Greater
    @types.CompareOp::NotEqual => @wgpu.CompareOp::NotEqual
    @types.CompareOp::GreaterEqual => @wgpu.CompareOp::GreaterEqual
    @types.CompareOp::Always => @wgpu.CompareOp::Always
  }
}

fn wgpu_vertex_format(format : @types.VertexFormat) -> @wgpu.VertexFormat {
  match format {
    @types.VertexFormat::Float2 => @wgpu.VertexFormat::Float2
    @types.VertexFormat::Float3 => @wgpu.VertexFormat::Float3
    @types.VertexFormat::Float4 => @wgpu.VertexFormat::Float4
    @types.VertexFormat::Float1 => @wgpu.VertexFormat::Float1
    @types.VertexFormat::Int1 => @wgpu.VertexFormat::Int1
    @types.VertexFormat::Uint1 => @wgpu.VertexFormat::Uint1
    @types.VertexFormat::Unorm8x4 => @wgpu.VertexFormat::Unorm8x4
    @types.VertexFormat::Uint16x4 => @wgpu.VertexFormat::Uint16x4
  }
}

fn wgpu_step_mode(mode : @types.VertexStepMode) -> @wgpu.StepMode {
  match mode {
    @types.VertexStepMode::Vertex => @wgpu.StepMode::Vertex
    @types.VertexStepMode::Instance => @wgpu.StepMode::Instance
  }
}

fn wgpu_topology(topology : @types.PrimitiveTopology) -> @wgpu.Topology {
  match topology {
    @types.PrimitiveTopology::TriangleList => @wgpu.Topology::TriangleList
    @types.PrimitiveTopology::TriangleStrip => @wgpu.Topology::TriangleStrip
    @types.PrimitiveTopology::LineList => @wgpu.Topology::LineList
    @types.PrimitiveTopology::LineStrip => @wgpu.Topology::LineStrip
    @types.PrimitiveTopology::PointList => @wgpu.Topology::PointList
  }
}

fn wgpu_platform() -> @wgpu.Platform {
  match @win.platform() {
    @win.Platform::Windows => @wgpu.Platform::Windows
    @win.Platform::MacOS => @wgpu.Platform::MacOS
    @win.Platform::Linux => @wgpu.Platform::Linux
  }
}

fn WgpuNativeDriver::create_device(
  self : WgpuNativeDriver,
  desc : @types.DeviceDesc,
) -> UInt64 {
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
