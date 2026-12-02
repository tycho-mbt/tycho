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
  Graphics(@d3d12.Pipeline, Int, FixedArray[Int], Int, Int, Int)
  Mesh(@d3d12.MeshPipeline)
  // (pipe, uniform_slots, storage_slots, storage_image_slots, accel_slots, push_index, push_bytes)
  Compute(@d3d12.ComputePipeline, Int, Int, Int, Int, Int, Int)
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
}

priv struct Dx12SamplerState {
  sampler : @d3d12.Sampler
}

priv struct Dx12SwapchainState {
  device : @d3d12.Device
  swapchain : @d3d12.Swapchain
  commands : @d3d12.CommandList
  mut readback : @d3d12.Readback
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
  mut bound : Dx12PipelineState?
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

fn is_depth_format(format : @types.TextureFormat) -> Bool {
  match format {
    @types.TextureFormat::Depth32F | @types.TextureFormat::Depth24Stencil8 =>
      true
    _ => false
  }
}

fn dx12_color_formats(desc : @types.PipelineDesc) -> FixedArray[Int] {
  if desc.color_targets.length() > 0 {
    FixedArray::makei(desc.color_targets.length(), fn(i) {
      match desc.color_targets[i].format {
        Some(f) => dx12_format_code(f)
        None => 0
      }
    })
  } else {
    FixedArray::make(1, 0)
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
    max_framebuffer_samples: 1,
    max_sampler_anisotropy: (16.0 : Float),
    min_uniform_buffer_offset_alignment: 256,
    supports_anisotropy: true,
    supports_indirect_draw: true,
    supports_bindless: false,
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
