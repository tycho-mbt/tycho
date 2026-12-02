// Isolated Apple Metal driver — state types, format codes, MSL metadata
// reflection parser, and device lifecycle.

priv struct MtlDeviceState {
  device : @mtl.Device
  caps : @mtl.DeviceCaps
}

priv struct MtlMeta {
  local_x : Int
  local_y : Int
  local_z : Int
  ubos : Array[Int]
  ssbos : Array[Int]
  texs : Array[Int]
  rwtexs : Array[Int]
  has_push : Bool
  has_bindless : Bool
}

priv enum MtlPipeKind {
  // (pipe, ubo_regs, tex_regs, storage_regs, storage_img_regs, has_bindless)
  Graphics(@mtl.RenderPipeline, Array[Int], Array[Int], Array[Int], Array[Int], Bool)
  // (pipe, ubo_regs, storage_regs, storage_img_regs)
  Compute(@mtl.ComputePipeline, Array[Int], Array[Int], Array[Int])
}

priv struct MtlPipelineState {
  kind : MtlPipeKind
}

priv struct MtlBufferState {
  device : @mtl.Device
  buffer : @mtl.Buffer
  size : Int
}

priv struct MtlTextureState {
  device : @mtl.Device
  tex : @mtl.Texture
  width : Int
  height : Int
  format : @types.TextureFormat
  is_depth : Bool
  mip_levels : Int
  layers : Int
}

priv struct MtlSamplerState {
  sampler : @mtl.Sampler
}

priv struct MtlSwapchainState {
  device : @mtl.Device
  swapchain : @mtl.Swapchain
  window : UInt64
  mut width : Int
  mut height : Int
  has_depth : Bool
  depth_format : @types.TextureFormat
  clear : @types.ClearColor
  enable_readback : Bool
}

priv struct MtlCommandState {
  device : @mtl.Device
  cmd : @mtl.CommandBuffer
  mut bound : MtlPipelineState?
  error : String?
}

priv struct MtlTimestampPoolState {
  pool : @mtl.TimestampPool
  count : Int
}

priv struct MtlFenceState {
  fence : @mtl.Fence
}

priv struct MtlBindlessState {
  heap : @mtl.BindlessHeap
}

///|
pub struct MetalDriver {
  priv mut err : String
  priv devices : @driver.SlotTable[MtlDeviceState]
  priv buffers : @driver.SlotTable[MtlBufferState]
  priv textures : @driver.SlotTable[MtlTextureState]
  priv samplers : @driver.SlotTable[MtlSamplerState]
  priv pipelines : @driver.SlotTable[MtlPipelineState]
  priv swaps : @driver.SlotTable[MtlSwapchainState]
  priv cmds : @driver.SlotTable[MtlCommandState]
  priv timestamps : @driver.SlotTable[MtlTimestampPoolState]
  priv fences : @driver.SlotTable[MtlFenceState]
  priv bindless : @driver.SlotTable[MtlBindlessState]
}

///|
pub fn MetalDriver::new() -> MetalDriver {
  {
    err: "",
    devices: @driver.SlotTable::new(),
    buffers: @driver.SlotTable::new(),
    textures: @driver.SlotTable::new(),
    samplers: @driver.SlotTable::new(),
    pipelines: @driver.SlotTable::new(),
    swaps: @driver.SlotTable::new(),
    cmds: @driver.SlotTable::new(),
    timestamps: @driver.SlotTable::new(),
    fences: @driver.SlotTable::new(),
    bindless: @driver.SlotTable::new(),
  }
}

fn MetalDriver::fail(self : MetalDriver, msg : String) -> Unit {
  let detail = @mtl.last_error()
  if detail.length() > 0 && !msg.contains(detail) {
    self.err = "\{msg} (\{detail})"
  } else {
    self.err = msg
  }
}

fn mtl_format_code(format : @types.TextureFormat) -> Int {
  match format {
    @types.TextureFormat::RGBA8 => 0
    @types.TextureFormat::BGRA8 => 1
    @types.TextureFormat::RGBA8Srgb => 2
    @types.TextureFormat::BGRA8Srgb => 3
    @types.TextureFormat::RGBA16F => 4
    @types.TextureFormat::RG16F => 5
    @types.TextureFormat::R8 => 6
    @types.TextureFormat::RGBA32F => 7
    @types.TextureFormat::Depth32F => 8
    @types.TextureFormat::Depth24Stencil8 => 9
  }
}

fn mtl_format_bpp(format : @types.TextureFormat) -> Int {
  match format {
    @types.TextureFormat::R8 => 1
    @types.TextureFormat::RGBA8
    | @types.TextureFormat::BGRA8
    | @types.TextureFormat::RGBA8Srgb
    | @types.TextureFormat::BGRA8Srgb
    | @types.TextureFormat::RG16F
    | @types.TextureFormat::Depth32F
    | @types.TextureFormat::Depth24Stencil8 => 4
    @types.TextureFormat::RGBA16F => 8
    @types.TextureFormat::RGBA32F => 16
  }
}

fn is_depth_format(format : @types.TextureFormat) -> Bool {
  match format {
    @types.TextureFormat::Depth32F | @types.TextureFormat::Depth24Stencil8 =>
      true
    _ => false
  }
}

fn mtl_compare_code(op : @types.CompareOp) -> Int {
  match op {
    @types.CompareOp::Never => 0
    @types.CompareOp::Less => 1
    @types.CompareOp::Equal => 2
    @types.CompareOp::LessEqual => 3
    @types.CompareOp::Greater => 4
    @types.CompareOp::NotEqual => 5
    @types.CompareOp::GreaterEqual => 6
    @types.CompareOp::Always => 7
  }
}

fn mtl_stencil_op_code(op : @types.StencilOp) -> Int {
  match op {
    @types.StencilOp::Keep => 0
    @types.StencilOp::Zero => 1
    @types.StencilOp::Replace => 2
    @types.StencilOp::IncrementAndClamp => 3
    @types.StencilOp::DecrementAndClamp => 4
    @types.StencilOp::Invert => 5
    @types.StencilOp::IncrementAndWrap => 6
    @types.StencilOp::DecrementAndWrap => 7
  }
}

fn mtl_blend_factor_code(f : @types.BlendFactor) -> Int {
  match f {
    @types.BlendFactor::Zero => 0
    @types.BlendFactor::One => 1
    @types.BlendFactor::SrcColor => 2
    @types.BlendFactor::OneMinusSrcColor => 3
    @types.BlendFactor::DstColor => 4
    @types.BlendFactor::OneMinusDstColor => 5
    @types.BlendFactor::SrcAlpha => 6
    @types.BlendFactor::OneMinusSrcAlpha => 7
    @types.BlendFactor::DstAlpha => 8
    @types.BlendFactor::OneMinusDstAlpha => 9
  }
}

fn mtl_blend_op_code(op : @types.BlendOp) -> Int {
  match op {
    @types.BlendOp::Add => 0
    @types.BlendOp::Subtract => 1
    @types.BlendOp::ReverseSubtract => 2
    @types.BlendOp::Min => 3
    @types.BlendOp::Max => 4
  }
}

fn mtl_load_op_code(op : @types.LoadOp) -> Int {
  match op {
    @types.LoadOp::Clear => 0
    @types.LoadOp::Load => 1
    @types.LoadOp::DontCare => 2
  }
}

fn mtl_store_op_code(op : @types.StoreOp) -> Int {
  match op {
    @types.StoreOp::Store => 0
    @types.StoreOp::DontCare => 1
  }
}

fn mtl_address_mode_code(m : @types.AddressMode) -> Int {
  match m {
    @types.AddressMode::Repeat => 0
    @types.AddressMode::ClampToEdge => 2
    @types.AddressMode::ClampToBorder => 3
  }
}

fn mtl_vertex_format_code(f : @types.VertexFormat) -> Int {
  match f {
    @types.VertexFormat::Float1 => 0
    @types.VertexFormat::Float2 => 1
    @types.VertexFormat::Float3 => 2
    @types.VertexFormat::Float4 => 3
    @types.VertexFormat::Uint1 => 4
    @types.VertexFormat::Int1 => 7
    @types.VertexFormat::Unorm8x4 => 10
    @types.VertexFormat::Uint16x4 => 14
  }
}

// Parse first line `// TYCHO_MSL_META {"local_size":[x,y,z],"push":0|1,"ubos":[...],"ssbos":[...],"texs":[...],"rwtexs":[...],"accels":[...],"bindless":0|1}`.
fn extract_first_line(words : FixedArray[UInt32]) -> String {
  let sb = StringBuilder::new()
  let n = words.length()
  let limit = if n > 128 { 128 } else { n }
  for i = 0; i < limit; i = i + 1 {
    let w = words[i]
    for s = 0; s < 4; s = s + 1 {
      let b = ((w >> (s * 8)) & (0xFF : UInt32)).reinterpret_as_int()
      if b == 0 || b == 10 || b == 13 {
        return sb.to_string()
      }
      sb.write_char(Int::unsafe_to_char(b))
    }
  }
  sb.to_string()
}

fn find_substr(hay : String, needle : String) -> Int {
  let hlen = hay.length()
  let nlen = needle.length()
  if nlen == 0 || nlen > hlen {
    return -1
  }
  for i = 0; i <= hlen - nlen; i = i + 1 {
    let mut ok = true
    for j = 0; j < nlen; j = j + 1 {
      if hay[i + j] != needle[j] {
        ok = false
        break
      }
    }
    if ok {
      return i
    }
  }
  -1
}

fn parse_int_array_after(line : String, key : String) -> Array[Int] {
  let out : Array[Int] = []
  let pos = find_substr(line, key)
  if pos < 0 {
    return out
  }
  let mut i = pos + key.length()
  let n = line.length()
  while i < n && line[i] != '[' {
    i = i + 1
  }
  if i >= n {
    return out
  }
  i = i + 1
  let mut cur = 0
  let mut in_num = false
  while i < n && line[i] != ']' {
    let c = line[i].to_int()
    if c >= 48 && c <= 57 {
      cur = cur * 10 + (c - 48)
      in_num = true
    } else if in_num {
      out.push(cur)
      cur = 0
      in_num = false
    }
    i = i + 1
  }
  if in_num {
    out.push(cur)
  }
  out
}

fn parse_flag_after(line : String, key : String) -> Bool {
  let pos = find_substr(line, key)
  if pos < 0 {
    return false
  }
  let i = pos + key.length()
  if i < line.length() {
    line[i] == '1'
  } else {
    false
  }
}

fn parse_msl_meta(words : FixedArray[UInt32]) -> MtlMeta {
  let line = extract_first_line(words)
  if find_substr(line, "TYCHO_MSL_META") < 0 {
    return {
      local_x: 1,
      local_y: 1,
      local_z: 1,
      ubos: [],
      ssbos: [],
      texs: [],
      rwtexs: [],
      has_push: false,
      has_bindless: false,
    }
  }
  let ls = parse_int_array_after(line, "\"local_size\":")
  let lx = if ls.length() >= 1 && ls[0] > 0 { ls[0] } else { 1 }
  let ly = if ls.length() >= 2 && ls[1] > 0 { ls[1] } else { 1 }
  let lz = if ls.length() >= 3 && ls[2] > 0 { ls[2] } else { 1 }
  {
    local_x: lx,
    local_y: ly,
    local_z: lz,
    ubos: parse_int_array_after(line, "\"ubos\":"),
    ssbos: parse_int_array_after(line, "\"ssbos\":"),
    texs: parse_int_array_after(line, "\"texs\":"),
    rwtexs: parse_int_array_after(line, "\"rwtexs\":"),
    has_push: parse_flag_after(line, "\"push\":"),
    has_bindless: parse_flag_after(line, "\"bindless\":"),
  }
}

fn merge_sorted_unique(a : Array[Int], b : Array[Int]) -> Array[Int] {
  let out : Array[Int] = []
  for v in a {
    if !out.contains(v) {
      out.push(v)
    }
  }
  for v in b {
    if !out.contains(v) {
      out.push(v)
    }
  }
  // Simple insertion sort (tiny arrays <= 16)
  for i = 1; i < out.length(); i = i + 1 {
    let key = out[i]
    let mut j = i - 1
    while j >= 0 && out[j] > key {
      out[j + 1] = out[j]
      j = j - 1
    }
    out[j + 1] = key
  }
  out
}

fn mtl_resolve_slot_bindings(
  count : Int,
  explicit : Array[Int],
  reflected : Array[Int],
  default_base : Int,
) -> Array[Int] {
  let out : Array[Int] = []
  let target_n = if count > reflected.length() { count } else { reflected.length() }
  for i = 0; i < target_n; i = i + 1 {
    if i < explicit.length() {
      out.push(explicit[i])
    } else if i < reflected.length() {
      out.push(reflected[i])
    } else {
      out.push(default_base + i)
    }
  }
  out
}

fn MetalDriver::create_device(
  self : MetalDriver,
  desc : @types.DeviceDesc,
) -> UInt64 {
  match @mtl.Device::create(validation=desc.validation) {
    Some(device) => {
      let caps = device.caps()
      self.devices.insert({ device, caps })
    }
    None => {
      self.fail("Metal device creation failed")
      (0 : UInt64)
    }
  }
}

fn metal_capabilities(state : MtlDeviceState) -> @types.DeviceCapabilities {
  let c = state.caps
  {
    device_name: c.name,
    is_discrete: c.is_discrete,
    api_version: (0x00020400 : UInt32),
    driver_version: (1 : UInt32),
    max_image_dimension_2d: c.max_dim_2d,
    max_framebuffer_samples: c.max_samples,
    max_sampler_anisotropy: Float::from_int(c.max_anisotropy),
    min_uniform_buffer_offset_alignment: 256,
    supports_anisotropy: true,
    supports_indirect_draw: true,
    // Require Metal Argument Buffers Tier 2 (`arg_buf_tier >= 1`) for bindless indexing.
    supports_bindless: c.arg_buf_tier >= 1,
    supports_mesh_shader: false,
    supports_ray_query: false,
  }
}
