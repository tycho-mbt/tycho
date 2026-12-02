// Isolated Direct3D 12 driver — state types, format codes, and device lifecycle.

const DX12_PLACEMENT_ALIGNMENT : UInt64 = (65536 : UInt64)

const DX12_BUFFER_BLOCK : Int = 4 * 1024 * 1024

priv struct Dx12BufferPool {
  heap : @d3d12.BufferHeap
  pool : @driver.RegionPool
}

priv struct Dx12DeviceState {
  device : @d3d12.Device
  mut buffers : Dx12BufferPool?
}

priv enum Dx12PipeKind {
  // (pipe, cbv_count, strides, tex_count, storage_count, accel_count, has_bindless, push_index, push_bytes, stencil_ref)
  Graphics(@d3d12.Pipeline, Int, FixedArray[Int], Int, Int, Int, Bool, Int, Int, Int?)
  Mesh(@d3d12.MeshPipeline)
  // (pipe, cbv_count, storage_count, storage_srv_mask, image_count, accel_count, push_index, push_bytes)
  Compute(@d3d12.ComputePipeline, Int, Int, Int, Int, Int, Int, Int)
}

priv struct Dx12PipelineState {
  kind : Dx12PipeKind
}

priv struct Dx12BufferState {
  dev_id : UInt64
  device : @d3d12.Device
  buffer : @d3d12.Buffer
  size : Int
  storage : Bool
  placed_offset : UInt64?
}

priv struct Dx12TextureState {
  device : @d3d12.Device
  tex : @d3d12.Texture
  width : Int
  height : Int
  format : @types.TextureFormat
  is_depth : Bool
  mip_levels : Int
  layers : Int
}

priv struct Dx12SamplerState {
  sampler : @d3d12.Sampler
}

priv struct Dx12SwapchainState {
  device : @d3d12.Device
  swapchain : @d3d12.Swapchain
  commands : @d3d12.CommandList
  mut readback : @d3d12.Readback
  mut depth : @d3d12.Texture?
  has_depth : Bool
  depth_format : @types.TextureFormat
  /// `0` when wrapping an externally owned HWND (`SwapchainDesc.external_surface`).
  window : UInt64
  mut width : Int
  mut height : Int
  clear : @types.ClearColor
  enable_readback : Bool
}

priv struct Dx12CommandState {
  device : @d3d12.Device
  commands : @d3d12.CommandList
  mut target : @d3d12.Texture?
  swapchain_target : @d3d12.Texture?
  mut depth_active : Bool
  mut resolves : Array[(@d3d12.Texture, @d3d12.Texture)]
  mut bound : Dx12PipelineState?
  vbufs : FixedArray[(@d3d12.Buffer, Int, Int)?]
  mut vbufs_dirty : Bool
  mut error : String?
  ts_pools : Array[@d3d12.TimestampPool]
  owned_target : Bool
}

priv struct Dx12TimestampPoolState {
  pool : @d3d12.TimestampPool
}

priv struct Dx12AccelState {
  accel : @d3d12.AccelStruct
}

priv struct Dx12FenceState {
  fence : @d3d12.Fence
  pending_cmds : Array[@d3d12.CommandList]
}

priv struct Dx12BindlessState {
  heap : @d3d12.BindlessHeap
}

///|
pub struct Dx12Driver {
  priv mut err : String
  priv devices : @driver.SlotTable[Dx12DeviceState]
  priv buffers : @driver.SlotTable[Dx12BufferState]
  priv textures : @driver.SlotTable[Dx12TextureState]
  priv samplers : @driver.SlotTable[Dx12SamplerState]
  priv pipelines : @driver.SlotTable[Dx12PipelineState]
  priv swaps : @driver.SlotTable[Dx12SwapchainState]
  priv cmds : @driver.SlotTable[Dx12CommandState]
  priv timestamps : @driver.SlotTable[Dx12TimestampPoolState]
  priv accels : @driver.SlotTable[Dx12AccelState]
  priv fences : @driver.SlotTable[Dx12FenceState]
  priv bindless : @driver.SlotTable[Dx12BindlessState]
}

///|
pub fn Dx12Driver::new() -> Dx12Driver {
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
    accels: @driver.SlotTable::new(),
    fences: @driver.SlotTable::new(),
    bindless: @driver.SlotTable::new(),
  }
}

fn Dx12Driver::fail(self : Dx12Driver, msg : String) -> Unit {
  self.err = msg
}

fn dx12_format_code(format : @types.TextureFormat) -> Int {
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

fn dx12_format_bpp(format : @types.TextureFormat) -> Int {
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

fn dx12_resolve_slot_bindings(
  count : Int,
  explicit : Array[Int],
  default_base : Int,
) -> Array[Int] {
  let out : Array[Int] = []
  for i = 0; i < count; i = i + 1 {
    if i < explicit.length() {
      out.push(explicit[i])
    } else {
      out.push(default_base + i)
    }
  }
  out
}

fn dx12_compare_code(op : @types.CompareOp) -> Int {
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

fn dx12_stencil_op_code(op : @types.StencilOp) -> Int {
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

fn dx12_blend_factor_code(f : @types.BlendFactor) -> Int {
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

fn dx12_blend_op_code(op : @types.BlendOp) -> Int {
  match op {
    @types.BlendOp::Add => 0
    @types.BlendOp::Subtract => 1
    @types.BlendOp::ReverseSubtract => 2
    @types.BlendOp::Min => 3
    @types.BlendOp::Max => 4
  }
}

fn dx12_resolve_target_blend(
  target : @types.ColorTargetState,
) -> (Int, Int, Int, Int, Int, Int, Int, Int) {
  let mask = if target.write { 0x0F } else { 0 }
  match target.blend_state {
    Some(bs) =>
      (
        1,
        mask,
        dx12_blend_factor_code(bs.src_color),
        dx12_blend_factor_code(bs.dst_color),
        dx12_blend_op_code(bs.color_op),
        dx12_blend_factor_code(bs.src_alpha),
        dx12_blend_factor_code(bs.dst_alpha),
        dx12_blend_op_code(bs.alpha_op),
      )
    None =>
      match target.blend_mode {
        None | Some(@types.BlendMode::Opaque) => (0, mask, 1, 0, 0, 1, 0, 0)
        Some(@types.BlendMode::Alpha) => (1, mask, 6, 7, 0, 1, 7, 0)
        Some(@types.BlendMode::Additive) => (1, mask, 6, 1, 0, 1, 1, 0)
        Some(@types.BlendMode::Premultiplied) => (1, mask, 1, 7, 0, 1, 7, 0)
        Some(@types.BlendMode::Multiply) => (1, mask, 4, 7, 0, 1, 7, 0)
        Some(@types.BlendMode::DstIn) => (1, mask, 0, 6, 0, 0, 6, 0)
        Some(@types.BlendMode::SrcIn) => (1, mask, 8, 0, 0, 8, 0, 0)
        Some(@types.BlendMode::Clear) => (1, mask, 0, 0, 0, 0, 0, 0)
      }
  }
}

fn dx12_color_targets_packed(
  desc : @types.PipelineDesc,
  depth_only : Bool,
) -> (FixedArray[Int], FixedArray[Int]) {
  if depth_only {
    return (FixedArray::make(0, 0), FixedArray::make(0, 0))
  }
  if desc.color_targets.length() > 0 {
    let n = desc.color_targets.length()
    let fmts = FixedArray::makei(n, fn(i) {
      match desc.color_targets[i].format {
        Some(f) => dx12_format_code(f)
        None => 0
      }
    })
    let blends = FixedArray::make(n * 8, 0)
    for i = 0; i < n; i = i + 1 {
      let (en, mask, sc, dc, oc, sa, da, oa) = dx12_resolve_target_blend(
        desc.color_targets[i],
      )
      blends[i * 8] = en
      blends[i * 8 + 1] = mask
      blends[i * 8 + 2] = sc
      blends[i * 8 + 3] = dc
      blends[i * 8 + 4] = oc
      blends[i * 8 + 5] = sa
      blends[i * 8 + 6] = da
      blends[i * 8 + 7] = oa
    }
    (fmts, blends)
  } else {
    let fmts = FixedArray::make(1, 0)
    let blends : FixedArray[Int] = [0, 0x0F, 1, 0, 0, 1, 0, 0]
    (fmts, blends)
  }
}

fn dx12_vertex_input(
  desc : @types.PipelineDesc,
) -> (FixedArray[Int], FixedArray[Int]) {
  let layouts = desc.vertex_layouts
  let formats = desc.vertex_formats
  let use_layouts = layouts.length() > 0
  let mut total = 0
  if use_layouts {
    for layout in layouts {
      total = total + layout.attributes.length()
    }
  } else {
    total = formats.length()
  }
  let packed = FixedArray::make(total * 5, 0)
  let slots = if use_layouts {
    layouts.length()
  } else if formats.length() > 0 {
    1
  } else {
    0
  }
  let strides = FixedArray::make(slots, 0)
  let mut i = 0
  if use_layouts {
    for bi = 0; bi < layouts.length(); bi = bi + 1 {
      let layout = layouts[bi]
      strides[bi] = layout.stride
      for attr in layout.attributes {
        packed[i * 5] = attr.location
        packed[i * 5 + 1] = attr.format.code()
        packed[i * 5 + 2] = bi
        packed[i * 5 + 3] = attr.offset
        packed[i * 5 + 4] = match layout.step_mode {
          @types.VertexStepMode::Vertex => 0
          @types.VertexStepMode::Instance => 1
        }
        i = i + 1
      }
    }
  } else if formats.length() > 0 {
    let mut offset = 0
    for fi = 0; fi < formats.length(); fi = fi + 1 {
      let format = formats[fi]
      packed[i * 5] = fi
      packed[i * 5 + 1] = format.code()
      packed[i * 5 + 2] = 0
      packed[i * 5 + 3] = offset
      packed[i * 5 + 4] = 0
      offset = offset + format.bytes()
      i = i + 1
    }
    strides[0] = offset
  }
  (packed, strides)
}

fn Dx12Driver::create_device(
  self : Dx12Driver,
  desc : @types.DeviceDesc,
) -> UInt64 {
  if !@d3d12.available() {
    self.fail("DX12 driver requires d3d12.dll / dxgi.dll (Windows only)")
    return (0 : UInt64)
  }
  let want_warp = @d3d12.env_requests_warp()
  let device = match @d3d12.Device::create(warp=want_warp, debug=desc.validation) {
    Some(d) => d
    None =>
      match @d3d12.Device::create(warp=true, debug=desc.validation) {
        Some(d) => d
        None => {
          self.fail("no D3D12 device (hardware and WARP both refused)")
          return (0 : UInt64)
        }
      }
  }
  self.devices.insert({ device, buffers: None })
}

fn dx12_capabilities(state : Dx12DeviceState) -> @types.DeviceCapabilities {
  let sm = state.device.shader_model()
  let mesh = state.device.mesh_tier()
  let ray = state.device.raytracing_tier()
  {
    device_name: if state.device.is_warp() { "D3D12 (WARP)" } else { "D3D12" },
    is_discrete: !state.device.is_warp(),
    api_version: sm.reinterpret_as_uint(),
    driver_version: (0 : UInt32),
    max_image_dimension_2d: 16384,
    max_framebuffer_samples: 4,
    max_sampler_anisotropy: (16.0 : Float),
    min_uniform_buffer_offset_alignment: 256,
    supports_anisotropy: true,
    supports_indirect_draw: true,
    supports_bindless: true,
    supports_mesh_shader: mesh != 0,
    supports_ray_query: ray != 0,
  }
}

fn dx12_buffer_pool_ensure(state : Dx12DeviceState) -> Dx12BufferPool? {
  match state.buffers {
    Some(pool) => Some(pool)
    None =>
      match @d3d12.BufferHeap::create(state.device, DX12_BUFFER_BLOCK) {
        Some(heap) => {
          let pool : Dx12BufferPool = {
            heap,
            pool: @driver.RegionPool::new(DX12_BUFFER_BLOCK.to_uint64()),
          }
          state.buffers = Some(pool)
          Some(pool)
        }
        None => None
      }
  }
}

fn dx12_buffer_place(
  dev_id : UInt64,
  state : Dx12DeviceState,
  size : Int,
) -> Dx12BufferState? {
  match dx12_buffer_pool_ensure(state) {
    None => None
    Some(pool) =>
      match pool.pool.try_alloc(size.to_uint64(), DX12_PLACEMENT_ALIGNMENT) {
        None => None
        Some(offset) =>
          match @d3d12.Buffer::place(pool.heap, offset.to_int(), size) {
            Some(buffer) =>
              Some(
                {
                  dev_id,
                  device: state.device,
                  buffer,
                  size,
                  storage: false,
                  placed_offset: Some(offset),
                },
              )
            None => {
              pool.pool.free(offset, size.to_uint64())
              None
            }
          }
      }
  }
}
