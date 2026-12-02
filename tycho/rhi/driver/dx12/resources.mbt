// Isolated Direct3D 12 driver — buffers, textures, samplers, pipelines, BLAS/TLAS.

fn pack_uint32_le(data : FixedArray[UInt32], count : Int) -> Bytes {
  let out = FixedArray::make(count * 4, (0 : Byte))
  for i = 0; i < count; i = i + 1 {
    let v = data[i]
    out[i * 4] = (v & (0xFF : UInt32)).to_byte()
    out[i * 4 + 1] = ((v >> 8) & (0xFF : UInt32)).to_byte()
    out[i * 4 + 2] = ((v >> 16) & (0xFF : UInt32)).to_byte()
    out[i * 4 + 3] = ((v >> 24) & (0xFF : UInt32)).to_byte()
  }
  Bytes::from_array(out[:])
}

fn pack_uint16_le(data : FixedArray[UInt16], count : Int) -> Bytes {
  let out = FixedArray::make(count * 2, (0 : Byte))
  for i = 0; i < count; i = i + 1 {
    let v = data[i].to_int()
    out[i * 2] = (v & 0xFF).to_byte()
    out[i * 2 + 1] = ((v >> 8) & 0xFF).to_byte()
  }
  Bytes::from_array(out[:])
}

fn Dx12Driver::create_buffer_impl(
  self : Dx12Driver,
  dev_id : UInt64,
  state : Dx12DeviceState,
  size : Int,
  usage : @types.BufferUsage,
  location : @types.MemoryLocation,
) -> UInt64 {
  match location {
    @types.MemoryLocation::CpuToGpu => ()
    _ => {
      self.fail("the DX12 backend only allocates CpuToGpu buffers so far")
      return (0 : UInt64)
    }
  }
  let kind = usage.as_kind()
  let is_storage = usage.contains(@types.BufferUsage::storage()) &&
    !usage.contains(@types.BufferUsage::indirect())
  match kind {
    @types.BufferKind::Uniform
    | @types.BufferKind::Vertex
    | @types.BufferKind::Index
    | @types.BufferKind::Indirect
    | @types.BufferKind::Storage => ()
    _ => {
      self.fail(
        "the DX12 backend allocates uniform, vertex, index, indirect and storage buffers so far",
      )
      return (0 : UInt64)
    }
  }
  if is_storage {
    return match @d3d12.Buffer::create_storage(state.device, size) {
      Some(b) =>
        self.buffers.insert(
          {
            dev_id,
            device: state.device,
            buffer: b,
            size,
            storage: true,
            placed_offset: None,
          },
        )
      None => {
        self.fail("DX12 storage buffer allocation failed")
        (0 : UInt64)
      }
    }
  }
  match dx12_buffer_place(dev_id, state, size) {
    Some(placed) => self.buffers.insert(placed)
    None =>
      match @d3d12.Buffer::create(state.device, size) {
        Some(b) =>
          self.buffers.insert(
            {
              dev_id,
              device: state.device,
              buffer: b,
              size,
              storage: false,
              placed_offset: None,
            },
          )
        None => {
          self.fail("DX12 upload buffer allocation failed")
          (0 : UInt64)
        }
      }
  }
}

fn Dx12Driver::create_texture_impl(
  self : Dx12Driver,
  state : Dx12DeviceState,
  desc : @types.TextureDesc,
  data : Bytes,
) -> UInt64 {
  if is_depth_format(desc.format) {
    return match @d3d12.Texture::create_depth(
      state.device,
      desc.width,
      desc.height,
      format=dx12_format_code(desc.format),
    ) {
      Some(tex) =>
        self.textures.insert(
          {
            device: state.device,
            tex,
            width: desc.width,
            height: desc.height,
            format: desc.format,
            is_depth: true,
          },
        )
      None => {
        self.fail("DX12 depth texture allocation failed")
        (0 : UInt64)
      }
    }
  }
  if desc.usage.contains(@types.TextureUsage::storage()) {
    return match @d3d12.Texture::create_storage(
      state.device,
      desc.width,
      desc.height,
    ) {
      Some(tex) =>
        self.textures.insert(
          {
            device: state.device,
            tex,
            width: desc.width,
            height: desc.height,
            format: @types.TextureFormat::RGBA8,
            is_depth: false,
          },
        )
      None => {
        self.fail("DX12 storage texture allocation failed")
        (0 : UInt64)
      }
    }
  }
  if data.length() > 0 {
    return match @d3d12.Texture::create_uploaded(
      state.device,
      desc.width,
      desc.height,
      data,
      format=dx12_format_code(desc.format),
    ) {
      Some(tex) =>
        self.textures.insert(
          {
            device: state.device,
            tex,
            width: desc.width,
            height: desc.height,
            format: desc.format,
            is_depth: false,
          },
        )
      None => {
        self.fail("DX12 uploaded texture allocation failed")
        (0 : UInt64)
      }
    }
  }
  match @d3d12.Texture::create(
    state.device,
    desc.width,
    desc.height,
    format=dx12_format_code(desc.format),
  ) {
    Some(tex) =>
      self.textures.insert(
        {
          device: state.device,
          tex,
          width: desc.width,
          height: desc.height,
          format: desc.format,
          is_depth: false,
        },
      )
    None => {
      self.fail("DX12 render target allocation failed")
      (0 : UInt64)
    }
  }
}

fn Dx12Driver::readback_texture_impl(
  self : Dx12Driver,
  state : Dx12TextureState,
) -> FixedArray[Byte]? {
  if state.is_depth {
    self.fail("depth readback is not implemented on DX12")
    return None
  }
  let device = state.device
  let cmd = match @d3d12.CommandList::create(device) {
    Some(c) => c
    None => {
      self.fail("DX12 readback command list creation failed")
      return None
    }
  }
  let readback = match @d3d12.Readback::create(device, state.width, state.height) {
    Some(r) => r
    None => {
      cmd.destroy()
      self.fail("DX12 readback buffer allocation failed")
      return None
    }
  }
  let mut ok = cmd.begin()
  ok = ok && cmd.transition(state.tex, @d3d12.ResourceState::CopySource)
  ok = ok && cmd.copy_to_readback(state.tex, readback)
  ok = ok && cmd.execute_wait(device)
  let bytes = readback.bytes()
  let px = FixedArray::makei(bytes.length(), fn(i) { bytes[i] })
  cmd.destroy()
  readback.destroy()
  if !ok {
    self.fail("DX12 texture readback failed")
    return None
  }
  Some(px)
}

fn Dx12Driver::create_sampler_impl(
  self : Dx12Driver,
  state : Dx12DeviceState,
  desc : @types.SamplerDesc,
) -> UInt64 {
  let filter = if desc.anisotropy > (1.0 : Float) {
    @d3d12.SamplerFilter::Anisotropic
  } else {
    match desc.mag {
      @types.Filter::Nearest => @d3d12.SamplerFilter::Point
      @types.Filter::Linear => @d3d12.SamplerFilter::Linear
    }
  }
  let address = match desc.address {
    @types.AddressMode::Repeat => @d3d12.SamplerAddress::Wrap
    @types.AddressMode::ClampToEdge => @d3d12.SamplerAddress::Clamp
    @types.AddressMode::ClampToBorder => @d3d12.SamplerAddress::Border
  }
  match @d3d12.Sampler::create(
    state.device,
    filter,
    address,
    anisotropy=desc.anisotropy,
    min_lod=desc.min_lod,
    max_lod=desc.max_lod,
  ) {
    Some(sampler) => self.samplers.insert({ sampler, })
    None => {
      self.fail("DX12 sampler creation failed")
      (0 : UInt64)
    }
  }
}

fn Dx12Driver::create_graphics_pipeline_impl(
  self : Dx12Driver,
  device : @d3d12.Device,
  desc : @types.PipelineDesc,
) -> UInt64 {
  if desc.texture_slots < 0 || desc.texture_slots > 8 {
    self.fail("the DX12 backend binds between 0 and 8 sampled texture slots")
    return (0 : UInt64)
  }
  if desc.storage_slots > 0 || desc.storage_image_slots > 0 || desc.accel_slots > 0 {
    self.fail(
      "the DX12 graphics path implements uniform slots and sampled textures so far",
    )
    return (0 : UInt64)
  }
  let ds = desc.depth_or_default()
  let has_depth = ds.format is Some(_)
  let depth = ds.depth_test && has_depth
  let (inputs, strides) = dx12_vertex_input(desc)
  let color_formats = dx12_color_formats(desc)
  let srv_tables = desc.texture_slots
  match @d3d12.Pipeline::create(
    device,
    desc.vert,
    desc.vert.length() * 4,
    desc.frag,
    desc.frag.length() * 4,
    cbv_count=desc.uniform_slots,
    flip_y=true,
    depth~,
    depth_write=ds.write,
    srv_tables~,
    push_bytes=desc.push_constant_size,
    color_formats~,
    inputs~,
  ) {
    Some(p) => {
      let push_index = desc.uniform_slots +
        srv_tables +
        (if srv_tables > 0 { 1 } else { 0 })
      self.pipelines.insert(
        {
          kind: Dx12PipeKind::Graphics(
            p,
            desc.uniform_slots,
            strides,
            srv_tables,
            push_index,
            desc.push_constant_size,
          ),
        },
      )
    }
    None => {
      self.fail("DX12 CreateGraphicsPipelineState failed")
      (0 : UInt64)
    }
  }
}

fn Dx12Driver::create_compute_pipeline_impl(
  self : Dx12Driver,
  state : Dx12DeviceState,
  cs : FixedArray[UInt32],
  uniform_slots : Int,
  storage_slots : Int,
  storage_image_slots : Int,
  accel_slots : Int,
  push_bytes : Int,
) -> UInt64 {
  let uav_slots = storage_slots + storage_image_slots
  match @d3d12.ComputePipeline::create(
    state.device,
    cs,
    cs.length() * 4,
    cbv_count=uniform_slots,
    uav_tables=uav_slots,
    accel_tables=accel_slots,
    push_bytes~,
  ) {
    Some(pipe) => {
      let push_index = uniform_slots + uav_slots + accel_slots
      self.pipelines.insert(
        {
          kind: Dx12PipeKind::Compute(
            pipe,
            uniform_slots,
            storage_slots,
            storage_image_slots,
            accel_slots,
            push_index,
            push_bytes,
          ),
        },
      )
    }
    None => {
      self.fail("DX12 CreateComputePipelineState failed")
      (0 : UInt64)
    }
  }
}

fn Dx12Driver::create_mesh_pipeline_impl(
  self : Dx12Driver,
  device : @d3d12.Device,
  desc : @types.MeshPipelineDesc,
) -> UInt64 {
  if desc.mesh.length() == 0 || desc.frag.length() == 0 {
    self.fail("a mesh pipeline needs both mesh and fragment DXIL")
    return (0 : UInt64)
  }
  if desc.task is Some(_) {
    self.fail("amplification shaders are not implemented on DX12 yet")
    return (0 : UInt64)
  }
  if desc.uniform_slots > 0 ||
    desc.texture_slots > 0 ||
    desc.storage_slots > 0 ||
    desc.storage_image_slots > 0 ||
    desc.push_constant_size > 0 {
    self.fail(
      "the DX12 mesh path uses an empty root signature so far (no uniforms/textures/push constants)",
    )
    return (0 : UInt64)
  }
  let ds = desc.depth_or_default()
  let has_depth = ds.format is Some(_)
  let formats : Array[@types.TextureFormat] = if desc.color_targets.length() > 0 {
    let out : Array[@types.TextureFormat] = []
    for t in desc.color_targets {
      match t.format {
        Some(f) => out.push(f)
        None => ()
      }
    }
    out
  } else {
    [@types.TextureFormat::RGBA8]
  }
  if formats.length() != 1 {
    self.fail("the DX12 mesh path writes exactly one colour target")
    return (0 : UInt64)
  }
  match @d3d12.MeshPipeline::create(
    device,
    desc.mesh,
    desc.frag,
    color_format=dx12_format_code(formats[0]),
    depth=ds.depth_test && has_depth,
    depth_write=ds.write,
    flip_y=true,
  ) {
    Some(p) => self.pipelines.insert({ kind: Dx12PipeKind::Mesh(p) })
    None => {
      self.fail("DX12 mesh pipeline state failed")
      (0 : UInt64)
    }
  }
}

fn Dx12Driver::create_blas_impl(
  self : Dx12Driver,
  state : Dx12DeviceState,
  geometries : Array[@types.RayGeometryDesc],
) -> UInt64 {
  if state.device.raytracing_tier() < 10 {
    self.fail("D3D12 ray tracing tier 1.0 is required for acceleration structures")
    return (0 : UInt64)
  }
  if geometries.length() != 1 {
    self.fail("the DX12 backend builds a BLAS from exactly one geometry so far")
    return (0 : UInt64)
  }
  let geometry = geometries[0]
  let vertex_address = match self.buffers.get(geometry.vertex_buffer) {
    Some(b) => b.buffer.gpu_address()
    None => {
      self.fail("create_blas: unknown DX12 vertex buffer id")
      return (0 : UInt64)
    }
  }
  let mut index_address : UInt64 = (0 : UInt64)
  if geometry.index_count > 0 {
    match geometry.index_buffer {
      Some(ib_id) =>
        match self.buffers.get(ib_id) {
          Some(b) => index_address = b.buffer.gpu_address()
          None => {
            self.fail("create_blas: unknown DX12 index buffer id")
            return (0 : UInt64)
          }
        }
      None => ()
    }
  }
  let index32 = match geometry.index_type {
    @types.IndexType::Uint16 => false
    @types.IndexType::Uint32 => true
  }
  match @d3d12.AccelStruct::create_blas(
    state.device,
    vertex_address,
    geometry.vertex_count,
    vertex_stride=geometry.vertex_stride,
    index_address~,
    index_count=geometry.index_count,
    index32~,
    is_opaque=geometry.is_opaque,
  ) {
    Some(accel) => self.accels.insert({ accel, })
    None => {
      self.fail("DX12 BLAS build failed")
      (0 : UInt64)
    }
  }
}

fn Dx12Driver::create_tlas_impl(
  self : Dx12Driver,
  state : Dx12DeviceState,
  instances : Array[@types.RayInstanceDesc],
) -> UInt64 {
  if state.device.raytracing_tier() < 10 {
    self.fail("D3D12 ray tracing tier 1.0 is required for acceleration structures")
    return (0 : UInt64)
  }
  if instances.length() != 1 {
    self.fail("the DX12 backend builds a TLAS from exactly one instance so far")
    return (0 : UInt64)
  }
  let instance = instances[0]
  let blas_address = match self.accels.get(instance.blas) {
    Some(a) => a.accel.gpu_address()
    None => {
      self.fail("create_tlas: unknown DX12 BLAS id")
      return (0 : UInt64)
    }
  }
  let transform = FixedArray::make(12, (0.0 : Float))
  for i = 0; i < 12; i = i + 1 {
    transform[i] = if i < instance.transform.length() {
      instance.transform[i]
    } else if i % 5 == 0 {
      (1.0 : Float)
    } else {
      (0.0 : Float)
    }
  }
  match @d3d12.AccelStruct::create_tlas(
    state.device,
    blas_address,
    transform,
    custom_index=instance.custom_index,
    mask=instance.mask,
  ) {
    Some(accel) => self.accels.insert({ accel, })
    None => {
      self.fail("DX12 TLAS build failed")
      (0 : UInt64)
    }
  }
}
