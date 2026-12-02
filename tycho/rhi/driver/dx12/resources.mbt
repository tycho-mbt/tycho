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
    @types.MemoryLocation::GpuToCpu =>
      return match @d3d12.Buffer::create_readback(state.device, size) {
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
          self.fail("DX12 readback buffer allocation failed")
          (0 : UInt64)
        }
      }
    @types.MemoryLocation::GpuOnly =>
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
          self.fail("DX12 GpuOnly buffer allocation failed")
          (0 : UInt64)
        }
      }
    @types.MemoryLocation::CpuToGpu => ()
  }
  let is_storage = usage.contains(@types.BufferUsage::storage()) &&
    !usage.contains(@types.BufferUsage::indirect())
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

fn dx12_calc_mip_levels(w : Int, h : Int) -> Int {
  let mut m = if w > h { w } else { h }
  let mut levels = 1
  while m > 1 {
    m = m / 2
    levels = levels + 1
  }
  levels
}

fn dx12_downsample_2x(
  src : Bytes,
  sw : Int,
  sh : Int,
  bpp : Int,
) -> (Bytes, Int, Int) {
  let dw = if sw > 1 { sw / 2 } else { 1 }
  let dh = if sh > 1 { sh / 2 } else { 1 }
  let out = FixedArray::make(dw * dh * bpp, (0 : Byte))
  for y = 0; y < dh; y = y + 1 {
    let sy0 = y * 2
    let sy1 = if sy0 + 1 < sh { sy0 + 1 } else { sy0 }
    for x = 0; x < dw; x = x + 1 {
      let sx0 = x * 2
      let sx1 = if sx0 + 1 < sw { sx0 + 1 } else { sx0 }
      let dst_off = (y * dw + x) * bpp
      if bpp == 4 || bpp == 1 {
        for c = 0; c < bpp; c = c + 1 {
          let p00 = src[(sy0 * sw + sx0) * bpp + c].to_int()
          let p10 = src[(sy0 * sw + sx1) * bpp + c].to_int()
          let p01 = src[(sy1 * sw + sx0) * bpp + c].to_int()
          let p11 = src[(sy1 * sw + sx1) * bpp + c].to_int()
          out[dst_off + c] = ((p00 + p10 + p01 + p11 + 2) / 4).to_byte()
        }
      } else {
        // Point-sample higher-bpp float formats cleanly.
        let src_off = (sy0 * sw + sx0) * bpp
        for c = 0; c < bpp; c = c + 1 {
          out[dst_off + c] = src[src_off + c]
        }
      }
    }
  }
  (Bytes::from_array(out[:]), dw, dh)
}

fn Dx12Driver::create_texture_impl(
  self : Dx12Driver,
  state : Dx12DeviceState,
  desc : @types.TextureDesc,
  data : Bytes,
) -> UInt64 {
  let fmt = dx12_format_code(desc.format)
  let samples = match desc.samples {
    @types.SampleCount::X4 => 4
    @types.SampleCount::X1 => 1
  }
  let (layers, is_cube) = match desc.dimension {
    @types.TextureDimension::D2 => (1, false)
    @types.TextureDimension::D2Array(n) => (if n > 0 { n } else { 1 }, false)
    @types.TextureDimension::Cube => (6, true)
  }
  let mip_levels = if desc.mip_levels == 0 {
    dx12_calc_mip_levels(desc.width, desc.height)
  } else if desc.mip_levels > 0 {
    desc.mip_levels
  } else {
    1
  }
  if is_depth_format(desc.format) {
    return match @d3d12.Texture::create_ex(
      state.device,
      desc.width,
      desc.height,
      fmt,
      4 | 8,
      mip_levels~,
      array_layers=layers,
      is_cube~,
      sample_count=samples,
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
            mip_levels,
            layers,
          },
        )
      None => {
        self.fail("DX12 depth texture allocation failed")
        (0 : UInt64)
      }
    }
  }
  if desc.usage.contains(@types.TextureUsage::storage()) {
    return match @d3d12.Texture::create_storage_ex(
      state.device,
      desc.width,
      desc.height,
      fmt,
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
            mip_levels: 1,
            layers: 1,
          },
        )
      None => {
        self.fail("DX12 storage texture allocation failed")
        (0 : UInt64)
      }
    }
  }
  if data.length() > 0 && samples == 1 && layers == 1 && !is_cube && mip_levels == 1 {
    return match @d3d12.Texture::create_uploaded(
      state.device,
      desc.width,
      desc.height,
      data,
      format=fmt,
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
            mip_levels: 1,
            layers: 1,
          },
        )
      None => {
        self.fail("DX12 uploaded texture allocation failed")
        (0 : UInt64)
      }
    }
  }
  let want_rt = desc.usage.contains(@types.TextureUsage::render_attachment()) ||
    (!desc.usage.contains(@types.TextureUsage::sampled()) && data.length() == 0)
  let flags = (if want_rt { 1 } else { 0 }) | (if samples == 1 { 8 } else { 0 })
  match @d3d12.Texture::create_ex(
    state.device,
    desc.width,
    desc.height,
    fmt,
    flags,
    mip_levels~,
    array_layers=layers,
    is_cube~,
    sample_count=samples,
  ) {
    Some(tex) => {
      if data.length() > 0 && samples == 1 {
        let bpp = dx12_format_bpp(desc.format)
        let mut cur = data
        let mut cw = desc.width
        let mut ch = desc.height
        let _ = tex.upload_subregion(state.device, 0, 0, cw, ch, cur, layer=0, mip=0)
        for m = 1; m < mip_levels; m = m + 1 {
          let (next_data, nw, nh) = dx12_downsample_2x(cur, cw, ch, bpp)
          cur = next_data
          cw = nw
          ch = nh
          let _ = tex.upload_subregion(state.device, 0, 0, cw, ch, cur, layer=0, mip=m)
        }
      }
      self.textures.insert(
        {
          device: state.device,
          tex,
          width: desc.width,
          height: desc.height,
          format: desc.format,
          is_depth: false,
          mip_levels,
          layers,
        },
      )
    }
    None => {
      self.fail("DX12 texture allocation failed")
      (0 : UInt64)
    }
  }
}

fn Dx12Driver::create_texture_mipmapped_impl(
  self : Dx12Driver,
  state : Dx12DeviceState,
  width : Int,
  height : Int,
  format : @types.TextureFormat,
  data : Bytes,
) -> UInt64 {
  let desc = @types.TextureDesc::new(
    width,
    height,
    format,
    usage=@types.TextureUsage::sampled(),
    mip_levels=0,
  )
  self.create_texture_impl(state, desc, data)
}

fn Dx12Driver::create_texture_array_impl(
  self : Dx12Driver,
  state : Dx12DeviceState,
  width : Int,
  height : Int,
  layers : Int,
  format : @types.TextureFormat,
  data : Bytes,
) -> UInt64 {
  let fmt = dx12_format_code(format)
  let bpp = dx12_format_bpp(format)
  let layer_bytes = width * height * bpp
  match @d3d12.Texture::create_ex(
    state.device,
    width,
    height,
    fmt,
    8,
    mip_levels=1,
    array_layers=layers,
    is_cube=false,
    sample_count=1,
  ) {
    Some(tex) => {
      if data.length() >= layer_bytes * layers {
        for l = 0; l < layers; l = l + 1 {
          let base = l * layer_bytes
          let slice = Bytes::makei(layer_bytes, fn(i) { data[base + i] })
          let _ = tex.upload_subregion(
            state.device,
            0,
            0,
            width,
            height,
            slice,
            layer=l,
            mip=0,
          )
        }
      }
      self.textures.insert(
        {
          device: state.device,
          tex,
          width,
          height,
          format,
          is_depth: false,
          mip_levels: 1,
          layers,
        },
      )
    }
    None => {
      self.fail("DX12 texture array allocation failed")
      (0 : UInt64)
    }
  }
}

fn Dx12Driver::create_cubemap_impl(
  self : Dx12Driver,
  state : Dx12DeviceState,
  size : Int,
  format : @types.TextureFormat,
  faces : Array[Bytes],
) -> UInt64 {
  let fmt = dx12_format_code(format)
  match @d3d12.Texture::create_ex(
    state.device,
    size,
    size,
    fmt,
    8,
    mip_levels=1,
    array_layers=6,
    is_cube=true,
    sample_count=1,
  ) {
    Some(tex) => {
      for f = 0; f < faces.length() && f < 6; f = f + 1 {
        if faces[f].length() > 0 {
          let _ = tex.upload_subregion(
            state.device,
            0,
            0,
            size,
            size,
            faces[f],
            layer=f,
            mip=0,
          )
        }
      }
      self.textures.insert(
        {
          device: state.device,
          tex,
          width: size,
          height: size,
          format,
          is_depth: false,
          mip_levels: 1,
          layers: 6,
        },
      )
    }
    None => {
      self.fail("DX12 cubemap allocation failed")
      (0 : UInt64)
    }
  }
}

fn Dx12Driver::create_cubemap_mipmapped_impl(
  self : Dx12Driver,
  state : Dx12DeviceState,
  size : Int,
  format : @types.TextureFormat,
  mips_faces : Array[Array[Bytes]],
) -> UInt64 {
  let fmt = dx12_format_code(format)
  let mip_levels = if mips_faces.length() > 0 { mips_faces.length() } else { 1 }
  match @d3d12.Texture::create_ex(
    state.device,
    size,
    size,
    fmt,
    8,
    mip_levels~,
    array_layers=6,
    is_cube=true,
    sample_count=1,
  ) {
    Some(tex) => {
      let mut mw = size
      for m = 0; m < mip_levels; m = m + 1 {
        let faces = mips_faces[m]
        for f = 0; f < faces.length() && f < 6; f = f + 1 {
          if faces[f].length() > 0 {
            let _ = tex.upload_subregion(
              state.device,
              0,
              0,
              mw,
              mw,
              faces[f],
              layer=f,
              mip=m,
            )
          }
        }
        mw = if mw > 1 { mw / 2 } else { 1 }
      }
      self.textures.insert(
        {
          device: state.device,
          tex,
          width: size,
          height: size,
          format,
          is_depth: false,
          mip_levels,
          layers: 6,
        },
      )
    }
    None => {
      self.fail("DX12 mipmapped cubemap allocation failed")
      (0 : UInt64)
    }
  }
}

fn Dx12Driver::readback_texture_mip_impl(
  self : Dx12Driver,
  state : Dx12TextureState,
  mip : Int,
) -> FixedArray[Byte]? {
  if state.is_depth {
    self.fail("depth readback is not implemented on DX12")
    return None
  }
  let device = state.device
  let mut mw = state.width
  let mut mh = state.height
  for _i = 0; _i < mip; _i = _i + 1 {
    mw = if mw > 1 { mw / 2 } else { 1 }
    mh = if mh > 1 { mh / 2 } else { 1 }
  }
  let bpp = dx12_format_bpp(state.format)
  let cmd = match @d3d12.CommandList::create(device) {
    Some(c) => c
    None => {
      self.fail("DX12 readback command list creation failed")
      return None
    }
  }
  let readback = match @d3d12.Readback::create_ex(device, mw, mh, bpp) {
    Some(r) => r
    None => {
      cmd.destroy()
      self.fail("DX12 readback buffer allocation failed")
      return None
    }
  }
  let mut ok = cmd.begin()
  ok = ok && cmd.transition(state.tex, @d3d12.ResourceState::CopySource)
  ok = ok && cmd.copy_to_readback_mip(state.tex, readback, mip, layer=0)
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

fn Dx12Driver::readback_texture_impl(
  self : Dx12Driver,
  state : Dx12TextureState,
) -> FixedArray[Byte]? {
  self.readback_texture_mip_impl(state, 0)
}

fn Dx12Driver::create_sampler_impl(
  self : Dx12Driver,
  state : Dx12DeviceState,
  desc : @types.SamplerDesc,
) -> UInt64 {
  let mag = match desc.mag {
    @types.Filter::Nearest => 0
    @types.Filter::Linear => 1
  }
  let min_f = match desc.min {
    @types.Filter::Nearest => 0
    @types.Filter::Linear => 1
  }
  let mip = match desc.mipmap {
    @types.Filter::Nearest => 0
    @types.Filter::Linear => 1
  }
  let address = match desc.address {
    @types.AddressMode::Repeat => 0
    @types.AddressMode::ClampToEdge => 2
    @types.AddressMode::ClampToBorder => 3
  }
  let border = match desc.border_color {
    @types.BorderColor::TransparentBlack => 0
    @types.BorderColor::OpaqueBlack => 1
    @types.BorderColor::OpaqueWhite => 2
  }
  let cmp = match desc.compare_op {
    Some(op) => dx12_compare_code(op)
    None => -1
  }
  match @d3d12.Sampler::create_ex(
    state.device,
    mag,
    min_f,
    mip,
    address,
    border,
    desc.anisotropy,
    desc.min_lod,
    desc.max_lod,
    desc.mip_lod_bias,
    cmp,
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
  if desc.uniform_slots < 0 || desc.uniform_slots > 8 {
    self.fail("the DX12 backend binds between 0 and 8 uniform slots")
    return (0 : UInt64)
  }
  if desc.texture_slots < 0 || desc.texture_slots > 16 {
    self.fail("the DX12 backend binds between 0 and 16 sampled texture slots")
    return (0 : UInt64)
  }
  if desc.storage_slots < 0 || desc.storage_slots > 16 {
    self.fail("the DX12 backend binds between 0 and 16 storage buffer slots")
    return (0 : UInt64)
  }
  if desc.accel_slots < 0 || desc.accel_slots > 8 {
    self.fail("the DX12 backend binds between 0 and 8 acceleration structure slots")
    return (0 : UInt64)
  }
  let u_regs = dx12_resolve_slot_bindings(
    desc.uniform_slots,
    desc.uniform_bindings,
    0,
  )
  let t_regs = dx12_resolve_slot_bindings(
    desc.texture_slots,
    desc.texture_bindings,
    desc.uniform_slots,
  )
  let s_regs = dx12_resolve_slot_bindings(
    desc.storage_slots,
    desc.storage_bindings,
    desc.uniform_slots + desc.texture_slots,
  )
  let a_regs = dx12_resolve_slot_bindings(
    desc.accel_slots,
    desc.accel_bindings,
    desc.uniform_slots + desc.texture_slots + desc.storage_slots + desc.storage_image_slots,
  )
  let has_bindless = desc.bindless_heap is Some(_)
  let regs_len = 6 +
    desc.uniform_slots +
    desc.texture_slots +
    desc.storage_slots +
    desc.accel_slots
  let regs = FixedArray::make(regs_len, 0)
  regs[0] = desc.uniform_slots
  regs[1] = desc.texture_slots
  regs[2] = desc.storage_slots
  regs[3] = desc.accel_slots
  regs[4] = if has_bindless { 1 } else { 0 }
  regs[5] = desc.push_constant_size
  let mut ri = 6
  for r in u_regs {
    regs[ri] = r
    ri = ri + 1
  }
  for r in t_regs {
    regs[ri] = r
    ri = ri + 1
  }
  for r in s_regs {
    regs[ri] = r
    ri = ri + 1
  }
  for r in a_regs {
    regs[ri] = r
    ri = ri + 1
  }

  let ds = desc.depth_or_default()
  let has_depth_fmt = ds.format is Some(_)
  let depth_enable = ds.depth_test && (has_depth_fmt || ds.depth_only)
  let dsv_fmt = match ds.format {
    Some(f) => dx12_format_code(f)
    None => -1
  }
  let topology = match desc.raster.topology {
    @types.PrimitiveTopology::TriangleList => 0
    @types.PrimitiveTopology::TriangleStrip => 1
    @types.PrimitiveTopology::LineList => 2
    @types.PrimitiveTopology::LineStrip => 3
    @types.PrimitiveTopology::PointList => 4
  }
  let cull = match desc.raster.cull_mode {
    @types.CullMode::None => 0
    @types.CullMode::Back => 1
    @types.CullMode::Front => 2
  }
  let front_ccw = match desc.raster.front_face {
    @types.FrontFace::Clockwise => 0
    @types.FrontFace::CounterClockwise => 1
  }
  let samples = match desc.raster.samples {
    @types.SampleCount::X4 => 4
    @types.SampleCount::X1 => 1
  }
  let state = FixedArray::make(22, 0)
  state[0] = 1
  state[1] = topology
  state[2] = cull
  state[3] = front_ccw
  state[4] = samples
  state[5] = if depth_enable { 1 } else { 0 }
  state[6] = if ds.write { 1 } else { 0 }
  state[7] = dx12_compare_code(ds.compare)
  state[8] = dsv_fmt
  state[9] = if ds.depth_only { 1 } else { 0 }
  let stencil_ref : Int? = match ds.stencil {
    Some(st) => {
      state[10] = 1
      state[11] = st.compare_mask.reinterpret_as_int()
      state[12] = st.write_mask.reinterpret_as_int()
      state[13] = dx12_stencil_op_code(st.front.fail_op)
      state[14] = dx12_stencil_op_code(st.front.depth_fail_op)
      state[15] = dx12_stencil_op_code(st.front.pass_op)
      state[16] = dx12_compare_code(st.front.compare_op)
      state[17] = dx12_stencil_op_code(st.back.fail_op)
      state[18] = dx12_stencil_op_code(st.back.depth_fail_op)
      state[19] = dx12_stencil_op_code(st.back.pass_op)
      state[20] = dx12_compare_code(st.back.compare_op)
      Some(st.reference.reinterpret_as_int())
    }
    None => None
  }
  state[21] = if ds.bias { 1 } else { 0 }

  let (inputs, strides) = dx12_vertex_input(desc)
  let (color_formats, blend_params) = dx12_color_targets_packed(
    desc,
    ds.depth_only,
  )
  match @d3d12.Pipeline::create_ex(
    device,
    desc.vert,
    desc.frag,
    regs,
    state,
    ds.bias_constant,
    ds.bias_slope,
    color_formats,
    blend_params,
    inputs,
  ) {
    Some(p) => {
      let push_index = desc.uniform_slots +
        desc.texture_slots * 2 +
        desc.storage_slots +
        desc.accel_slots +
        (if has_bindless { 2 } else { 0 })
      self.pipelines.insert(
        {
          kind: Dx12PipeKind::Graphics(
            p,
            desc.uniform_slots,
            strides,
            desc.texture_slots,
            desc.storage_slots,
            desc.accel_slots,
            has_bindless,
            push_index,
            desc.push_constant_size,
            stencil_ref,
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
  let cbv_regs = FixedArray::makei(uniform_slots, fn(i) { i })
  let storage_regs = FixedArray::makei(storage_slots, fn(i) { i })
  let image_regs = FixedArray::makei(storage_image_slots, fn(i) { i })
  let accel_regs = FixedArray::makei(accel_slots, fn(i) { i })
  let mut storage_srv_mask = 0
  match @d3d12.dxil_reflect_compute(cs) {
    Some(info) => {
      let rc = info[0]
      let rs = info[1]
      let ri = info[2]
      let ra = info[3]
      for i = 0; i < uniform_slots && i < rc; i = i + 1 {
        cbv_regs[i] = info[8 + i]
      }
      for i = 0; i < storage_slots && i < rs; i = i + 1 {
        storage_regs[i] = info[16 + i]
      }
      for i = 0; i < storage_image_slots && i < ri; i = i + 1 {
        image_regs[i] = info[32 + i]
      }
      for i = 0; i < accel_slots && i < ra; i = i + 1 {
        accel_regs[i] = info[40 + i]
      }
      storage_srv_mask = @d3d12.dxil_psv0_storage_srv_mask(cs, storage_regs)
    }
    None => ()
  }
  match @d3d12.ComputePipeline::create_ex(
    state.device,
    cs,
    cbv_regs,
    storage_regs,
    storage_srv_mask,
    image_regs,
    accel_regs,
    push_bytes,
  ) {
    Some(pipe) => {
      let push_index = uniform_slots +
        storage_slots +
        storage_image_slots +
        accel_slots
      self.pipelines.insert(
        {
          kind: Dx12PipeKind::Compute(
            pipe,
            uniform_slots,
            storage_slots,
            storage_srv_mask,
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

fn Dx12Driver::create_compute_pipeline_auto_impl(
  self : Dx12Driver,
  state : Dx12DeviceState,
  cs : FixedArray[UInt32],
) -> UInt64 {
  match @d3d12.dxil_reflect_compute(cs) {
    Some(info) => {
      let cbv_count = info[0]
      let storage_count = info[1]
      let image_count = info[2]
      let accel_count = info[3]
      let push_bytes = if info[4] != 0 { 128 } else { 0 }
      let storage_srv_mask = info[5]
      let cbv_regs = FixedArray::makei(cbv_count, fn(i) { info[8 + i] })
      let storage_regs = FixedArray::makei(storage_count, fn(i) { info[16 + i] })
      let image_regs = FixedArray::makei(image_count, fn(i) { info[32 + i] })
      let accel_regs = FixedArray::makei(accel_count, fn(i) { info[40 + i] })
      match @d3d12.ComputePipeline::create_ex(
        state.device,
        cs,
        cbv_regs,
        storage_regs,
        storage_srv_mask,
        image_regs,
        accel_regs,
        push_bytes,
      ) {
        Some(pipe) => {
          let push_index = cbv_count + storage_count + image_count + accel_count
          self.pipelines.insert(
            {
              kind: Dx12PipeKind::Compute(
                pipe,
                cbv_count,
                storage_count,
                storage_srv_mask,
                image_count,
                accel_count,
                push_index,
                push_bytes,
              ),
            },
          )
        }
        None => {
          self.fail("DX12 CreateComputePipelineState(auto) failed")
          (0 : UInt64)
        }
      }
    }
    None => {
      self.fail("DX12 compute auto-reflection failed (invalid DXIL)")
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
  let n = geometries.length()
  if n <= 0 {
    self.fail("create_blas: at least one geometry is required")
    return (0 : UInt64)
  }
  let vaddrs = FixedArray::make(n, (0 : UInt64))
  let vcounts = FixedArray::make(n, 0)
  let vstrides = FixedArray::make(n, 12)
  let iaddrs = FixedArray::make(n, (0 : UInt64))
  let icounts = FixedArray::make(n, 0)
  let index32s = FixedArray::make(n, 1)
  let opaques = FixedArray::make(n, 1)
  for i = 0; i < n; i = i + 1 {
    let geometry = geometries[i]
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
    vaddrs[i] = vertex_address
    vcounts[i] = geometry.vertex_count
    vstrides[i] = geometry.vertex_stride
    iaddrs[i] = index_address
    icounts[i] = geometry.index_count
    index32s[i] = match geometry.index_type {
      @types.IndexType::Uint16 => 0
      @types.IndexType::Uint32 => 1
    }
    opaques[i] = if geometry.is_opaque { 1 } else { 0 }
  }
  match @d3d12.AccelStruct::create_blas_multi(
    state.device,
    vaddrs,
    vcounts,
    vstrides,
    iaddrs,
    icounts,
    index32s,
    opaques,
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
  let n = instances.length()
  if n <= 0 {
    self.fail("create_tlas: at least one instance is required")
    return (0 : UInt64)
  }
  let blas_addrs = FixedArray::make(n, (0 : UInt64))
  let transforms = FixedArray::make(n * 12, (0.0 : Float))
  let custom_indices = FixedArray::make(n, 0)
  let masks = FixedArray::make(n, 0xFF)
  for k = 0; k < n; k = k + 1 {
    let instance = instances[k]
    let blas_address = match self.accels.get(instance.blas) {
      Some(a) => a.accel.gpu_address()
      None => {
        self.fail("create_tlas: unknown DX12 BLAS id")
        return (0 : UInt64)
      }
    }
    blas_addrs[k] = blas_address
    for i = 0; i < 12; i = i + 1 {
      transforms[k * 12 + i] = if i < instance.transform.length() {
        instance.transform[i]
      } else if i % 5 == 0 {
        (1.0 : Float)
      } else {
        (0.0 : Float)
      }
    }
    custom_indices[k] = instance.custom_index
    masks[k] = instance.mask
  }
  match @d3d12.AccelStruct::create_tlas_multi(
    state.device,
    blas_addrs,
    transforms,
    custom_indices,
    masks,
  ) {
    Some(accel) => self.accels.insert({ accel, })
    None => {
      self.fail("DX12 TLAS build failed")
      (0 : UInt64)
    }
  }
}
