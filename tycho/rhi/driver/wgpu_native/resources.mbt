// Native WebGPU driver — buffers, textures, mipmaps, cubemaps, samplers,
// bindless heaps, and graphics/compute pipelines.

fn WgpuNativeDriver::create_buffer_impl(
  self : WgpuNativeDriver,
  dev : WgpuDeviceState,
  size : Int,
  usage : @types.BufferUsage,
) -> UInt64 {
  let buffer = try {
    dev.device.create_buffer(
      size,
      usage=@wgpu_common.to_wgpu_buffer_usage(usage, always_copy=true),
    )
  } catch {
    e => {
      self.fail(wgpu_error_text("creating the WebGPU buffer", e))
      return (0 : UInt64)
    }
  }
  self.buffers.insert({ device: dev.device, buffer, size })
}

fn WgpuNativeDriver::upload_bytes_impl(
  self : WgpuNativeDriver,
  buf : WgpuBufferState,
  data : Bytes,
  offset : Int,
  count : Int,
) -> Int32 {
  let n = if count < 0 { data.length() } else { count }
  if n == 0 {
    return (0 : Int32)
  }
  if n < 0 || n > data.length() {
    self.fail(
      "a buffer upload of \{n} bytes exceeds the \{data.length()}-byte payload",
    )
    return (-1 : Int32)
  }
  if offset < 0 || offset + n > buf.size {
    self.fail("the buffer upload exceeds the buffer size")
    return (-1 : Int32)
  }
  let payload = if n == data.length() {
    data
  } else {
    Bytes::makei(n, fn(i) { data[i] })
  }
  try {
    buf.buffer.write(payload, offset~)
    (0 : Int32)
  } catch {
    e => {
      self.fail(wgpu_error_text("uploading into the WebGPU buffer", e))
      (-1 : Int32)
    }
  }
}

fn WgpuNativeDriver::upload_floats_impl(
  self : WgpuNativeDriver,
  buf : WgpuBufferState,
  data : FixedArray[Float],
  offset : Int,
  count : Int,
) -> Int32 {
  let n = if count < 0 { data.length() } else { count }
  if n == 0 {
    return (0 : Int32)
  }
  let slice = if n == data.length() {
    data
  } else {
    FixedArray::makei(n, fn(i) { data[i] })
  }
  try {
    buf.buffer.write_floats(slice, offset~)
    (0 : Int32)
  } catch {
    e => {
      self.fail(wgpu_error_text("uploading floats into the WebGPU buffer", e))
      (-1 : Int32)
    }
  }
}

fn WgpuNativeDriver::download_buffer_impl(
  self : WgpuNativeDriver,
  buf : WgpuBufferState,
  out : FixedArray[Bytes],
) -> Int32 {
  try {
    let bytes = buf.buffer.readback(buf.device)
    if out.length() > 0 {
      out[0] = bytes
    }
    (0 : Int32)
  } catch {
    e => {
      self.fail(wgpu_error_text("reading back the WebGPU buffer", e))
      (-1 : Int32)
    }
  }
}

// 2x2 box-filter downsample for 4-byte (RGBA8/BGRA8) and 1-byte (R8) textures.
fn downsample_box(src : Bytes, sw : Int, sh : Int, bpp : Int) -> (Int, Int, Bytes) {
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
      let i00 = (sy0 * sw + sx0) * bpp
      let i10 = (sy0 * sw + sx1) * bpp
      let i01 = (sy1 * sw + sx0) * bpp
      let i11 = (sy1 * sw + sx1) * bpp
      for c = 0; c < bpp; c = c + 1 {
        let sum = src[i00 + c].to_int() +
          src[i10 + c].to_int() +
          src[i01 + c].to_int() +
          src[i11 + c].to_int()
        out[dst_off + c] = ((sum + 2) / 4).to_byte()
      }
    }
  }
  (dw, dh, Bytes::from_array(out[:]))
}

fn WgpuNativeDriver::create_texture_impl(
  self : WgpuNativeDriver,
  dev : WgpuDeviceState,
  desc : @types.TextureDesc,
  data : Bytes,
) -> UInt64 {
  let (layers, is_cubemap) = match desc.dimension {
    @types.TextureDimension::D2 => (1, false)
    @types.TextureDimension::D2Array(n) => (if n < 1 { 1 } else { n }, false)
    @types.TextureDimension::Cube => (6, true)
  }
  let mips = @wgpu_common.resolve_mip_levels(
    desc.width,
    desc.height,
    desc.mip_levels,
  )
  let samples = @wgpu_common.to_wgpu_samples(desc.samples)
  let is_depth = @wgpu_common.is_depth_format(desc.format)
  let wfmt = @wgpu_common.to_wgpu_format(desc.format)
  let mut wusage = @wgpu_common.to_wgpu_texture_usage(desc.usage, desc.format)
  if !is_depth && samples == 1 {
    wusage = wusage.combine(@wgpu.TextureUsage::copy_src()).combine(
      @wgpu.TextureUsage::copy_dst(),
    )
    if !wusage.contains(@wgpu.TextureUsage::sampled()) {
      wusage = wusage.combine(@wgpu.TextureUsage::sampled())
    }
  }
  let tex = try {
    dev.device.create_texture_ex(
      desc.width,
      desc.height,
      layers~,
      mip_levels=mips,
      is_cubemap~,
      format=wfmt,
      usage=wusage,
      samples~,
    )
  } catch {
    e => {
      self.fail(wgpu_error_text("creating the WebGPU texture", e))
      return (0 : UInt64)
    }
  }
  if data.length() > 0 && !is_depth {
    let bpp = wfmt.texel_bytes()
    let layer_bytes = desc.width * desc.height * bpp
    try {
      if layers == 1 {
        tex.write_subregion(0, 0, desc.width, desc.height, data, mip_level=0)
        if mips > 1 && (bpp == 4 || bpp == 1) {
          let mut cur_w = desc.width
          let mut cur_h = desc.height
          let mut cur_data = data
          for level = 1; level < mips; level = level + 1 {
            let (nw, nh, ndata) = downsample_box(cur_data, cur_w, cur_h, bpp)
            tex.write_subregion(0, 0, nw, nh, ndata, mip_level=level)
            cur_w = nw
            cur_h = nh
            cur_data = ndata
          }
        }
      } else {
        for layer = 0; layer < layers; layer = layer + 1 {
          let off = layer * layer_bytes
          if off + layer_bytes <= data.length() {
            let slice = Bytes::makei(layer_bytes, fn(i) { data[off + i] })
            tex.write_subregion(
              0,
              0,
              desc.width,
              desc.height,
              slice,
              mip_level=0,
              array_layer=layer,
            )
          }
        }
      }
    } catch {
      e => {
        tex.destroy()
        self.fail(wgpu_error_text("uploading initial WebGPU texture data", e))
        return (0 : UInt64)
      }
    }
  }
  self.textures.insert(
    {
      tex,
      device: dev.device,
      width: desc.width,
      height: desc.height,
      layers,
      mip_levels: mips,
      format: desc.format,
      is_depth,
      samples,
    },
  )
}

fn WgpuNativeDriver::create_cubemap_impl(
  self : WgpuNativeDriver,
  dev : WgpuDeviceState,
  size : Int,
  format : @types.TextureFormat,
  faces : Array[Bytes],
) -> UInt64 {
  let wfmt = @wgpu_common.to_wgpu_format(format)
  let usage = @wgpu.TextureUsage::sampled()
    .combine(@wgpu.TextureUsage::copy_dst())
    .combine(@wgpu.TextureUsage::copy_src())
  let tex = try {
    dev.device.create_texture_ex(
      size,
      size,
      layers=6,
      mip_levels=1,
      is_cubemap=true,
      format=wfmt,
      usage~,
    )
  } catch {
    e => {
      self.fail(wgpu_error_text("creating the WebGPU cubemap", e))
      return (0 : UInt64)
    }
  }
  let n = if faces.length() < 6 { faces.length() } else { 6 }
  try {
    for f = 0; f < n; f = f + 1 {
      if faces[f].length() > 0 {
        tex.write_subregion(
          0,
          0,
          size,
          size,
          faces[f],
          mip_level=0,
          array_layer=f,
        )
      }
    }
  } catch {
    e => {
      tex.destroy()
      self.fail(wgpu_error_text("uploading WebGPU cubemap faces", e))
      return (0 : UInt64)
    }
  }
  self.textures.insert(
    {
      tex,
      device: dev.device,
      width: size,
      height: size,
      layers: 6,
      mip_levels: 1,
      format,
      is_depth: @wgpu_common.is_depth_format(format),
      samples: 1,
    },
  )
}

fn WgpuNativeDriver::create_cubemap_mipmapped_impl(
  self : WgpuNativeDriver,
  dev : WgpuDeviceState,
  size : Int,
  format : @types.TextureFormat,
  levels : Array[Array[Bytes]],
) -> UInt64 {
  let mips = if levels.length() > 0 { levels.length() } else { 1 }
  let wfmt = @wgpu_common.to_wgpu_format(format)
  let usage = @wgpu.TextureUsage::sampled()
    .combine(@wgpu.TextureUsage::copy_dst())
    .combine(@wgpu.TextureUsage::copy_src())
  let tex = try {
    dev.device.create_texture_ex(
      size,
      size,
      layers=6,
      mip_levels=mips,
      is_cubemap=true,
      format=wfmt,
      usage~,
    )
  } catch {
    e => {
      self.fail(wgpu_error_text("creating the mipmapped WebGPU cubemap", e))
      return (0 : UInt64)
    }
  }
  try {
    for m = 0; m < mips; m = m + 1 {
      let ms_raw = size >> m
      let ms = if ms_raw > 0 { ms_raw } else { 1 }
      let faces = levels[m]
      let n = if faces.length() < 6 { faces.length() } else { 6 }
      for f = 0; f < n; f = f + 1 {
        if faces[f].length() > 0 {
          tex.write_subregion(
            0,
            0,
            ms,
            ms,
            faces[f],
            mip_level=m,
            array_layer=f,
          )
        }
      }
    }
  } catch {
    e => {
      tex.destroy()
      self.fail(wgpu_error_text("uploading mipmapped WebGPU cubemap faces", e))
      return (0 : UInt64)
    }
  }
  self.textures.insert(
    {
      tex,
      device: dev.device,
      width: size,
      height: size,
      layers: 6,
      mip_levels: mips,
      format,
      is_depth: @wgpu_common.is_depth_format(format),
      samples: 1,
    },
  )
}

fn WgpuNativeDriver::readback_texture_mip_impl(
  self : WgpuNativeDriver,
  state : WgpuTextureState,
  mip_level : Int,
) -> FixedArray[Byte]? {
  if state.is_depth {
    self.fail("depth readback is not implemented on the WebGPU backend")
    return None
  }
  if state.samples > 1 {
    self.fail(
      "a multisampled attachment cannot be read back; give the render pass a resolve_texture",
    )
    return None
  }
  let bytes = try {
    state.tex.readback_mip(
      state.device,
      @wgpu_common.to_wgpu_format(state.format),
      mip_level~,
    )
  } catch {
    e => {
      self.fail(wgpu_error_text("reading back the WebGPU texture", e))
      return None
    }
  }
  Some(FixedArray::makei(bytes.length(), fn(i) { bytes[i] }))
}

fn to_wgpu_border_color(c : @types.BorderColor) -> @wgpu.BorderColor {
  match c {
    @types.BorderColor::TransparentBlack => @wgpu.BorderColor::TransparentBlack
    @types.BorderColor::OpaqueBlack => @wgpu.BorderColor::OpaqueBlack
    @types.BorderColor::OpaqueWhite => @wgpu.BorderColor::OpaqueWhite
  }
}

fn WgpuNativeDriver::create_sampler_impl(
  self : WgpuNativeDriver,
  dev : WgpuDeviceState,
  desc : @types.SamplerDesc,
) -> UInt64 {
  let webgpu_desc = match
    @wgpu_common.to_wgpu_sampler_desc(desc, allow_border_clamp=true) {
    Ok(sd) => sd
    Err(msg) => {
      self.fail(msg)
      return (0 : UInt64)
    }
  }
  let clamp_to_border = desc.address == @types.AddressMode::ClampToBorder &&
    dev.device.supports_clamp_to_border()
  let border_color = to_wgpu_border_color(desc.border_color)
  let sampler = try {
    dev.device.create_sampler_ex(
      desc=webgpu_desc,
      clamp_to_border~,
      border_color~,
    )
  } catch {
    e => {
      self.fail(wgpu_error_text("creating the WebGPU sampler", e))
      return (0 : UInt64)
    }
  }
  self.samplers.insert({ sampler, })
}

fn to_bgl0_entries(
  reflected : Array[@wgpu_common.WgslBinding],
) -> (Array[@wgpu.BindGroupLayoutEntryDesc], Map[Int, Bool]) {
  let out : Array[@wgpu.BindGroupLayoutEntryDesc] = []
  let decl : Map[Int, Bool] = Map([])
  for b in reflected {
    out.push(
      {
        binding: b.binding,
        kind: b.kind,
        visibility: b.visibility,
        extra: b.extra,
      },
    )
    decl[b.binding] = true
  }
  (out, decl)
}

fn WgpuNativeDriver::create_pipeline_impl(
  self : WgpuNativeDriver,
  dev : WgpuDeviceState,
  desc : @types.PipelineDesc,
  fallback_format : @types.TextureFormat,
) -> UInt64 {
  if desc.accel_slots > 0 {
    self.fail("WebGPU does not support hardware ray-query acceleration structures")
    return (0 : UInt64)
  }
  if desc.push_constant_size < 0 || desc.push_constant_size > 256 {
    self.fail("push constant blocks are at most 256 bytes on the WebGPU backend")
    return (0 : UInt64)
  }
  let ds = desc.depth_or_default()
  if ds.depth_only && ds.format is None {
    self.fail("a depth-only pipeline needs a depth format")
    return (0 : UInt64)
  }
  let vert_wgsl = match @wgpu_common.validate_wgsl_words(desc.vert, "vertex") {
    Ok(text) => text
    Err(msg) => {
      self.fail("create_graphics_pipeline: \{msg}")
      return (0 : UInt64)
    }
  }
  let frag_wgsl : String? = if ds.depth_only {
    None
  } else {
    match @wgpu_common.validate_wgsl_words(desc.frag, "fragment") {
      Ok(text) => Some(text)
      Err(msg) => {
        self.fail("create_graphics_pipeline: \{msg}")
        return (0 : UInt64)
      }
    }
  }
  let vs = try {
    dev.device.create_shader(vert_wgsl)
  } catch {
    e => {
      self.fail(wgpu_error_text("creating the WebGPU vertex shader", e))
      return (0 : UInt64)
    }
  }
  let fs : @wgpu.Shader? = match frag_wgsl {
    Some(text) =>
      try {
        Some(dev.device.create_shader(text))
      } catch {
        e => {
          vs.destroy()
          self.fail(wgpu_error_text("creating the WebGPU fragment shader", e))
          return (0 : UInt64)
        }
      }
    None => None
  }
  // Build color targets (0 targets for depth-only, 1..N for single/MRT).
  let color_targets : Array[@wgpu.ColorTargetDesc] = []
  if !ds.depth_only {
    let raw_targets = desc.color_target_states()
    if raw_targets.length() == 0 {
      color_targets.push(
        @wgpu.ColorTargetDesc::new(@wgpu_common.to_wgpu_format(fallback_format)),
      )
    } else {
      for ct in raw_targets {
        let cfmt = match ct.format {
          Some(f) => f
          None => fallback_format
        }
        let blend = @wgpu_common.to_wgpu_blend_state(ct)
        color_targets.push(
          {
            format: @wgpu_common.to_wgpu_format(cfmt),
            write: ct.write,
            blend,
          },
        )
      }
    }
  }
  let samples = @wgpu_common.to_wgpu_samples(desc.raster.samples)
  let layouts = @wgpu_common.to_wgpu_vertex_layouts(desc)
  let wds : @wgpu.DepthStencilState? = match desc.depth_stencil {
    Some(st) => Some(@wgpu_common.to_wgpu_depth_stencil(st))
    None => None
  }
  // Reflect `@group(0)` bindings from WGSL to construct an exact explicit layout.
  let vb = @wgpu_common.reflect_wgsl_stage(vert_wgsl, 1)
  let fb = match frag_wgsl {
    Some(text) => @wgpu_common.reflect_wgsl_stage(text, 2)
    None => []
  }
  let merged = @wgpu_common.merge_wgsl_bindings(vb, fb)
  let (bgl0_entries, declared_bindings) = to_bgl0_entries(merged)
  let uses_g1 = match frag_wgsl {
    Some(text) => @wgpu_common.wgsl_uses_group1(text)
    None => false
  }
  let bindless_heap : @wgpu.BindlessHeap? = if uses_g1 {
    match desc.bindless_heap {
      Some(hid) =>
        match self.bindless.get(hid) {
          Some(bh) => Some(bh.heap)
          None => {
            vs.destroy()
            match fs {
              Some(s) => s.destroy()
              None => ()
            }
            self.fail("create_graphics_pipeline: unknown WebGPU bindless heap id")
            return (0 : UInt64)
          }
        }
      None => None
    }
  } else {
    None
  }
  let pipe = try {
    dev.device.create_render_pipeline_ex(
      vs,
      fs,
      vs_entry=desc.vert_entry,
      fs_entry=desc.frag_entry,
      color_targets~,
      topology=@wgpu_common.to_wgpu_topology(desc.raster.topology),
      cull_mode=@wgpu_common.to_wgpu_cull_mode(desc.raster.cull_mode),
      front_face=@wgpu_common.to_wgpu_front_face(desc.raster.front_face),
      vertex_layouts=layouts,
      samples~,
      depth_stencil?=wds,
      bgl0=bgl0_entries,
      bindless?=bindless_heap,
    )
  } catch {
    e => {
      vs.destroy()
      match fs {
        Some(shader) => shader.destroy()
        None => ()
      }
      self.fail(wgpu_error_text("creating the WebGPU render pipeline", e))
      return (0 : UInt64)
    }
  }
  vs.destroy()
  match fs {
    Some(shader) => shader.destroy()
    None => ()
  }
  let plan = @wgpu_common.plan_pipeline_bindings(desc)
  let storage_bindings = @wgpu_common.resolve_storage_bindings(desc)
  let storage_image_bindings = @wgpu_common.resolve_storage_image_bindings(desc)
  self.pipelines.insert(
    {
      pipe,
      is_compute: false,
      plan,
      storage_bindings,
      storage_image_bindings,
      declared_bindings,
      has_bindless: bindless_heap is Some(_),
    },
  )
}

fn WgpuNativeDriver::create_compute_pipeline_impl(
  self : WgpuNativeDriver,
  dev : WgpuDeviceState,
  words : FixedArray[UInt32],
  push_bytes_hint : Int,
) -> UInt64 {
  let wgsl = match @wgpu_common.validate_wgsl_words(words, "compute") {
    Ok(text) => text
    Err(msg) => {
      self.fail("create_compute_pipeline: \{msg}")
      return (0 : UInt64)
    }
  }
  let cs = try {
    dev.device.create_shader(wgsl)
  } catch {
    e => {
      self.fail(wgpu_error_text("creating the WebGPU compute shader", e))
      return (0 : UInt64)
    }
  }
  let reflected = @wgpu_common.reflect_wgsl_stage(wgsl, 4)
  let (bgl0_entries, declared_bindings) = to_bgl0_entries(reflected)
  let entry = @wgpu_common.wgsl_compute_entry_point(wgsl)
  let pipe = try {
    dev.device.create_compute_pipeline(cs, entry~, bgl0=bgl0_entries)
  } catch {
    e => {
      cs.destroy()
      self.fail(wgpu_error_text("creating the WebGPU compute pipeline", e))
      return (0 : UInt64)
    }
  }
  cs.destroy()
  let u_list : Array[Int] = []
  let s_list : Array[Int] = []
  let si_list : Array[Int] = []
  let t_list : Array[Int] = []
  let mut push_binding = 31
  let mut has_push_ubo = false
  for b in reflected {
    if b.kind == 0 {
      if b.binding == 31 {
        has_push_ubo = true
        push_binding = 31
      } else {
        u_list.push(b.binding)
      }
    } else if b.kind == 1 || b.kind == 2 {
      s_list.push(b.binding)
    } else if b.kind == 8 || b.kind == 9 {
      si_list.push(b.binding)
    } else if b.kind == 6 || b.kind == 7 || b.kind == 10 {
      t_list.push(b.binding)
    }
  }
  u_list.sort()
  s_list.sort()
  si_list.sort()
  t_list.sort()
  let uniform_bindings = FixedArray::makei(u_list.length(), fn(i) { u_list[i] })
  let storage_bindings = FixedArray::makei(s_list.length(), fn(i) { s_list[i] })
  let storage_image_bindings = FixedArray::makei(si_list.length(), fn(i) {
    si_list[i]
  })
  let texture_bindings = FixedArray::makei(t_list.length(), fn(i) { t_list[i] })
  let push_bytes = if has_push_ubo {
    if push_bytes_hint > 0 { push_bytes_hint } else { 256 }
  } else {
    push_bytes_hint
  }
  let plan : @wgpu_common.BindingPlan = {
    uniform_bindings,
    texture_bindings,
    texture_slots: texture_bindings.length(),
    texture_base: 0,
    sampler_base: 16,
    storage_base: 0,
    push_binding,
    push_bytes,
  }
  self.pipelines.insert(
    {
      pipe,
      is_compute: true,
      plan,
      storage_bindings,
      storage_image_bindings,
      declared_bindings,
      has_bindless: false,
    },
  )
}
