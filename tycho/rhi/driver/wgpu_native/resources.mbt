// Native WebGPU driver — buffers, textures, samplers, and pipelines
// (delegating shared type/layout/usage mapping to `@wgpu_common`).

fn WgpuNativeDriver::create_buffer_impl(
  self : WgpuNativeDriver,
  dev : WgpuDeviceState,
  size : Int,
  usage : @types.BufferUsage,
) -> UInt64 {
  let buffer = try {
    dev.device.create_buffer(size, usage=@wgpu_common.to_wgpu_buffer_usage(usage))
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
  let samples = @wgpu_common.to_wgpu_samples(desc.samples)
  let is_depth = @wgpu_common.is_depth_format(desc.format)
  if is_depth && desc.format != @types.TextureFormat::Depth32F {
    self.fail("the WebGPU depth path only allocates Depth32F so far")
    return (0 : UInt64)
  }
  let wfmt = @wgpu_common.to_wgpu_format(desc.format)
  let wusage = @wgpu_common.to_wgpu_texture_usage(desc.usage, desc.format)
  let tex = try {
    if data.length() > 0 {
      dev.device.create_texture_with_data(
        desc.width,
        desc.height,
        format=wfmt,
        usage=wusage,
        data~,
      )
    } else {
      dev.device.create_texture(
        desc.width,
        desc.height,
        format=wfmt,
        usage=wusage,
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
  let webgpu_desc = match
    @wgpu_common.to_wgpu_sampler_desc(desc, allow_border_clamp=false) {
    Ok(sd) => sd
    Err(msg) => {
      self.fail(msg)
      return (0 : UInt64)
    }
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
  let samples = @wgpu_common.to_wgpu_samples(desc.raster.samples)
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
  let layouts = @wgpu_common.to_wgpu_vertex_layouts(desc)
  let pipe = try {
    match ds.format {
      Some(_) => {
        let wds = @wgpu_common.to_wgpu_depth_stencil(ds)
        dev.device.create_render_pipeline(
          vs,
          fs,
          vs_entry=desc.vert_entry,
          fs_entry=desc.frag_entry,
          format=@wgpu_common.to_wgpu_format(color_fmt),
          topology=@wgpu_common.to_wgpu_topology(desc.raster.topology),
          vertex_layouts=layouts,
          samples~,
          depth_format=Some(wds.format),
          depth_write=wds.depth_write,
          depth_compare=wds.depth_compare,
          depth_bias=wds.depth_bias,
          depth_bias_slope=wds.depth_bias_slope,
        )
      }
      None =>
        dev.device.create_render_pipeline(
          vs,
          fs,
          vs_entry=desc.vert_entry,
          fs_entry=desc.frag_entry,
          format=@wgpu_common.to_wgpu_format(color_fmt),
          topology=@wgpu_common.to_wgpu_topology(desc.raster.topology),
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
  let plan = @wgpu_common.plan_pipeline_bindings(desc)
  self.pipelines.insert(
    {
      pipe,
      push_binding: plan.push_binding,
      push_bytes: plan.push_bytes,
      strides,
      uniform_bindings: plan.uniform_bindings,
      texture_bindings: plan.texture_bindings,
      texture_slots: plan.texture_slots,
    },
  )
}
