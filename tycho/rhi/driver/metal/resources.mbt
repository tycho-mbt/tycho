// Isolated Apple Metal driver — buffers, textures (2D/mipmapped/array/cube/MSAA),
// samplers, graphics pipelines, and compute pipelines.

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

fn mtl_calc_mip_levels(w : Int, h : Int) -> Int {
  let mut m = if w > h { w } else { h }
  let mut levels = 1
  while m > 1 {
    m = m / 2
    levels = levels + 1
  }
  levels
}

fn MetalDriver::create_buffer_impl(
  self : MetalDriver,
  state : MtlDeviceState,
  size : Int,
  _usage : @types.BufferUsage,
  location : @types.MemoryLocation,
) -> UInt64 {
  let storage_mode = match location {
    @types.MemoryLocation::GpuOnly => 2 // Private
    @types.MemoryLocation::CpuToGpu => 0 // Shared
    @types.MemoryLocation::GpuToCpu => 0 // Shared
  }
  match @mtl.Buffer::create(state.device, size, storage_mode~) {
    Some(buffer) => self.buffers.insert({ device: state.device, buffer, size })
    None => {
      self.fail("Metal buffer creation failed")
      (0 : UInt64)
    }
  }
}

fn MetalDriver::create_texture_impl(
  self : MetalDriver,
  state : MtlDeviceState,
  desc : @types.TextureDesc,
  data : Bytes,
) -> UInt64 {
  let fmt_code = mtl_format_code(desc.format)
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
    mtl_calc_mip_levels(desc.width, desc.height)
  } else if desc.mip_levels > 0 {
    desc.mip_levels
  } else {
    1
  }
  let mut usage_bits = 0
  if desc.usage.contains(@types.TextureUsage::sampled()) {
    usage_bits = usage_bits | 1
  }
  if desc.usage.contains(@types.TextureUsage::storage()) {
    usage_bits = usage_bits | 2
  }
  if desc.usage.contains(@types.TextureUsage::render_attachment()) {
    usage_bits = usage_bits | 4
  }
  if usage_bits == 0 {
    usage_bits = 1
  }
  match @mtl.Texture::create(
    state.device,
    desc.width,
    desc.height,
    fmt_code,
    mip_levels~,
    layers~,
    samples~,
    is_cube~,
    usage_bits~,
  ) {
    Some(tex) => {
      if data.length() > 0 && samples == 1 {
        let bpp = mtl_format_bpp(desc.format)
        let slice_bytes = desc.width * desc.height * bpp
        for layer = 0; layer < layers; layer = layer + 1 {
          let start = layer * slice_bytes
          if start + slice_bytes <= data.length() {
            let slice = if layer == 0 && layers == 1 {
              data
            } else {
              Bytes::from_array(data[start:start + slice_bytes].to_array())
            }
            if !tex.upload_region(0, 0, desc.width, desc.height, layer, 0, slice) {
              tex.destroy()
              self.fail("Metal texture initial upload failed")
              return (0 : UInt64)
            }
          }
        }
        if mip_levels > 1 {
          let _ = tex.generate_mipmaps()
        }
      }
      self.textures.insert(
        {
          device: state.device,
          tex,
          width: desc.width,
          height: desc.height,
          format: desc.format,
          is_depth: is_depth_format(desc.format),
          mip_levels,
          layers,
        },
      )
    }
    None => {
      self.fail("Metal texture creation failed")
      (0 : UInt64)
    }
  }
}

fn MetalDriver::create_texture_mipmapped_impl(
  self : MetalDriver,
  state : MtlDeviceState,
  w : Int,
  h : Int,
  format : @types.TextureFormat,
  pixels : Bytes,
) -> UInt64 {
  let levels = mtl_calc_mip_levels(w, h)
  let desc = @types.TextureDesc::new(
    w,
    h,
    format,
    usage=@types.TextureUsage::sampled()
      .combine(@types.TextureUsage::copy_src())
      .combine(@types.TextureUsage::copy_dst()),
    mip_levels=levels,
  )
  self.create_texture_impl(state, desc, pixels)
}

fn MetalDriver::create_texture_array_impl(
  self : MetalDriver,
  state : MtlDeviceState,
  w : Int,
  h : Int,
  layers : Int,
  format : @types.TextureFormat,
  pixels : Bytes,
) -> UInt64 {
  let desc = @types.TextureDesc::new(
    w,
    h,
    format,
    usage=@types.TextureUsage::sampled()
      .combine(@types.TextureUsage::copy_src())
      .combine(@types.TextureUsage::copy_dst()),
    dimension=@types.TextureDimension::D2Array(layers),
  )
  self.create_texture_impl(state, desc, pixels)
}

fn MetalDriver::create_cubemap_impl(
  self : MetalDriver,
  state : MtlDeviceState,
  size : Int,
  format : @types.TextureFormat,
  faces : Array[Bytes],
) -> UInt64 {
  let fmt_code = mtl_format_code(format)
  match @mtl.Texture::create(
    state.device,
    size,
    size,
    fmt_code,
    mip_levels=1,
    layers=6,
    samples=1,
    is_cube=true,
    usage_bits=5,
  ) {
    Some(tex) => {
      let n = if faces.length() < 6 { faces.length() } else { 6 }
      for f = 0; f < n; f = f + 1 {
        if faces[f].length() > 0 {
          if !tex.upload_region(0, 0, size, size, f, 0, faces[f]) {
            tex.destroy()
            self.fail("Metal cubemap face upload failed")
            return (0 : UInt64)
          }
        }
      }
      self.textures.insert(
        {
          device: state.device,
          tex,
          width: size,
          height: size,
          format,
          is_depth: is_depth_format(format),
          mip_levels: 1,
          layers: 6,
        },
      )
    }
    None => {
      self.fail("Metal cubemap creation failed")
      (0 : UInt64)
    }
  }
}

fn MetalDriver::create_cubemap_mipmapped_impl(
  self : MetalDriver,
  state : MtlDeviceState,
  size : Int,
  format : @types.TextureFormat,
  levels : Array[Array[Bytes]],
) -> UInt64 {
  let mip_count = if levels.length() > 0 { levels.length() } else { 1 }
  let fmt_code = mtl_format_code(format)
  match @mtl.Texture::create(
    state.device,
    size,
    size,
    fmt_code,
    mip_levels=mip_count,
    layers=6,
    samples=1,
    is_cube=true,
    usage_bits=5,
  ) {
    Some(tex) => {
      for m = 0; m < mip_count; m = m + 1 {
        let mw = if (size >> m) > 0 { size >> m } else { 1 }
        let faces = levels[m]
        let fn_count = if faces.length() < 6 { faces.length() } else { 6 }
        for f = 0; f < fn_count; f = f + 1 {
          if faces[f].length() > 0 {
            if !tex.upload_region(0, 0, mw, mw, f, m, faces[f]) {
              tex.destroy()
              self.fail("Metal mipmapped cubemap upload failed")
              return (0 : UInt64)
            }
          }
        }
      }
      self.textures.insert(
        {
          device: state.device,
          tex,
          width: size,
          height: size,
          format,
          is_depth: is_depth_format(format),
          mip_levels: mip_count,
          layers: 6,
        },
      )
    }
    None => {
      self.fail("Metal mipmapped cubemap creation failed")
      (0 : UInt64)
    }
  }
}

fn MetalDriver::create_sampler_impl(
  self : MetalDriver,
  state : MtlDeviceState,
  desc : @types.SamplerDesc,
) -> UInt64 {
  let min_linear = desc.min == @types.Filter::Linear
  let mag_linear = desc.mag == @types.Filter::Linear
  let mip_linear = desc.mipmap == @types.Filter::Linear
  let border = match desc.border_color {
    @types.BorderColor::TransparentBlack => 0
    @types.BorderColor::OpaqueBlack => 1
    @types.BorderColor::OpaqueWhite => 2
  }
  let cmp = match desc.compare_op {
    Some(op) => mtl_compare_code(op)
    None => -1
  }
  let addr = mtl_address_mode_code(desc.address)
  match @mtl.Sampler::create(
    state.device,
    min_linear,
    mag_linear,
    mip_linear,
    addr,
    addr,
    addr,
    border,
    desc.anisotropy,
    desc.min_lod,
    desc.max_lod,
    cmp,
  ) {
    Some(sampler) => self.samplers.insert({ sampler, })
    None => {
      self.fail("Metal sampler creation failed")
      (0 : UInt64)
    }
  }
}

fn mtl_resolve_target_blend(
  target : @types.ColorTargetState,
) -> (Int, Int, Int, Int, Int, Int, Int, Int) {
  let mask = if target.write { 0x0F } else { 0 }
  match target.blend_state {
    Some(bs) =>
      (
        1,
        mtl_blend_factor_code(bs.src_color),
        mtl_blend_factor_code(bs.dst_color),
        mtl_blend_op_code(bs.color_op),
        mtl_blend_factor_code(bs.src_alpha),
        mtl_blend_factor_code(bs.dst_alpha),
        mtl_blend_op_code(bs.alpha_op),
        mask,
      )
    None =>
      match target.blend_mode {
        None | Some(@types.BlendMode::Opaque) => (0, 1, 0, 0, 1, 0, 0, mask)
        Some(@types.BlendMode::Alpha) => (1, 6, 7, 0, 1, 7, 0, mask)
        Some(@types.BlendMode::Premultiplied) => (1, 1, 7, 0, 1, 7, 0, mask)
        Some(@types.BlendMode::Additive) => (1, 6, 1, 0, 1, 1, 0, mask)
        Some(@types.BlendMode::Multiply) => (1, 4, 7, 0, 1, 7, 0, mask)
        Some(@types.BlendMode::DstIn) => (1, 0, 6, 0, 0, 6, 0, mask)
        Some(@types.BlendMode::SrcIn) => (1, 8, 0, 0, 8, 0, 0, mask)
        Some(@types.BlendMode::Clear) => (1, 0, 0, 0, 0, 0, 0, mask)
      }
  }
}

fn MetalDriver::create_graphics_pipeline_impl(
  self : MetalDriver,
  device : @mtl.Device,
  desc : @types.PipelineDesc,
  default_color_format? : @types.TextureFormat = @types.TextureFormat::RGBA8,
) -> UInt64 {
  // Reject raw SPIR-V magic word cleanly with an actionable error.
  if desc.vert.length() > 0 && desc.vert[0] == (0x07230203 : UInt32) {
    self.fail("Metal backend requires MSL shaders (received SPIR-V bytecode)")
    return (0 : UInt64)
  }
  let vs_meta = parse_msl_meta(desc.vert)
  let fs_meta = if desc.frag.length() > 0 {
    parse_msl_meta(desc.frag)
  } else {
    {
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
  let ref_ubos = merge_sorted_unique(vs_meta.ubos, fs_meta.ubos)
  let ref_ssbos = merge_sorted_unique(vs_meta.ssbos, fs_meta.ssbos)
  let ref_texs = merge_sorted_unique(vs_meta.texs, fs_meta.texs)
  let ref_rwtexs = merge_sorted_unique(vs_meta.rwtexs, fs_meta.rwtexs)

  let ubo_regs = mtl_resolve_slot_bindings(
    desc.uniform_slots,
    desc.uniform_bindings,
    ref_ubos,
    0,
  )
  let tex_regs = mtl_resolve_slot_bindings(
    desc.texture_slots,
    desc.texture_bindings,
    ref_texs,
    desc.uniform_slots,
  )
  let storage_regs = mtl_resolve_slot_bindings(
    desc.storage_slots,
    desc.storage_bindings,
    ref_ssbos,
    desc.uniform_slots + desc.texture_slots,
  )
  let rwtex_regs = mtl_resolve_slot_bindings(
    desc.storage_image_slots,
    desc.storage_image_bindings,
    ref_rwtexs,
    desc.uniform_slots + desc.texture_slots + desc.storage_slots,
  )
  let has_bindless = desc.bindless_heap is Some(_) || fs_meta.has_bindless

  let ds = desc.depth_or_default()
  let has_depth_fmt = ds.format is Some(_)
  let depth_enable = ds.depth_test && (has_depth_fmt || ds.depth_only)
  let dsv_fmt = match ds.format {
    Some(f) => mtl_format_code(f)
    None =>
      if ds.depth_test || ds.write || ds.depth_only {
        mtl_format_code(@types.TextureFormat::Depth32F)
      } else {
        -1
      }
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
  let state = FixedArray::make(24, (0 : Int32))
  state[0] = 1
  state[1] = topology
  state[2] = cull
  state[3] = front_ccw
  state[4] = samples
  state[5] = if depth_enable { 1 } else { 0 }
  state[6] = if ds.write { 1 } else { 0 }
  state[7] = mtl_compare_code(ds.compare)
  state[8] = dsv_fmt
  state[9] = if ds.depth_only { 1 } else { 0 }
  match ds.stencil {
    Some(st) => {
      state[10] = 1
      state[11] = st.compare_mask.reinterpret_as_int()
      state[12] = st.write_mask.reinterpret_as_int()
      state[13] = mtl_stencil_op_code(st.front.fail_op)
      state[14] = mtl_stencil_op_code(st.front.depth_fail_op)
      state[15] = mtl_stencil_op_code(st.front.pass_op)
      state[16] = mtl_compare_code(st.front.compare_op)
      state[17] = mtl_stencil_op_code(st.back.fail_op)
      state[18] = mtl_stencil_op_code(st.back.depth_fail_op)
      state[19] = mtl_stencil_op_code(st.back.pass_op)
      state[20] = mtl_compare_code(st.back.compare_op)
      state[22] = 1
      state[23] = st.reference.reinterpret_as_int()
    }
    None => ()
  }
  state[21] = if ds.bias { 1 } else { 0 }

  // Pack color targets & blend states
  let color_count = if ds.depth_only {
    0
  } else if desc.color_targets.length() > 0 {
    desc.color_targets.length()
  } else {
    1
  }
  let color_formats = FixedArray::make(color_count, (0 : Int32))
  let blend_params = FixedArray::make(color_count * 8, (0 : Int32))
  for i = 0; i < color_count; i = i + 1 {
    let target = desc.color_target(i)
    let fmt = match target.format {
      Some(f) => f
      None => default_color_format
    }
    color_formats[i] = mtl_format_code(fmt)
    let (en, sr, dr, ro, sa, da, ao, mask) = mtl_resolve_target_blend(target)
    let base = i * 8
    blend_params[base + 0] = en
    blend_params[base + 1] = sr
    blend_params[base + 2] = dr
    blend_params[base + 3] = ro
    blend_params[base + 4] = sa
    blend_params[base + 5] = da
    blend_params[base + 6] = ao
    blend_params[base + 7] = mask
  }

  // Pack vertex layouts & attributes (supporting both vertex_layouts and vertex_formats shorthand)
  let use_layouts = desc.vertex_layouts.length() > 0
  let layout_count = if use_layouts {
    desc.vertex_layouts.length()
  } else if desc.vertex_formats.length() > 0 {
    1
  } else {
    0
  }
  let mut attr_total = 0
  if use_layouts {
    for i = 0; i < layout_count; i = i + 1 {
      attr_total = attr_total + desc.vertex_layouts[i].attributes.length()
    }
  } else {
    attr_total = desc.vertex_formats.length()
  }
  let vtx_layouts = FixedArray::make(layout_count * 3, (0 : Int32))
  let vtx_attrs = FixedArray::make(attr_total * 4, (0 : Int32))
  let mut ai = 0
  if use_layouts {
    for slot = 0; slot < layout_count; slot = slot + 1 {
      let vl = desc.vertex_layouts[slot]
      vtx_layouts[slot * 3 + 0] = slot
      vtx_layouts[slot * 3 + 1] = vl.stride
      vtx_layouts[slot * 3 + 2] = if vl.step_mode == @types.VertexStepMode::Instance {
        1
      } else {
        0
      }
      for attr in vl.attributes {
        vtx_attrs[ai * 4 + 0] = attr.location
        vtx_attrs[ai * 4 + 1] = mtl_vertex_format_code(attr.format)
        vtx_attrs[ai * 4 + 2] = attr.offset
        vtx_attrs[ai * 4 + 3] = slot
        ai = ai + 1
      }
    }
  } else if desc.vertex_formats.length() > 0 {
    let mut off = 0
    for fi = 0; fi < desc.vertex_formats.length(); fi = fi + 1 {
      let vf = desc.vertex_formats[fi]
      vtx_attrs[ai * 4 + 0] = fi
      vtx_attrs[ai * 4 + 1] = mtl_vertex_format_code(vf)
      vtx_attrs[ai * 4 + 2] = off
      vtx_attrs[ai * 4 + 3] = 0
      off = off + vf.bytes()
      ai = ai + 1
    }
    vtx_layouts[0] = 0
    vtx_layouts[1] = off
    vtx_layouts[2] = 0
  }

  match @mtl.RenderPipeline::create(
    device,
    desc.vert,
    desc.frag,
    desc.vert_entry,
    desc.frag_entry,
    state,
    ds.bias_constant,
    ds.bias_slope,
    color_formats,
    blend_params,
    vtx_layouts,
    vtx_attrs,
  ) {
    Some(pipe) =>
      self.pipelines.insert(
        {
          kind: MtlPipeKind::Graphics(
            pipe,
            ubo_regs,
            tex_regs,
            storage_regs,
            rwtex_regs,
            has_bindless,
          ),
        },
      )
    None => {
      self.fail("Metal RenderPipeline creation failed")
      (0 : UInt64)
    }
  }
}

fn MetalDriver::create_compute_pipeline_impl(
  self : MetalDriver,
  state : MtlDeviceState,
  cs : FixedArray[UInt32],
  uniform_slots : Int,
  storage_slots : Int,
  storage_image_slots : Int,
) -> UInt64 {
  if cs.length() > 0 && cs[0] == (0x07230203 : UInt32) {
    self.fail("Metal backend requires MSL compute shaders (received SPIR-V)")
    return (0 : UInt64)
  }
  let meta = parse_msl_meta(cs)
  let ubo_regs = mtl_resolve_slot_bindings(uniform_slots, [], meta.ubos, 0)
  let storage_regs = mtl_resolve_slot_bindings(
    storage_slots,
    [],
    meta.ssbos,
    uniform_slots,
  )
  let rwtex_regs = mtl_resolve_slot_bindings(
    storage_image_slots,
    [],
    meta.rwtexs,
    uniform_slots + storage_slots,
  )
  match @mtl.ComputePipeline::create(
    state.device,
    cs,
    meta.local_x,
    meta.local_y,
    meta.local_z,
  ) {
    Some(pipe) =>
      self.pipelines.insert(
        { kind: MtlPipeKind::Compute(pipe, ubo_regs, storage_regs, rwtex_regs) },
      )
    None => {
      self.fail("Metal ComputePipeline creation failed")
      (0 : UInt64)
    }
  }
}
