// Native backend — WebGPU pipeline batch.
//
// wgpu validates a render pipeline when it is created, so a successful
// create/destroy is a real check even before the command batch can draw with it.
//
// The bindings model differs from Vulkan: every uniform and texture/sampler pair
// occupies a binding index in one bind group, so a pipeline records the resolved
// indices (`push_binding`, `uniform_bindings`, `texture_bindings`) for the
// command batch to build groups against. Push constants become a uniform buffer,
// which is why `push_bytes` is tracked here.
//
// The unsupported corners are kept from the legacy backend and stay explicit:
// storage/accel slots, stencil state, multiple colour targets, blending and
// push-constant blocks over 256 bytes all refuse instead of degrading.

priv struct WgpuPipelineState {
  pipe : @wgpu.Pipeline
  push_binding : Int
  push_bytes : Int
  strides : FixedArray[Int]
  uniform_bindings : FixedArray[Int]
  texture_bindings : FixedArray[Int]
  texture_slots : Int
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

fn wgpu_vertex_layouts(desc : @types.PipelineDesc) -> Array[@wgpu.VertexBufferLayout] {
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
    // Format list form: one interleaved buffer, offsets accumulate by width.
    let attributes : Array[@wgpu.VertexAttribute] = []
    let mut offset = 0
    for i = 0; i < desc.vertex_formats.length(); i = i + 1 {
      let format = desc.vertex_formats[i]
      attributes.push(@wgpu.VertexAttribute::new(i, wgpu_vertex_format(format), offset))
      offset = offset + format.bytes()
    }
    out.push(@wgpu.VertexBufferLayout::new(offset, attributes))
  }
  out
}

fn wgpu_pipeline_format(desc : @types.PipelineDesc) -> @types.TextureFormat {
  match desc.color_target(0).format {
    Some(format) => format
    None => @types.TextureFormat::RGBA8
  }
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
    // Textures and samplers are separate bindings: the sampler of slot k sits at
    // the start of the sampler table plus k.
    let sampler = binding + texture_slots
    if sampler > highest {
      highest = sampler
    }
  }
  highest + 1
}

fn create_wgpu_pipeline(state : WgpuDeviceState, desc : @types.PipelineDesc) -> UInt64 {
  if desc.storage_slots > 0 || desc.storage_image_slots > 0 || desc.accel_slots > 0 {
    set_error(
      "the WebGPU backend binds no storage buffers, storage images or acceleration structures yet",
    )
    return (0 : UInt64)
  }
  if desc.push_constant_size < 0 || desc.push_constant_size > 256 {
    set_error("push constant blocks are at most 256 bytes on the WebGPU backend")
    return (0 : UInt64)
  }
  let ds = desc.depth_or_default()
  if ds.stencil is Some(_) {
    set_error("stencil state is not implemented on the WebGPU backend yet")
    return (0 : UInt64)
  }
  if ds.depth_only && ds.format is None {
    set_error("a depth-only pipeline needs a depth format")
    return (0 : UInt64)
  }
  let samples = match desc.raster.samples {
    @types.SampleCount::X1 => 1
    _ => 4
  }
  if desc.color_target_states().length() > 1 {
    set_error("the WebGPU backend writes one colour target so far")
    return (0 : UInt64)
  }
  let blend = desc.color_target(0)
  if blend.blend_mode is Some(_) || blend.blend_state is Some(_) {
    set_error("blending is not implemented on the WebGPU backend yet")
    return (0 : UInt64)
  }
  let vs = try {
    state.device.create_shader_from_words(desc.vert)
  } catch {
    e => {
      set_error(wgpu_error_text("creating the WebGPU vertex shader", e))
      return (0 : UInt64)
    }
  }
  // WebGPU spells "no colour output" as a missing fragment module, which is what
  // a depth-only (shadow-style) pipeline needs.
  let fs : @wgpu.Shader? = if ds.depth_only {
    None
  } else {
    let shader = try {
      state.device.create_shader_from_words(desc.frag)
    } catch {
      e => {
        vs.destroy()
        set_error(wgpu_error_text("creating the WebGPU fragment shader", e))
        return (0 : UInt64)
      }
    }
    Some(shader)
  }
  let layouts = wgpu_vertex_layouts(desc)
  // A pipeline without a depth attachment must not carry any depth state: wgpu
  // rejects a depth-stencil state that has no format, and it only reports that
  // when the pipeline is used, so the two shapes are built separately here.
  let pipe = try {
    match ds.format {
      Some(depth_format) =>
        state.device.create_render_pipeline(
          vs,
          fs,
          vs_entry=desc.vert_entry,
          fs_entry=desc.frag_entry,
          format=wgpu_format_of(wgpu_pipeline_format(desc)),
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
        state.device.create_render_pipeline(
          vs,
          fs,
          vs_entry=desc.vert_entry,
          fs_entry=desc.frag_entry,
          format=wgpu_format_of(wgpu_pipeline_format(desc)),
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
      set_error(wgpu_error_text("creating the WebGPU render pipeline", e))
      return (0 : UInt64)
    }
  }
  // The pipeline holds its own reference to the modules.
  vs.destroy()
  match fs {
    Some(shader) => shader.destroy()
    None => ()
  }
  let strides = FixedArray::make(layouts.length(), 0)
  for i = 0; i < layouts.length(); i = i + 1 {
    strides[i] = layouts[i].stride
  }
  let uniform_bindings = resolve_slot_bindings(
    desc.uniform_slots,
    desc.uniform_bindings,
    0,
  )
  let texture_bindings = resolve_slot_bindings(
    desc.texture_slots,
    desc.texture_bindings,
    desc.uniform_slots,
  )
  store_wgpu_pipeline(
    {
      pipe,
      push_binding: wgpu_push_binding(uniform_bindings, texture_bindings, desc.texture_slots),
      push_bytes: desc.push_constant_size,
      strides,
      uniform_bindings,
      texture_bindings,
      texture_slots: desc.texture_slots,
    },
  )
}

fn destroy_wgpu_pipeline(state : WgpuPipelineState) -> Unit {
  state.pipe.destroy()
}
