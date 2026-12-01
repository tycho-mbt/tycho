// Shared RHI <-> WebGPU type conversions, usage mappings, and state translation.

///|
pub fn is_depth_format(fmt : @types.TextureFormat) -> Bool {
  match fmt {
    @types.TextureFormat::Depth32F | @types.TextureFormat::Depth24Stencil8 => true
    _ => false
  }
}

///|
pub fn to_wgpu_format(fmt : @types.TextureFormat) -> @wgpu_types.TextureFormat {
  match fmt {
    @types.TextureFormat::RGBA8 => @wgpu_types.TextureFormat::RGBA8
    @types.TextureFormat::BGRA8 => @wgpu_types.TextureFormat::BGRA8
    @types.TextureFormat::RGBA8Srgb => @wgpu_types.TextureFormat::RGBA8Srgb
    @types.TextureFormat::BGRA8Srgb => @wgpu_types.TextureFormat::BGRA8Srgb
    @types.TextureFormat::RGBA16F => @wgpu_types.TextureFormat::RGBA16F
    @types.TextureFormat::RG16F => @wgpu_types.TextureFormat::RG16F
    @types.TextureFormat::R8 => @wgpu_types.TextureFormat::R8
    @types.TextureFormat::RGBA32F => @wgpu_types.TextureFormat::RGBA32F
    @types.TextureFormat::Depth32F => @wgpu_types.TextureFormat::Depth32F
    @types.TextureFormat::Depth24Stencil8 =>
      @wgpu_types.TextureFormat::Depth24Stencil8
  }
}

///|
pub fn from_wgpu_format(
  fmt : @wgpu_types.TextureFormat,
) -> @types.TextureFormat {
  match fmt {
    @wgpu_types.TextureFormat::RGBA8 => @types.TextureFormat::RGBA8
    @wgpu_types.TextureFormat::BGRA8 => @types.TextureFormat::BGRA8
    @wgpu_types.TextureFormat::RGBA8Srgb => @types.TextureFormat::RGBA8Srgb
    @wgpu_types.TextureFormat::BGRA8Srgb => @types.TextureFormat::BGRA8Srgb
    @wgpu_types.TextureFormat::RGBA16F => @types.TextureFormat::RGBA16F
    @wgpu_types.TextureFormat::RG16F => @types.TextureFormat::RG16F
    @wgpu_types.TextureFormat::R8 => @types.TextureFormat::R8
    @wgpu_types.TextureFormat::RGBA32F => @types.TextureFormat::RGBA32F
    @wgpu_types.TextureFormat::Depth32F => @types.TextureFormat::Depth32F
    @wgpu_types.TextureFormat::Depth24Stencil8 =>
      @types.TextureFormat::Depth24Stencil8
  }
}

///|
pub fn to_wgpu_present_mode(
  mode : @types.PresentMode,
) -> @wgpu_types.PresentMode {
  match mode {
    @types.PresentMode::Fifo => @wgpu_types.PresentMode::Fifo
    @types.PresentMode::Mailbox => @wgpu_types.PresentMode::Mailbox
    @types.PresentMode::Immediate => @wgpu_types.PresentMode::Immediate
  }
}

///|
pub fn to_wgpu_samples(samples : @types.SampleCount) -> Int {
  match samples {
    @types.SampleCount::X1 => 1
    @types.SampleCount::X4 => 4
  }
}

///|
pub fn to_wgpu_buffer_usage(
  usage : @types.BufferUsage,
  always_copy? : Bool = false,
) -> @wgpu_types.BufferUsage {
  let mut out = if always_copy {
    @wgpu_types.BufferUsage::copy_src().combine(
      @wgpu_types.BufferUsage::copy_dst(),
    )
  } else {
    @wgpu_types.BufferUsage::none()
  }
  if usage.contains(@types.BufferUsage::vertex()) {
    out = out.combine(@wgpu_types.BufferUsage::vertex())
  }
  if usage.contains(@types.BufferUsage::index()) {
    out = out.combine(@wgpu_types.BufferUsage::index())
  }
  if usage.contains(@types.BufferUsage::uniform()) {
    out = out.combine(@wgpu_types.BufferUsage::uniform())
  }
  if usage.contains(@types.BufferUsage::storage()) {
    out = out.combine(@wgpu_types.BufferUsage::storage())
  }
  if usage.contains(@types.BufferUsage::indirect()) {
    out = out.combine(@wgpu_types.BufferUsage::indirect())
  }
  if usage.contains(@types.BufferUsage::copy_src()) {
    out = out.combine(@wgpu_types.BufferUsage::copy_src())
  }
  if usage.contains(@types.BufferUsage::copy_dst()) {
    out = out.combine(@wgpu_types.BufferUsage::copy_dst())
  }
  out
}

///|
/// Maps RHI `TextureUsage` to WebGPU `TextureUsage`, guarding `STORAGE_BINDING`
/// against formats WebGPU rejects (such as `R8Unorm`).
///
/// When `superset` is true (used by the browser backend where textures may be
/// sampled, blitted, and read back interchangeably), `copy_src | copy_dst |
/// sampled | render_attachment` are always enabled.
pub fn to_wgpu_texture_usage(
  usage : @types.TextureUsage,
  format : @types.TextureFormat,
  superset? : Bool = false,
) -> @wgpu_types.TextureUsage {
  let wfmt = to_wgpu_format(format)
  let mut out = if superset {
    @wgpu_types.TextureUsage::copy_src()
      .combine(@wgpu_types.TextureUsage::copy_dst())
      .combine(@wgpu_types.TextureUsage::sampled())
      .combine(@wgpu_types.TextureUsage::render_attachment())
  } else {
    @wgpu_types.TextureUsage::none()
  }
  if usage.contains(@types.TextureUsage::render_attachment()) {
    out = out.combine(@wgpu_types.TextureUsage::render_attachment())
  }
  if usage.contains(@types.TextureUsage::copy_src()) {
    out = out.combine(@wgpu_types.TextureUsage::copy_src())
  }
  if usage.contains(@types.TextureUsage::copy_dst()) {
    out = out.combine(@wgpu_types.TextureUsage::copy_dst())
  }
  if usage.contains(@types.TextureUsage::sampled()) {
    out = out.combine(@wgpu_types.TextureUsage::sampled())
  }
  if usage.contains(@types.TextureUsage::storage()) &&
    wfmt.supports_storage_binding() {
    out = out.combine(@wgpu_types.TextureUsage::storage())
  }
  out
}

///|
pub fn to_wgpu_filter(filter : @types.Filter) -> @wgpu_types.Filter {
  match filter {
    @types.Filter::Nearest => @wgpu_types.Filter::Nearest
    @types.Filter::Linear => @wgpu_types.Filter::Linear
  }
}

///|
pub fn to_wgpu_compare_op(op : @types.CompareOp) -> @wgpu_types.CompareOp {
  match op {
    @types.CompareOp::Never => @wgpu_types.CompareOp::Never
    @types.CompareOp::Less => @wgpu_types.CompareOp::Less
    @types.CompareOp::Equal => @wgpu_types.CompareOp::Equal
    @types.CompareOp::LessEqual => @wgpu_types.CompareOp::LessEqual
    @types.CompareOp::Greater => @wgpu_types.CompareOp::Greater
    @types.CompareOp::NotEqual => @wgpu_types.CompareOp::NotEqual
    @types.CompareOp::GreaterEqual => @wgpu_types.CompareOp::GreaterEqual
    @types.CompareOp::Always => @wgpu_types.CompareOp::Always
  }
}

///|
/// Translates RHI `SamplerDesc` to WebGPU `SamplerDesc`.
///
/// WebGPU has no `ClampToBorder` address mode. When `allow_border_clamp` is
/// `false`, `ClampToBorder` is rejected with `Err`; when `true` (browser 2D
/// compatibility), it degrades to `ClampToEdge`.
pub fn to_wgpu_sampler_desc(
  desc : @types.SamplerDesc,
  allow_border_clamp? : Bool = false,
) -> Result[@wgpu_types.SamplerDesc, String] {
  let address = match desc.address {
    @types.AddressMode::Repeat => @wgpu_types.AddressMode::Repeat
    @types.AddressMode::ClampToEdge => @wgpu_types.AddressMode::ClampToEdge
    @types.AddressMode::ClampToBorder =>
      if allow_border_clamp {
        @wgpu_types.AddressMode::ClampToEdge
      } else {
        return Err("WebGPU has no border address mode")
      }
  }
  Ok(
    {
      mag: to_wgpu_filter(desc.mag),
      min: to_wgpu_filter(desc.min),
      mipmap: to_wgpu_filter(desc.mipmap),
      address,
      min_lod: desc.min_lod,
      max_lod: desc.max_lod,
      anisotropy: desc.anisotropy,
      compare: match desc.compare_op {
        Some(op) => Some(to_wgpu_compare_op(op))
        None => None
      },
    },
  )
}

///|
pub fn to_wgpu_vertex_format(
  format : @types.VertexFormat,
) -> @wgpu_types.VertexFormat {
  match format {
    @types.VertexFormat::Float2 => @wgpu_types.VertexFormat::Float2
    @types.VertexFormat::Float3 => @wgpu_types.VertexFormat::Float3
    @types.VertexFormat::Float4 => @wgpu_types.VertexFormat::Float4
    @types.VertexFormat::Float1 => @wgpu_types.VertexFormat::Float1
    @types.VertexFormat::Int1 => @wgpu_types.VertexFormat::Int1
    @types.VertexFormat::Uint1 => @wgpu_types.VertexFormat::Uint1
    @types.VertexFormat::Unorm8x4 => @wgpu_types.VertexFormat::Unorm8x4
    @types.VertexFormat::Uint16x4 => @wgpu_types.VertexFormat::Uint16x4
  }
}

///|
pub fn to_wgpu_step_mode(mode : @types.VertexStepMode) -> @wgpu_types.StepMode {
  match mode {
    @types.VertexStepMode::Vertex => @wgpu_types.StepMode::Vertex
    @types.VertexStepMode::Instance => @wgpu_types.StepMode::Instance
  }
}

///|
pub fn to_wgpu_topology(
  topology : @types.PrimitiveTopology,
) -> @wgpu_types.Topology {
  match topology {
    @types.PrimitiveTopology::TriangleList => @wgpu_types.Topology::TriangleList
    @types.PrimitiveTopology::TriangleStrip =>
      @wgpu_types.Topology::TriangleStrip
    @types.PrimitiveTopology::LineList => @wgpu_types.Topology::LineList
    @types.PrimitiveTopology::LineStrip => @wgpu_types.Topology::LineStrip
    @types.PrimitiveTopology::PointList => @wgpu_types.Topology::PointList
  }
}

///|
pub fn to_wgpu_cull_mode(mode : @types.CullMode) -> @wgpu_types.CullMode {
  match mode {
    @types.CullMode::None => @wgpu_types.CullMode::None
    @types.CullMode::Front => @wgpu_types.CullMode::Front
    @types.CullMode::Back => @wgpu_types.CullMode::Back
  }
}

///|
pub fn to_wgpu_front_face(face : @types.FrontFace) -> @wgpu_types.FrontFace {
  match face {
    @types.FrontFace::Clockwise => @wgpu_types.FrontFace::Clockwise
    @types.FrontFace::CounterClockwise =>
      @wgpu_types.FrontFace::CounterClockwise
  }
}

///|
pub fn to_wgpu_index_format(kind : @types.IndexType) -> @wgpu_types.IndexFormat {
  match kind {
    @types.IndexType::Uint16 => @wgpu_types.IndexFormat::Uint16
    @types.IndexType::Uint32 => @wgpu_types.IndexFormat::Uint32
  }
}

///|
pub fn to_wgpu_load_op(op : @types.LoadOp) -> @wgpu_types.LoadOp {
  match op {
    @types.LoadOp::Clear => @wgpu_types.LoadOp::Clear
    @types.LoadOp::Load | @types.LoadOp::DontCare => @wgpu_types.LoadOp::Load
  }
}

///|
pub fn to_wgpu_store_op(op : @types.StoreOp) -> @wgpu_types.StoreOp {
  match op {
    @types.StoreOp::Store => @wgpu_types.StoreOp::Store
    @types.StoreOp::DontCare => @wgpu_types.StoreOp::Discard
  }
}

///|
pub fn to_wgpu_blend_factor(
  f : @types.BlendFactor,
) -> @wgpu_types.BlendFactor {
  match f {
    @types.BlendFactor::Zero => @wgpu_types.BlendFactor::Zero
    @types.BlendFactor::One => @wgpu_types.BlendFactor::One
    @types.BlendFactor::SrcColor => @wgpu_types.BlendFactor::SrcColor
    @types.BlendFactor::OneMinusSrcColor =>
      @wgpu_types.BlendFactor::OneMinusSrcColor
    @types.BlendFactor::DstColor => @wgpu_types.BlendFactor::DstColor
    @types.BlendFactor::OneMinusDstColor =>
      @wgpu_types.BlendFactor::OneMinusDstColor
    @types.BlendFactor::SrcAlpha => @wgpu_types.BlendFactor::SrcAlpha
    @types.BlendFactor::OneMinusSrcAlpha =>
      @wgpu_types.BlendFactor::OneMinusSrcAlpha
    @types.BlendFactor::DstAlpha => @wgpu_types.BlendFactor::DstAlpha
    @types.BlendFactor::OneMinusDstAlpha =>
      @wgpu_types.BlendFactor::OneMinusDstAlpha
  }
}

///|
pub fn to_wgpu_blend_op(op : @types.BlendOp) -> @wgpu_types.BlendOp {
  match op {
    @types.BlendOp::Add => @wgpu_types.BlendOp::Add
    @types.BlendOp::Subtract => @wgpu_types.BlendOp::Subtract
    @types.BlendOp::ReverseSubtract => @wgpu_types.BlendOp::ReverseSubtract
    @types.BlendOp::Min => @wgpu_types.BlendOp::Min
    @types.BlendOp::Max => @wgpu_types.BlendOp::Max
  }
}

///|
/// Translates RHI `ColorTargetState` blend mode/state into a WebGPU `BlendState`.
/// Mirrors the Vulkan blend table so native and browser agree on every preset.
pub fn to_wgpu_blend_state(
  target : @types.ColorTargetState,
) -> @wgpu_types.BlendState? {
  match target.blend_state {
    Some(st) =>
      Some(
        {
          src_color: to_wgpu_blend_factor(st.src_color),
          dst_color: to_wgpu_blend_factor(st.dst_color),
          color_op: to_wgpu_blend_op(st.color_op),
          src_alpha: to_wgpu_blend_factor(st.src_alpha),
          dst_alpha: to_wgpu_blend_factor(st.dst_alpha),
          alpha_op: to_wgpu_blend_op(st.alpha_op),
        },
      )
    None =>
      match target.blend_mode {
        Some(mode) =>
          match mode {
            @types.BlendMode::Opaque => None
            @types.BlendMode::Alpha =>
              Some(
                {
                  src_color: @wgpu_types.BlendFactor::SrcAlpha,
                  dst_color: @wgpu_types.BlendFactor::OneMinusSrcAlpha,
                  color_op: @wgpu_types.BlendOp::Add,
                  src_alpha: @wgpu_types.BlendFactor::One,
                  dst_alpha: @wgpu_types.BlendFactor::OneMinusSrcAlpha,
                  alpha_op: @wgpu_types.BlendOp::Add,
                },
              )
            @types.BlendMode::Additive =>
              Some(
                {
                  src_color: @wgpu_types.BlendFactor::SrcAlpha,
                  dst_color: @wgpu_types.BlendFactor::One,
                  color_op: @wgpu_types.BlendOp::Add,
                  src_alpha: @wgpu_types.BlendFactor::One,
                  dst_alpha: @wgpu_types.BlendFactor::One,
                  alpha_op: @wgpu_types.BlendOp::Add,
                },
              )
            @types.BlendMode::Premultiplied =>
              Some(
                {
                  src_color: @wgpu_types.BlendFactor::One,
                  dst_color: @wgpu_types.BlendFactor::OneMinusSrcAlpha,
                  color_op: @wgpu_types.BlendOp::Add,
                  src_alpha: @wgpu_types.BlendFactor::One,
                  dst_alpha: @wgpu_types.BlendFactor::OneMinusSrcAlpha,
                  alpha_op: @wgpu_types.BlendOp::Add,
                },
              )
            @types.BlendMode::Multiply =>
              Some(
                {
                  src_color: @wgpu_types.BlendFactor::DstColor,
                  dst_color: @wgpu_types.BlendFactor::OneMinusSrcAlpha,
                  color_op: @wgpu_types.BlendOp::Add,
                  src_alpha: @wgpu_types.BlendFactor::One,
                  dst_alpha: @wgpu_types.BlendFactor::OneMinusSrcAlpha,
                  alpha_op: @wgpu_types.BlendOp::Add,
                },
              )
            @types.BlendMode::DstIn =>
              Some(
                {
                  src_color: @wgpu_types.BlendFactor::Zero,
                  dst_color: @wgpu_types.BlendFactor::SrcAlpha,
                  color_op: @wgpu_types.BlendOp::Add,
                  src_alpha: @wgpu_types.BlendFactor::Zero,
                  dst_alpha: @wgpu_types.BlendFactor::SrcAlpha,
                  alpha_op: @wgpu_types.BlendOp::Add,
                },
              )
            @types.BlendMode::SrcIn =>
              Some(
                {
                  src_color: @wgpu_types.BlendFactor::DstAlpha,
                  dst_color: @wgpu_types.BlendFactor::Zero,
                  color_op: @wgpu_types.BlendOp::Add,
                  src_alpha: @wgpu_types.BlendFactor::DstAlpha,
                  dst_alpha: @wgpu_types.BlendFactor::Zero,
                  alpha_op: @wgpu_types.BlendOp::Add,
                },
              )
            @types.BlendMode::Clear =>
              Some(
                {
                  src_color: @wgpu_types.BlendFactor::Zero,
                  dst_color: @wgpu_types.BlendFactor::Zero,
                  color_op: @wgpu_types.BlendOp::Add,
                  src_alpha: @wgpu_types.BlendFactor::Zero,
                  dst_alpha: @wgpu_types.BlendFactor::Zero,
                  alpha_op: @wgpu_types.BlendOp::Add,
                },
              )
          }
        None => None
      }
  }
}

///|
pub fn to_wgpu_stencil_op(op : @types.StencilOp) -> @wgpu_types.StencilOp {
  match op {
    @types.StencilOp::Keep => @wgpu_types.StencilOp::Keep
    @types.StencilOp::Zero => @wgpu_types.StencilOp::Zero
    @types.StencilOp::Replace => @wgpu_types.StencilOp::Replace
    @types.StencilOp::IncrementAndClamp =>
      @wgpu_types.StencilOp::IncrementAndClamp
    @types.StencilOp::DecrementAndClamp =>
      @wgpu_types.StencilOp::DecrementAndClamp
    @types.StencilOp::Invert => @wgpu_types.StencilOp::Invert
    @types.StencilOp::IncrementAndWrap =>
      @wgpu_types.StencilOp::IncrementAndWrap
    @types.StencilOp::DecrementAndWrap =>
      @wgpu_types.StencilOp::DecrementAndWrap
  }
}

///|
pub fn to_wgpu_stencil_face(
  face : @types.StencilFaceState,
) -> @wgpu_types.StencilFaceState {
  {
    compare: to_wgpu_compare_op(face.compare_op),
    fail_op: to_wgpu_stencil_op(face.fail_op),
    depth_fail_op: to_wgpu_stencil_op(face.depth_fail_op),
    pass_op: to_wgpu_stencil_op(face.pass_op),
  }
}

///|
/// Translates RHI `DepthStencilState` to WebGPU `DepthStencilState`.
///
/// WebGPU has no separate "depth test off" flag: when `depth_test` is false,
/// `depth_compare` is forced to `Always` so fragments are never rejected
/// against a cleared depth attachment.
pub fn to_wgpu_depth_stencil(
  ds : @types.DepthStencilState,
) -> @wgpu_types.DepthStencilState {
  let format = match ds.format {
    Some(f) => to_wgpu_format(f)
    None =>
      match ds.stencil {
        Some(_) => @wgpu_types.TextureFormat::Depth24Stencil8
        None => @wgpu_types.TextureFormat::Depth32F
      }
  }
  let stencil : @wgpu_types.StencilState? = match ds.stencil {
    Some(st) =>
      Some(
        {
          front: to_wgpu_stencil_face(st.front),
          back: to_wgpu_stencil_face(st.back),
          read_mask: st.compare_mask,
          write_mask: st.write_mask,
        },
      )
    None => None
  }
  {
    format,
    depth_write: ds.write,
    depth_compare: if ds.depth_test {
      to_wgpu_compare_op(ds.compare)
    } else {
      @wgpu_types.CompareOp::Always
    },
    stencil,
    depth_bias: if ds.bias { ds.bias_constant.to_int() } else { 0 },
    depth_bias_slope: if ds.bias { ds.bias_slope.to_double() } else { 0.0 },
  }
}

///|
/// Normalizes `PipelineDesc.vertex_layouts` / `PipelineDesc.vertex_formats`
/// into WebGPU `VertexBufferLayout` descriptors.
pub fn to_wgpu_vertex_layouts(
  desc : @types.PipelineDesc,
) -> Array[@wgpu_types.VertexBufferLayout] {
  let out : Array[@wgpu_types.VertexBufferLayout] = []
  if desc.vertex_layouts.length() > 0 {
    for layout in desc.vertex_layouts {
      let attributes : Array[@wgpu_types.VertexAttribute] = []
      for attribute in layout.attributes {
        attributes.push(
          @wgpu_types.VertexAttribute::new(
            attribute.location,
            to_wgpu_vertex_format(attribute.format),
            attribute.offset,
          ),
        )
      }
      out.push(
        @wgpu_types.VertexBufferLayout::new(
          layout.stride,
          attributes,
          step_mode=to_wgpu_step_mode(layout.step_mode),
        ),
      )
    }
  } else if desc.vertex_formats.length() > 0 {
    let attributes : Array[@wgpu_types.VertexAttribute] = []
    let mut offset = 0
    for i = 0; i < desc.vertex_formats.length(); i = i + 1 {
      let format = desc.vertex_formats[i]
      attributes.push(
        @wgpu_types.VertexAttribute::new(i, to_wgpu_vertex_format(format), offset),
      )
      offset = offset + format.bytes()
    }
    out.push(@wgpu_types.VertexBufferLayout::new(offset, attributes))
  }
  out
}
