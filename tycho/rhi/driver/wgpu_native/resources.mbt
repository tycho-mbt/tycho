// Native WebGPU driver — buffers, textures, samplers, and pipelines.

fn pack_uint32(data : FixedArray[UInt32], count : Int) -> Bytes {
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

fn pack_uint16(data : FixedArray[UInt16], count : Int) -> Bytes {
  let out = FixedArray::make(count * 2, (0 : Byte))
  for i = 0; i < count; i = i + 1 {
    let v = data[i].to_int()
    out[i * 2] = (v & 0xFF).to_byte()
    out[i * 2 + 1] = ((v >> 8) & 0xFF).to_byte()
  }
  Bytes::from_array(out[:])
}

fn WgpuNativeDriver::create_buffer_impl(
  self : WgpuNativeDriver,
  dev : WgpuDeviceState,
  size : Int,
  usage : @types.BufferUsage,
) -> UInt64 {
  let buffer = try {
    dev.device.create_buffer(size, usage=wgpu_buffer_usage(usage))
  } catch {
    e => {
      self.fail(wgpu_error_text("creating the WebGPU buffer", e))
      return (0 : UInt64)
    }
  }
  self.buffers.insert({ buffer, size })
}

fn WgpuNativeDriver::upload_bytes_impl(
  self : WgpuNativeDriver,
  buf : WgpuBufferState,
  data : Bytes,
  offset : Int,
  count : Int,
) -> Int32 {
  let n = if count < 0 { data.length() } else { count }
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

fn WgpuNativeDriver::create_texture_impl(
  self : WgpuNativeDriver,
  dev : WgpuDeviceState,
  desc : @types.TextureDesc,
  data : Bytes,
) -> UInt64 {
  match desc.dimension {
    @types.TextureDimension::D2 => ()
    _ => {
      self.fail("the WebGPU backend only creates 2D textures so far")
      return (0 : UInt64)
    }
  }
  if desc.mip_levels > 1 {
    self.fail("mip chains are not implemented on the WebGPU backend yet")
    return (0 : UInt64)
  }
  let samples = match desc.samples {
    @types.SampleCount::X1 => 1
    _ => 4
  }
  let is_depth = is_depth_format(desc.format)
  if is_depth && desc.format != @types.TextureFormat::Depth32F {
    self.fail("the WebGPU depth path only allocates Depth32F so far")
    return (0 : UInt64)
  }
  let tex = try {
    if data.length() > 0 {
      dev.device.create_texture_with_data(
        desc.width,
        desc.height,
        format=wgpu_format_of(desc.format),
        usage=wgpu_texture_usage(desc.usage),
        data~,
      )
    } else {
      dev.device.create_texture(
        desc.width,
        desc.height,
        format=wgpu_format_of(desc.format),
        usage=wgpu_texture_usage(desc.usage),
        samples~,
      )
    }
  } catch {
    e => {
      self.fail(wgpu_error_text("creating the WebGPU texture", e))
      return (0 : UInt64)
    }
  }
  self.textures.insert(
    {
      tex,
      device: dev.device,
      width: desc.width,
      height: desc.height,
      format: desc.format,
      is_depth,
      samples,
    },
  )
}

fn WgpuNativeDriver::readback_texture_impl(
  self : WgpuNativeDriver,
  state : WgpuTextureState,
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
    state.tex.readback(state.device)
  } catch {
    e => {
      self.fail(wgpu_error_text("reading back the WebGPU texture", e))
      return None
    }
  }
  Some(FixedArray::makei(bytes.length(), fn(i) { bytes[i] }))
}

fn WgpuNativeDriver::create_sampler_impl(
  self : WgpuNativeDriver,
  dev : WgpuDeviceState,
  desc : @types.SamplerDesc,
) -> UInt64 {
  let address = match desc.address {
    @types.AddressMode::Repeat => @wgpu.AddressMode::Repeat
    @types.AddressMode::ClampToEdge => @wgpu.AddressMode::ClampToEdge
    @types.AddressMode::ClampToBorder => {
      self.fail("WebGPU has no border address mode")
      return (0 : UInt64)
    }
  }
  let webgpu_desc : @wgpu.SamplerDesc = {
    mag: wgpu_filter(desc.mag),
    min: wgpu_filter(desc.min),
    mipmap: wgpu_filter(desc.mipmap),
    address,
    min_lod: desc.min_lod,
    max_lod: desc.max_lod,
    anisotropy: desc.anisotropy,
    compare: match desc.compare_op {
      Some(op) => Some(wgpu_compare_op(op))
      None => None
    },
  }
  let sampler = try {
    dev.device.create_sampler(desc=webgpu_desc)
  } catch {
    e => {
      self.fail(wgpu_error_text("creating the WebGPU sampler", e))
      return (0 : UInt64)
    }
  }
  self.samplers.insert({ sampler, })
}

fn wgpu_vertex_layouts(
  desc : @types.PipelineDesc,
) -> Array[@wgpu.VertexBufferLayout] {
  let out : Array[@wgpu.VertexBufferLayout] = []
  if desc.vertex_layouts.length() > 0 {
    for layout in desc.vertex_layouts {
      let attributes : Array[@wgpu.VertexAttribute] = []
      for attribute in layout.attributes {
        attributes.push(
          @wgpu.VertexAttribute::new(
            attribute.location,
            wgpu_vertex_format(attribute.format),
            attribute.offset,
          ),
        )
      }
      out.push(
        @wgpu.VertexBufferLayout::new(
          layout.stride,
          attributes,
          step_mode=wgpu_step_mode(layout.step_mode),
        ),
      )
    }
  } else if desc.vertex_formats.length() > 0 {
    let attributes : Array[@wgpu.VertexAttribute] = []
    let mut offset = 0
    for i = 0; i < desc.vertex_formats.length(); i = i + 1 {
      let format = desc.vertex_formats[i]
      attributes.push(
        @wgpu.VertexAttribute::new(i, wgpu_vertex_format(format), offset),
      )
      offset = offset + format.bytes()
    }
    out.push(@wgpu.VertexBufferLayout::new(offset, attributes))
  }
  out
}

fn wgpu_push_binding(
  uniform_bindings : FixedArray[Int],
  texture_bindings : FixedArray[Int],
  texture_slots : Int,
) -> Int {
  let mut highest = -1
  for binding in uniform_bindings {
    if binding > highest {
      highest = binding
    }
  }
  for binding in texture_bindings {
    if binding > highest {
      highest = binding
    }
    let sampler = binding + texture_slots
    if sampler > highest {
      highest = sampler
    }
  }
  highest + 1
}

fn WgpuNativeDriver::create_pipeline_impl(
  self : WgpuNativeDriver,
  dev : WgpuDeviceState,
  desc : @types.PipelineDesc,
  fallback_format : @types.TextureFormat,
) -> UInt64 {
  if desc.storage_slots > 0 || desc.storage_image_slots > 0 || desc.accel_slots > 0 {
    self.fail(
      "the WebGPU backend binds no storage buffers, storage images or acceleration structures yet",
    )
    return (0 : UInt64)
  }
  if desc.push_constant_size < 0 || desc.push_constant_size > 256 {
    self.fail("push constant blocks are at most 256 bytes on the WebGPU backend")
    return (0 : UInt64)
  }
  let ds = desc.depth_or_default()
  if ds.stencil is Some(_) {
    self.fail("stencil state is not implemented on the WebGPU backend yet")
    return (0 : UInt64)
  }
  if ds.depth_only && ds.format is None {
    self.fail("a depth-only pipeline needs a depth format")
    return (0 : UInt64)
  }
  let samples = match desc.raster.samples {
    @types.SampleCount::X1 => 1
    _ => 4
  }
  if desc.color_target_states().length() > 1 {
    self.fail("the WebGPU backend writes one colour target so far")
    return (0 : UInt64)
  }
  let color_target = desc.color_target(0)
  if color_target.blend_mode is Some(_) || color_target.blend_state is Some(_) {
    self.fail("blending is not implemented on the WebGPU backend yet")
    return (0 : UInt64)
  }
  let color_fmt = match color_target.format {
    Some(f) => f
    None => fallback_format
  }
  let vs = try {
    dev.device.create_shader_from_words(desc.vert)
  } catch {
    e => {
      self.fail(wgpu_error_text("creating the WebGPU vertex shader", e))
      return (0 : UInt64)
    }
  }
  let fs : @wgpu.Shader? = if ds.depth_only {
    None
  } else {
    let shader = try {
      dev.device.create_shader_from_words(desc.frag)
    } catch {
      e => {
        vs.destroy()
        self.fail(wgpu_error_text("creating the WebGPU fragment shader", e))
        return (0 : UInt64)
      }
    }
    Some(shader)
  }
  let layouts = wgpu_vertex_layouts(desc)
  let pipe = try {
    match ds.format {
      Some(depth_format) =>
        dev.device.create_render_pipeline(
          vs,
          fs,
          vs_entry=desc.vert_entry,
          fs_entry=desc.frag_entry,
          format=wgpu_format_of(color_fmt),
          topology=wgpu_topology(desc.raster.topology),
          vertex_layouts=layouts,
          samples~,
          depth_format=Some(wgpu_format_of(depth_format)),
          depth_write=ds.write,
          depth_compare=wgpu_compare_op(ds.compare),
          depth_bias=if ds.bias { ds.bias_constant.to_int() } else { 0 },
          depth_bias_slope=if ds.bias { ds.bias_slope.to_double() } else { 0.0 },
        )
      None =>
        dev.device.create_render_pipeline(
          vs,
          fs,
          vs_entry=desc.vert_entry,
          fs_entry=desc.frag_entry,
          format=wgpu_format_of(color_fmt),
          topology=wgpu_topology(desc.raster.topology),
          vertex_layouts=layouts,
          samples~,
        )
    }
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
  let strides = FixedArray::make(layouts.length(), 0)
  for i = 0; i < layouts.length(); i = i + 1 {
    strides[i] = layouts[i].stride
  }
  let uniform_bindings = @driver.resolve_slot_bindings(
    desc.uniform_slots,
    desc.uniform_bindings,
    0,
  )
  let texture_bindings = @driver.resolve_slot_bindings(
    desc.texture_slots,
    desc.texture_bindings,
    desc.uniform_slots,
  )
  self.pipelines.insert(
    {
      pipe,
      push_binding: wgpu_push_binding(
        uniform_bindings,
        texture_bindings,
        desc.texture_slots,
      ),
      push_bytes: desc.push_constant_size,
      strides,
      uniform_bindings,
      texture_bindings,
      texture_slots: desc.texture_slots,
    },
  )
}
