// WebGPU backend for the Tycho RHI (native, headless first).
//
// The public API is shared with the Vulkan and DX12 backends: `Device`,
// `Pipeline` and `CommandBuffer` carry a backend tag and everything not
// implemented here keeps raising `RhiError::BackendUnsupported` from the
// accessors in rhi.mbt, or is recorded with `wgpu_unsupported` and surfaces from
// `end_commands` / `end_frame`.
//
// Shader artifacts: WebGPU consumes WGSL, which rides the existing
// `FixedArray[UInt32]` blob channel as UTF-8 text zero-padded to a 4-byte
// boundary (see `@wgpu.wgsl_words`). `PipelineDesc` is unchanged, so the same
// example can carry SPIR-V, DXIL or WGSL words and let the backend decide.
//
// This first slice covers the offscreen path: one colour target, no vertex
// buffers (geometry comes from `@builtin(vertex_index)`), no uniforms, no depth,
// no MSAA, no compute. Those arrive with the surface/window wiring and are
// rejected explicitly in the meantime.

///|
priv struct WgpuDeviceState {
  device : @wgpu.Device
  caps : DeviceCapabilities
}

///|
priv struct WgpuPipelineState {
  pipe : @wgpu.Pipeline
  /// Binding of the block that stands in for push constants, and its size in
  /// bytes. WebGPU has no push constants, so the block is a uniform buffer at the
  /// highest binding of group 0 that any declared slot does not already use.
  push_binding : Int
  push_bytes : Int
  /// Vertex stride per input slot, so `bind_vertex` can reject a slot the
  /// pipeline does not declare (WebGPU would fail the draw later instead).
  strides : FixedArray[Int]
  /// WGSL `@binding` number per RHI uniform slot, from `desc.uniform_bindings`.
  uniform_bindings : FixedArray[Int]
  /// WGSL `@binding` number per RHI texture slot. WebGPU separates textures and
  /// samplers, so slot `k`'s sampler lives at `texture_bindings[k] + texture_slots`.
  texture_bindings : FixedArray[Int]
  texture_slots : Int
}

///|
priv struct WgpuBufferState {
  buffer : @wgpu.Buffer
  size : Int
}

///|
priv struct WgpuTextureState {
  device : @wgpu.Device
  tex : @wgpu.Texture
  width : Int
  height : Int
  format : TextureFormat
  is_depth : Bool
  samples : Int
}

///|
/// A recording in progress. `list` is `None` once the recording has been
/// submitted (or abandoned), which makes double submission an error instead of a
/// use-after-free.
priv struct WgpuCommandState {
  device : @wgpu.Device
  mut list : @wgpu.CommandList?
  mut bound : WgpuPipelineState?
  mut in_pass : Bool
  /// Uniforms recorded by `bind_uniform`, keyed by WGSL binding number. They are
  /// turned into a `WGPUBindGroup` lazily, right before the next draw.
  pending_uniforms : Array[(Int, @wgpu.Buffer, Int, Int)]
  /// Textures recorded by `bind_texture` as (texture binding, texture, sampler
  /// binding, sampler).
  pending_textures : Array[(Int, @wgpu.Texture, Int, @wgpu.Sampler)]
  /// Uniform buffers allocated for this recording's push constants. They are
  /// released once the recording has been submitted.
  transient_buffers : Array[@wgpu.Buffer]
  mut bind_group : @wgpu.BindGroup?
  /// The acquired back buffer, set only for frames driven by a swapchain. It is
  /// borrowed from the surface and released with the frame.
  mut target : @wgpu.Texture?
  /// First unsupported operation recorded while building this list; it surfaces
  /// from `end_commands`, the raising boundary.
  mut error : String?
}

///|
/// A windowed swapchain: the surface plus the back buffer currently acquired.
priv struct WgpuSwapchainState {
  device : WgpuDeviceState
  surface : @wgpu.Surface
  window : UInt64
  mut width : Int
  mut height : Int
  format : TextureFormat
  clear : ClearColor
  present_mode : @wgpu.PresentMode
  enable_readback : Bool
  /// Depth attachment for the frame pass; `None` when the swapchain was created
  /// without one. Recreated when the window size changes.
  depth_format : TextureFormat?
  mut depth : @wgpu.Texture?
  mut pixels : FixedArray[Byte]?
}

///|
/// Whether the WebGPU backend can be created on this host (`libwgpu_native` /
/// Dawn loadable). Callers use this to SKIP instead of failing.
pub fn webgpu_available() -> Bool {
  @wgpu.available()
}

///|
fn wgpu_fail(what : String, error : @wgpu.WgpuError) -> RhiError {
  let text = "\{what} failed: \{error}"
  match error {
    @wgpu.WgpuError::InitFailed(_) => RhiError::InitFailed(text)
    @wgpu.WgpuError::DeviceFailed(_) => RhiError::DeviceFailed(text)
    @wgpu.WgpuError::InvalidArgument(_) => RhiError::InvalidArgument(text)
    @wgpu.WgpuError::ShaderFailed(_) | @wgpu.WgpuError::PipelineFailed(_) =>
      RhiError::PipelineFailed(text)
    @wgpu.WgpuError::TextureFailed(_) | @wgpu.WgpuError::BufferFailed(_) =>
      RhiError::AllocationFailed(text)
    @wgpu.WgpuError::CommandFailed(_) | @wgpu.WgpuError::ReadbackFailed(_) =>
      RhiError::CommandFailed(text)
  }
}

///|
fn wgpu_device_create(desc : DeviceDesc) -> WgpuDeviceState raise RhiError {
  if !@wgpu.available() {
    raise RhiError::InitFailed(
      "the WebGPU backend needs libwgpu_native or libwebgpu_dawn: \{@wgpu.last_error()}",
    )
  }
  let device = try {
    @wgpu.Device::create(desc.app_name, validation=desc.validation)
  } catch {
    e => raise wgpu_fail("creating the WebGPU device", e)
  }
  let caps : DeviceCapabilities = {
    device_name: device.adapter_name(),
    // WebGPU does not expose the discrete/integrated split through the C ABI
    // surface we bind yet; report a discrete device so the perf heuristics in
    // `tycho/3d` do not fall back to the low-end path.
    is_discrete: true,
    api_version: (0 : UInt32),
    driver_version: (0 : UInt32),
    max_image_dimension_2d: device.max_texture_dimension_2d(),
    max_framebuffer_samples: 1,
    max_sampler_anisotropy: (16.0 : Float),
    min_uniform_buffer_offset_alignment: device.min_uniform_buffer_offset_alignment(),
    supports_anisotropy: true,
    // WebGPU has indirect draws and timestamps; this backend does not wire them
    // up yet, so the capabilities report `false` rather than lie.
    supports_indirect_draw: false,
    supports_bindless: false,
    supports_mesh_shader: false,
    supports_ray_query: false,
  }
  { device, caps }
}

///|
fn wgpu_capabilities(state : WgpuDeviceState) -> DeviceCapabilities {
  state.caps
}

///|
fn wgpu_device_destroy(state : WgpuDeviceState) -> Unit {
  let _ = state.device.wait_idle()
  state.device.destroy()
}

///|
fn wgpu_texture_format(format : TextureFormat) -> @wgpu.TextureFormat {
  match format {
    TextureFormat::RGBA8 => @wgpu.TextureFormat::RGBA8
    TextureFormat::BGRA8 => @wgpu.TextureFormat::BGRA8
    TextureFormat::RGBA8Srgb => @wgpu.TextureFormat::RGBA8Srgb
    TextureFormat::BGRA8Srgb => @wgpu.TextureFormat::BGRA8Srgb
    TextureFormat::RGBA16F => @wgpu.TextureFormat::RGBA16F
    TextureFormat::RG16F => @wgpu.TextureFormat::RG16F
    TextureFormat::R8 => @wgpu.TextureFormat::R8
    TextureFormat::RGBA32F => @wgpu.TextureFormat::RGBA32F
    TextureFormat::Depth32F => @wgpu.TextureFormat::Depth32F
    TextureFormat::Depth24Stencil8 => @wgpu.TextureFormat::Depth24Stencil8
  }
}

///|
fn wgpu_texture_format_rhi(format : @wgpu.TextureFormat) -> TextureFormat {
  match format {
    @wgpu.TextureFormat::RGBA8 => TextureFormat::RGBA8
    @wgpu.TextureFormat::BGRA8 => TextureFormat::BGRA8
    @wgpu.TextureFormat::RGBA8Srgb => TextureFormat::RGBA8Srgb
    @wgpu.TextureFormat::BGRA8Srgb => TextureFormat::BGRA8Srgb
    @wgpu.TextureFormat::RGBA16F => TextureFormat::RGBA16F
    @wgpu.TextureFormat::RG16F => TextureFormat::RG16F
    @wgpu.TextureFormat::R8 => TextureFormat::R8
    @wgpu.TextureFormat::RGBA32F => TextureFormat::RGBA32F
    @wgpu.TextureFormat::Depth32F => TextureFormat::Depth32F
    @wgpu.TextureFormat::Depth24Stencil8 => TextureFormat::Depth24Stencil8
  }
}

///|
fn wgpu_vertex_format(format : VertexFormat) -> @wgpu.VertexFormat {
  match format {
    VertexFormat::Float2 => @wgpu.VertexFormat::Float2
    VertexFormat::Float3 => @wgpu.VertexFormat::Float3
    VertexFormat::Float4 => @wgpu.VertexFormat::Float4
    VertexFormat::Float1 => @wgpu.VertexFormat::Float1
    VertexFormat::Int1 => @wgpu.VertexFormat::Int1
    VertexFormat::Uint1 => @wgpu.VertexFormat::Uint1
    VertexFormat::Unorm8x4 => @wgpu.VertexFormat::Unorm8x4
    VertexFormat::Uint16x4 => @wgpu.VertexFormat::Uint16x4
  }
}

///|
fn wgpu_step_mode(mode : VertexStepMode) -> @wgpu.StepMode {
  match mode {
    VertexStepMode::Vertex => @wgpu.StepMode::Vertex
    VertexStepMode::Instance => @wgpu.StepMode::Instance
  }
}

///|
/// Translates `PipelineDesc`'s vertex description into WebGPU buffer layouts,
/// mirroring the Vulkan and DX12 paths: explicit `vertex_layouts` win, otherwise
/// `vertex_formats` are packed into one interleaved slot.
fn wgpu_vertex_layouts(desc : PipelineDesc) -> Array[@wgpu.VertexBufferLayout] {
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
      attributes.push(@wgpu.VertexAttribute::new(i, wgpu_vertex_format(format), offset))
      offset = offset + format.bytes()
    }
    out.push(@wgpu.VertexBufferLayout::new(offset, attributes))
  }
  out
}

///|
fn wgpu_buffer_usage(usage : BufferUsage) -> @wgpu.BufferUsage {
  let mut out = @wgpu.BufferUsage::none()
  if usage.contains(BufferUsage::vertex()) {
    out = out.combine(@wgpu.BufferUsage::vertex())
  }
  if usage.contains(BufferUsage::index()) {
    out = out.combine(@wgpu.BufferUsage::index())
  }
  if usage.contains(BufferUsage::uniform()) {
    out = out.combine(@wgpu.BufferUsage::uniform())
  }
  if usage.contains(BufferUsage::storage()) {
    out = out.combine(@wgpu.BufferUsage::storage())
  }
  if usage.contains(BufferUsage::indirect()) {
    out = out.combine(@wgpu.BufferUsage::indirect())
  }
  if usage.contains(BufferUsage::copy_src()) {
    out = out.combine(@wgpu.BufferUsage::copy_src())
  }
  if usage.contains(BufferUsage::copy_dst()) {
    out = out.combine(@wgpu.BufferUsage::copy_dst())
  }
  out
}

///|
fn wgpu_topology(topology : PrimitiveTopology) -> @wgpu.Topology {
  match topology {
    PrimitiveTopology::TriangleList => @wgpu.Topology::TriangleList
    PrimitiveTopology::TriangleStrip => @wgpu.Topology::TriangleStrip
    PrimitiveTopology::LineList => @wgpu.Topology::LineList
    PrimitiveTopology::LineStrip => @wgpu.Topology::LineStrip
    PrimitiveTopology::PointList => @wgpu.Topology::PointList
  }
}

///|
/// Translates the RHI's texture usage flags into the binding's flag set. The two
/// use different bit values on purpose: the RHI's set is backend neutral, the
/// binding's mirrors the WebGPU bitfield.
fn wgpu_texture_usage(usage : TextureUsage) -> @wgpu.TextureUsage {
  let mut out = @wgpu.TextureUsage::none()
  if usage.contains(TextureUsage::render_attachment()) {
    out = out.combine(@wgpu.TextureUsage::render_attachment())
  }
  if usage.contains(TextureUsage::copy_src()) {
    out = out.combine(@wgpu.TextureUsage::copy_src())
  }
  if usage.contains(TextureUsage::copy_dst()) {
    out = out.combine(@wgpu.TextureUsage::copy_dst())
  }
  if usage.contains(TextureUsage::sampled()) {
    out = out.combine(@wgpu.TextureUsage::sampled())
  }
  if usage.contains(TextureUsage::storage()) {
    out = out.combine(@wgpu.TextureUsage::storage())
  }
  out
}

///|
/// The single colour target format a pipeline writes; WebGPU MRT is not wired up
/// yet, so anything past the first target is rejected by the caller.
fn wgpu_pipeline_format(desc : PipelineDesc) -> TextureFormat {
  match desc.color_target(0).format {
    Some(format) => format
    None => TextureFormat::RGBA8
  }
}

///|
fn wgpu_pipeline_create(
  state : WgpuDeviceState,
  desc : PipelineDesc,
) -> WgpuPipelineState raise RhiError {
  if desc.storage_slots > 0 || desc.storage_image_slots > 0 || desc.accel_slots > 0 {
    raise RhiError::BackendUnsupported(
      "the WebGPU backend binds no storage buffers, storage images or acceleration structures yet",
    )
  }
  if desc.push_constant_size < 0 || desc.push_constant_size > 256 {
    raise RhiError::InvalidArgument(
      "push constant blocks are at most 256 bytes on the WebGPU backend",
    )
  }
  let ds = desc.depth_or_default()
  if ds.stencil is Some(_) {
    raise RhiError::BackendUnsupported("stencil state is not implemented on the WebGPU backend yet")
  }
  if ds.depth_only && ds.format is None {
    raise RhiError::InvalidArgument("a depth-only pipeline needs a depth format")
  }
  let samples = match desc.raster.samples {
    SampleCount::X1 => 1
    SampleCount::X4 => 4
  }
  if desc.color_targets.length() > 1 {
    raise RhiError::BackendUnsupported("the WebGPU backend writes one colour target so far")
  }
  let blend = desc.color_target(0)
  if blend.blend_mode is Some(_) || blend.blend_state is Some(_) {
    raise RhiError::BackendUnsupported("blending is not implemented on the WebGPU backend yet")
  }
  let vs = try {
    state.device.create_shader_from_words(desc.vert)
  } catch {
    e => raise wgpu_fail("creating the WebGPU vertex shader", e)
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
        raise wgpu_fail("creating the WebGPU fragment shader", e)
      }
    }
    Some(shader)
  }
  let layouts = wgpu_vertex_layouts(desc)
  let pipe = try {
    state.device.create_render_pipeline(
      vs,
      fs,
      vs_entry=desc.vert_entry,
      fs_entry=desc.frag_entry,
      format=wgpu_texture_format(wgpu_pipeline_format(desc)),
      topology=wgpu_topology(desc.raster.topology),
      vertex_layouts=layouts,
      samples~,
      depth_format=match ds.format {
        Some(format) => Some(wgpu_texture_format(format))
        None => None
      },
      depth_write=ds.write,
      depth_compare=wgpu_compare_op(ds.compare),
      depth_bias=if ds.bias { ds.bias_constant.to_int() } else { 0 },
      depth_bias_slope=if ds.bias { ds.bias_slope.to_double() } else { 0.0 },
    )
  } catch {
    e => {
      vs.destroy()
      match fs {
        Some(shader) => shader.destroy()
        None => ()
      }
      raise wgpu_fail("creating the WebGPU render pipeline", e)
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
  {
    pipe,
    push_binding: wgpu_push_binding(uniform_bindings, texture_bindings, desc.texture_slots),
    push_bytes: desc.push_constant_size,
    strides,
    uniform_bindings,
    texture_bindings,
    texture_slots: desc.texture_slots,
  }
}

///|
fn wgpu_texture_create(
  state : WgpuDeviceState,
  desc : TextureDesc,
  data : Bytes,
) -> WgpuTextureState raise RhiError {
  match desc.dimension {
    TextureDimension::D2 => ()
    _ =>
      raise RhiError::BackendUnsupported(
        "the WebGPU backend only creates 2D textures so far",
      )
  }
  let samples = match desc.samples {
    SampleCount::X1 => 1
    SampleCount::X4 => 4
  }
  if desc.mip_levels > 1 {
    raise RhiError::BackendUnsupported("mip chains are not implemented on the WebGPU backend yet")
  }
  let is_depth = is_depth_format(desc.format)
  if is_depth && desc.format != TextureFormat::Depth32F {
    raise RhiError::BackendUnsupported("the WebGPU depth path only allocates Depth32F so far")
  }
  let tex = try {
    if data.length() > 0 {
      state.device.create_texture_with_data(
        desc.width,
        desc.height,
        format=wgpu_texture_format(desc.format),
        usage=wgpu_texture_usage(desc.usage),
        data~,
      )
    } else {
      state.device.create_texture(
        desc.width,
        desc.height,
        format=wgpu_texture_format(desc.format),
        usage=wgpu_texture_usage(desc.usage),
        samples~,
      )
    }
  } catch {
    e => raise wgpu_fail("creating the WebGPU texture", e)
  }
  {
    device: state.device,
    tex,
    width: desc.width,
    height: desc.height,
    format: desc.format,
    is_depth,
    samples,
  }
}

///|
fn wgpu_texture_readback(state : WgpuTextureState) -> FixedArray[Byte] raise RhiError {
  if state.is_depth {
    raise RhiError::BackendUnsupported("depth readback is not implemented on the WebGPU backend")
  }
  if state.samples > 1 {
    raise RhiError::BackendUnsupported(
      "a multisampled attachment cannot be read back; give the render pass a resolve_texture",
    )
  }
  let bytes = try {
    state.tex.readback(state.device)
  } catch {
    e => raise wgpu_fail("reading back the WebGPU texture", e)
  }
  FixedArray::makei(bytes.length(), fn(i) { bytes[i] })
}

///|
fn wgpu_commands_create(state : WgpuDeviceState) -> WgpuCommandState raise RhiError {
  let list = try {
    state.device.create_command_list()
  } catch {
    e => raise wgpu_fail("creating a WebGPU command list", e)
  }
  {
    device: state.device,
    list: Some(list),
    bound: None,
    in_pass: false,
    pending_uniforms: [],
    pending_textures: [],
    transient_buffers: [],
    bind_group: None,
    target: None,
    error: None,
  }
}

///|
/// Records the first unsupported command so `end_commands` can fail loudly.
fn wgpu_unsupported(cmd : WgpuCommandState, what : String) -> Unit {
  if cmd.error is None {
    cmd.error = Some("\{what} is not implemented on the WebGPU backend")
  }
}

///|
fn wgpu_commands_finish(
  state : WgpuDeviceState,
  cmd : WgpuCommandState,
) -> Unit raise RhiError {
  let list = match cmd.list {
    Some(list) => list
    None => raise RhiError::CommandFailed("this WebGPU command list was already submitted")
  }
  cmd.list = None
  if cmd.in_pass {
    cmd.in_pass = false
    try {
      list.end_pass()
    } catch {
      e => raise wgpu_fail("ending the WebGPU render pass", e)
    }
  }
  wgpu_release_bind_group(cmd)
  match cmd.error {
    Some(message) => {
      wgpu_release_transients(cmd)
      list.destroy()
      raise RhiError::BackendUnsupported(message)
    }
    None => ()
  }
  try {
    state.device.submit(list)
  } catch {
    e => raise wgpu_fail("submitting the WebGPU command list", e)
  }
}

///|
fn wgpu_begin_render_pass(
  cmd : WgpuCommandState,
  colors : Array[RenderTargetDesc],
  depth : DepthTargetDesc?,
) -> Unit raise RhiError {
  if colors.length() != 1 {
    raise RhiError::BackendUnsupported(
      "the WebGPU backend binds exactly one colour target so far",
    )
  }
  let color = colors[0]
  let target = match color.texture.backend {
    WgpuTexture(state) => state
    VkTexture(_) | Dx12Texture(_) =>
      raise RhiError::InvalidArgument("a non-WebGPU texture in a WebGPU render pass")
  }
  let resolve = match color.resolve_texture {
    Some(texture) =>
      match texture.backend {
        WgpuTexture(state) => Some(state.tex)
        VkTexture(_) | Dx12Texture(_) =>
          raise RhiError::InvalidArgument("a non-WebGPU resolve target in a WebGPU render pass")
      }
    None => None
  }
  let depth_attachment = match depth {
    Some(desc) =>
      match desc.texture.backend {
        WgpuTexture(state) => Some((state.tex, desc.load_op, desc.clear_depth))
        VkTexture(_) | Dx12Texture(_) =>
          raise RhiError::InvalidArgument("a non-WebGPU depth texture in a WebGPU render pass")
      }
    None => None
  }
  wgpu_begin_pass_on(
    cmd,
    target.tex,
    color.load_op,
    color.clear_color,
    depth_attachment,
    resolve,
  )
}

///|
/// Starts a pass on one colour attachment. Shared by the offscreen render pass
/// and the swapchain pass, which differ only in where the target comes from.
fn wgpu_begin_pass_on(
  cmd : WgpuCommandState,
  target : @wgpu.Texture,
  load_op : LoadOp,
  clear : ClearColor,
  depth : (@wgpu.Texture, LoadOp, Float)?,
  resolve : @wgpu.Texture?,
) -> Unit raise RhiError {
  let list = match cmd.list {
    Some(list) => list
    None => raise RhiError::CommandFailed("this WebGPU command list was already submitted")
  }
  let webgpu_load_op = match load_op {
    LoadOp::Clear => @wgpu.LoadOp::Clear
    LoadOp::Load => @wgpu.LoadOp::Load
    LoadOp::DontCare =>
      raise RhiError::BackendUnsupported("DontCare load operations have no WebGPU equivalent")
  }
  try {
    match depth {
      Some((texture, depth_load_op, clear_depth)) => {
        // A depth attachment is cleared or loaded on its own terms: the colour
        // load op says nothing about it.
        let webgpu_depth_load_op = match depth_load_op {
          LoadOp::Load => @wgpu.LoadOp::Load
          LoadOp::Clear | LoadOp::DontCare => @wgpu.LoadOp::Clear
        }
        list.begin_pass(
          target,
          load_op=webgpu_load_op,
          r=clear.r.to_double(),
          g=clear.g.to_double(),
          b=clear.b.to_double(),
          a=clear.a.to_double(),
          depth=Some(texture),
          depth_load_op=webgpu_depth_load_op,
          depth_clear=clear_depth.to_double(),
          resolve~,
        )
      }
      None =>
        list.begin_pass(
          target,
          load_op=webgpu_load_op,
          r=clear.r.to_double(),
          g=clear.g.to_double(),
          b=clear.b.to_double(),
          a=clear.a.to_double(),
          resolve~,
        )
    }
  } catch {
    e => raise wgpu_fail("beginning the WebGPU render pass", e)
  }
  cmd.in_pass = true
}

///|
fn wgpu_release_transients(cmd : WgpuCommandState) -> Unit {
  for buffer in cmd.transient_buffers {
    buffer.destroy()
  }
  cmd.transient_buffers.clear()
}

///|
fn wgpu_end_render_pass(cmd : WgpuCommandState) -> Unit {
  if !cmd.in_pass {
    return
  }
  let list = match cmd.list {
    Some(list) => list
    None => return
  }
  // Non-raising by contract, like the DX12 and Vulkan arms: the failure is
  // recorded and surfaces from `end_commands`.
  try {
    list.end_pass()
  } catch {
    e => wgpu_unsupported(cmd, "ending this render pass (\{e})")
  }
  cmd.in_pass = false
  wgpu_release_bind_group(cmd)
}

///|
fn wgpu_bind_pipeline(cmd : WgpuCommandState, pipe : WgpuPipelineState) -> Unit {
  match cmd.list {
    Some(list) => {
      list.set_pipeline(pipe.pipe)
      cmd.bound = Some(pipe)
    }
    None => wgpu_unsupported(cmd, "binding a pipeline after submission")
  }
}

///|
fn wgpu_draw(cmd : WgpuCommandState, vertices : Int, instances : Int) -> Unit {
  if cmd.bound is None {
    wgpu_unsupported(cmd, "a draw without a bound pipeline")
    return
  }
  wgpu_flush_bindings(cmd)
  match cmd.list {
    Some(list) => list.draw(vertices, instances=instances)
    None => wgpu_unsupported(cmd, "a draw after submission")
  }
}

// ---------------------------------------------------------------------------
// Buffers, vertex inputs and indexed draws
// ---------------------------------------------------------------------------

///|
fn wgpu_buffer_create(
  state : WgpuDeviceState,
  size : Int,
  usage : BufferUsage,
) -> WgpuBufferState raise RhiError {
  let buffer = try {
    state.device.create_buffer(size, usage=wgpu_buffer_usage(usage))
  } catch {
    e => raise wgpu_fail("creating the WebGPU buffer", e)
  }
  { buffer, size }
}

///|
fn wgpu_buffer_write(
  buffer : WgpuBufferState,
  data : Bytes,
  offset : Int,
  count : Int,
) -> Unit raise RhiError {
  if count < 0 || count > data.length() {
    raise RhiError::InvalidArgument(
      "a buffer upload of \{count} bytes exceeds the \{data.length()}-byte payload",
    )
  }
  if offset < 0 || offset + count > buffer.size {
    raise RhiError::AllocationFailed("the buffer upload exceeds the buffer size")
  }
  // `Bytes` is a view-less sequence, so a partial upload is copied out first.
  let payload = if count == data.length() {
    data
  } else {
    Bytes::makei(count, fn(i) { data[i] })
  }
  try {
    buffer.buffer.write(payload, offset=offset)
  } catch {
    e => raise wgpu_fail("uploading into the WebGPU buffer", e)
  }
}

///|
fn wgpu_buffer_write_floats(
  buffer : WgpuBufferState,
  data : FixedArray[Float],
  offset : Int,
) -> Unit raise RhiError {
  try {
    buffer.buffer.write_floats(data, offset=offset)
  } catch {
    e => raise wgpu_fail("uploading floats into the WebGPU buffer", e)
  }
}

///|
fn wgpu_bind_vertex(
  cmd : WgpuCommandState,
  slot : Int,
  buffer : WgpuBufferState,
  offset : Int,
) -> Unit {
  let strides = match cmd.bound {
    Some(pipe) => pipe.strides
    None => {
      wgpu_unsupported(cmd, "binding a vertex buffer before a pipeline")
      return
    }
  }
  if slot < 0 || slot >= strides.length() {
    wgpu_unsupported(cmd, "binding a vertex buffer to an input slot the pipeline does not declare")
    return
  }
  if offset >= buffer.size {
    wgpu_unsupported(cmd, "binding a vertex buffer at an offset past its end")
    return
  }
  match cmd.list {
    Some(list) =>
      try {
        list.set_vertex(slot, buffer.buffer, offset=offset)
      } catch {
        e => wgpu_unsupported(cmd, "binding this vertex buffer (\{e})")
      }
    None => wgpu_unsupported(cmd, "binding a vertex buffer after submission")
  }
}

///|
fn wgpu_filter(filter : Filter) -> @wgpu.Filter {
  match filter {
    Filter::Nearest => @wgpu.Filter::Nearest
    Filter::Linear => @wgpu.Filter::Linear
  }
}

///|
fn wgpu_compare_op(op : CompareOp) -> @wgpu.CompareOp {
  match op {
    CompareOp::Never => @wgpu.CompareOp::Never
    CompareOp::Less => @wgpu.CompareOp::Less
    CompareOp::Equal => @wgpu.CompareOp::Equal
    CompareOp::LessEqual => @wgpu.CompareOp::LessEqual
    CompareOp::Greater => @wgpu.CompareOp::Greater
    CompareOp::NotEqual => @wgpu.CompareOp::NotEqual
    CompareOp::GreaterEqual => @wgpu.CompareOp::GreaterEqual
    CompareOp::Always => @wgpu.CompareOp::Always
  }
}

///|
fn wgpu_sampler_create(
  state : WgpuDeviceState,
  desc : SamplerDesc,
) -> @wgpu.Sampler raise RhiError {
  let address = match desc.address {
    AddressMode::Repeat => @wgpu.AddressMode::Repeat
    AddressMode::ClampToEdge => @wgpu.AddressMode::ClampToEdge
    AddressMode::ClampToBorder =>
      raise RhiError::BackendUnsupported("WebGPU has no border address mode")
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
  try {
    state.device.create_sampler(desc=webgpu_desc)
  } catch {
    e => raise wgpu_fail("creating the WebGPU sampler", e)
  }
}

///|
fn wgpu_bind_texture(
  cmd : WgpuCommandState,
  pipe : WgpuPipelineState,
  slot : Int,
  texture : WgpuTextureState,
  sampler : @wgpu.Sampler,
) -> Unit {
  if slot < 0 || slot >= pipe.texture_bindings.length() {
    wgpu_unsupported(cmd, "binding a texture to a slot the pipeline does not declare")
    return
  }
  let texture_binding = pipe.texture_bindings[slot]
  // Textures and samplers are separate bindings in WGSL; the RHI pairs them per
  // slot, so the sampler table starts after the texture table.
  let sampler_binding = texture_binding + pipe.texture_slots
  cmd.pending_textures.push((texture_binding, texture.tex, sampler_binding, sampler))
  wgpu_release_bind_group(cmd)
}

///|
fn wgpu_bind_index(
  cmd : WgpuCommandState,
  buffer : WgpuBufferState,
  index_type : IndexType,
  offset : Int,
) -> Unit {
  let format = match index_type {
    IndexType::Uint16 => @wgpu.IndexFormat::Uint16
    IndexType::Uint32 => @wgpu.IndexFormat::Uint32
  }
  match cmd.list {
    Some(list) =>
      try {
        list.set_index(buffer.buffer, format, offset=offset)
      } catch {
        e => wgpu_unsupported(cmd, "binding this index buffer (\{e})")
      }
    None => wgpu_unsupported(cmd, "binding an index buffer after submission")
  }
}

///|
/// Where the push constant block lives: one past the highest binding any declared
/// uniform, texture or sampler slot occupies. The rule has to be identical on the
/// shader side, so a WGSL module that uses push constants declares that binding
/// as a `<uniform>`.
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
    // Textures and samplers are separate bindings; the sampler of slot k sits at
    // the start of the sampler table plus k.
    let sampler = binding + texture_slots
    if sampler > highest {
      highest = sampler
    }
  }
  highest + 1
}

///|
/// Uploads a push constant block and records it as a uniform binding.
///
/// A fresh small uniform buffer per call keeps the pipeline's automatic bind
/// group layout usable: a dynamic-offset ring would need an explicit
/// WGPUBindGroupLayout. The buffer is released with the submission, which is what
/// keeps the per-recording cost bounded to the push constants actually used.
fn wgpu_push_constants(
  cmd : WgpuCommandState,
  pipe : WgpuPipelineState,
  data : Bytes,
  floats : FixedArray[Float]?,
) -> Unit {
  if pipe.push_bytes <= 0 {
    wgpu_unsupported(cmd, "push constants on a pipeline that declares none")
    return
  }
  let size = match floats {
    Some(values) => values.length() * 4
    None => data.length()
  }
  if size != pipe.push_bytes {
    wgpu_unsupported(
      cmd,
      "a \{size}-byte push constant block for a \{pipe.push_bytes}-byte pipeline block",
    )
    return
  }
  let buffer = try {
    cmd.device.create_buffer(size, usage=@wgpu.BufferUsage::uniform())
  } catch {
    e => {
      wgpu_unsupported(cmd, "allocating the push constant buffer (\{e})")
      return
    }
  }
  let written = try {
    match floats {
      Some(values) => {
        buffer.write_floats(values)
        true
      }
      None => {
        buffer.write(data)
        true
      }
    }
  } catch {
    e => {
      wgpu_unsupported(cmd, "uploading the push constant block (\{e})")
      false
    }
  }
  if !written {
    buffer.destroy()
    return
  }
  cmd.transient_buffers.push(buffer)
  cmd.pending_uniforms.push((pipe.push_binding, buffer, 0, size))
  wgpu_release_bind_group(cmd)
}

///|
/// Drops the cached bind group, which marks it stale for the next draw.
fn wgpu_release_bind_group(cmd : WgpuCommandState) -> Unit {
  match cmd.bind_group {
    Some(group) => {
      group.destroy()
      cmd.bind_group = None
    }
    None => ()
  }
}

///|
fn wgpu_bind_uniform(
  cmd : WgpuCommandState,
  pipe : WgpuPipelineState,
  slot : Int,
  buffer : WgpuBufferState,
  offset : Int,
  size : Int,
) -> Unit {
  if slot < 0 || slot >= pipe.uniform_bindings.length() {
    wgpu_unsupported(cmd, "binding a uniform to a slot the pipeline does not declare")
    return
  }
  cmd.pending_uniforms.push((pipe.uniform_bindings[slot], buffer.buffer, offset, size))
  // WebGPU bind groups are immutable, so a new binding invalidates the cache.
  wgpu_release_bind_group(cmd)
}

///|
/// Turns the recorded uniforms into a bind group and sets it on the pass. Called
/// right before a draw, which is the last moment before the layout is needed.
fn wgpu_flush_bindings(cmd : WgpuCommandState) -> Unit {
  if cmd.pending_uniforms.length() == 0 && cmd.pending_textures.length() == 0 {
    return
  }
  let pipe = match cmd.bound {
    Some(pipe) => pipe
    None => {
      wgpu_unsupported(cmd, "drawing with uniforms but no bound pipeline")
      return
    }
  }
  let list = match cmd.list {
    Some(list) => list
    None => {
      wgpu_unsupported(cmd, "drawing with uniforms after submission")
      return
    }
  }
  let entries : Array[@wgpu.BindEntry] = []
  for entry in cmd.pending_uniforms {
    let (binding, buffer, offset, size) = entry
    entries.push(
      @wgpu.BindEntry::uniform(
        binding,
        buffer,
        offset=offset,
        size=if size > 0 { size } else { 0 },
      ),
    )
  }
  for entry in cmd.pending_textures {
    let (texture_binding, texture, sampler_binding, sampler) = entry
    entries.push(@wgpu.BindEntry::texture(texture_binding, texture))
    entries.push(@wgpu.BindEntry::sampler(sampler_binding, sampler))
  }
  let group = try {
    pipe.pipe.create_bind_group(entries)
  } catch {
    e => {
      wgpu_unsupported(cmd, "creating this uniform bind group (\{e})")
      return
    }
  }
  cmd.pending_uniforms.clear()
  cmd.pending_textures.clear()
  wgpu_release_bind_group(cmd)
  cmd.bind_group = Some(group)
  try {
    list.set_bind_group(0, group)
  } catch {
    e => wgpu_unsupported(cmd, "setting this bind group (\{e})")
  }
}

///|
fn wgpu_draw_indexed(
  cmd : WgpuCommandState,
  index_count : Int,
  instances : Int,
  first_index : Int,
  vertex_offset : Int,
  first_instance : Int,
) -> Unit {
  if cmd.bound is None {
    wgpu_unsupported(cmd, "an indexed draw without a bound pipeline")
    return
  }
  wgpu_flush_bindings(cmd)
  match cmd.list {
    Some(list) =>
      list.draw_indexed(
        index_count,
        instances=instances,
        first_index=first_index,
        base_vertex=vertex_offset,
        first_instance=first_instance,
      )
    None => wgpu_unsupported(cmd, "an indexed draw after submission")
  }
}

// ---------------------------------------------------------------------------
// Swapchain (window presentation)
// ---------------------------------------------------------------------------

///|
fn wgpu_platform() -> @wgpu.Platform {
  match @win.platform() {
    @win.Platform::Windows => @wgpu.Platform::Windows
    @win.Platform::MacOS => @wgpu.Platform::MacOS
    @win.Platform::Linux => @wgpu.Platform::Linux
  }
}

///|
fn wgpu_present_mode(mode : PresentMode) -> @wgpu.PresentMode {
  match mode {
    PresentMode::Fifo => @wgpu.PresentMode::Fifo
    PresentMode::Mailbox => @wgpu.PresentMode::Mailbox
    PresentMode::Immediate => @wgpu.PresentMode::Immediate
  }
}

///|
fn wgpu_swapchain_create(
  state : WgpuDeviceState,
  desc : SwapchainDesc,
) -> WgpuSwapchainState raise RhiError {
  let window = @win.create(desc.width, desc.height, desc.title)
  if window == (0 : UInt64) {
    raise RhiError::SwapchainFailed("no native window for the WebGPU surface")
  }
  let surface = try {
    @wgpu.Surface::create(
      state.device,
      wgpu_platform(),
      @win.is_wayland(),
      @win.native_display(window),
      @win.native_handle(window),
    )
  } catch {
    e => {
      @win.destroy(window)
      raise wgpu_fail("creating the WebGPU surface", e)
    }
  }
  // WebGPU surfaces advertise their accepted formats, so ask instead of
  // assuming: X11/Vulkan commonly prefers BGRA8, Metal RGBA8.
  let format = wgpu_texture_format_rhi(
    surface.preferred_format(@wgpu.TextureFormat::RGBA8),
  )
  let present_mode = wgpu_present_mode(desc.present_mode)
  try {
    surface.configure(
      state.device,
      desc.width,
      desc.height,
      wgpu_texture_format(format),
      present_mode~,
      copy_src=desc.enable_readback,
    )
  } catch {
    e => {
      surface.destroy()
      @win.destroy(window)
      raise wgpu_fail("configuring the WebGPU surface", e)
    }
  }
  {
    device: state,
    surface,
    window,
    width: desc.width,
    height: desc.height,
    format,
    clear: desc.clear_color,
    present_mode,
    enable_readback: desc.enable_readback,
    depth_format: if desc.depth { Some(desc.depth_format) } else { None },
    depth: None,
    pixels: None,
  }
}

///|
fn wgpu_swapchain_destroy(sc : WgpuSwapchainState) -> Unit {
  let _ = sc.device.device.wait_idle()
  match sc.depth {
    Some(texture) => texture.destroy()
    None => ()
  }
  sc.surface.destroy()
  @win.destroy(sc.window)
}

///|
fn wgpu_swapchain_readback(sc : WgpuSwapchainState) -> FixedArray[Byte] {
  match sc.pixels {
    Some(pixels) => pixels
    None => FixedArray::make(0, (0 : Byte))
  }
}

///|
/// Reconfigures the surface when the window changed size. Called from the RHI's
/// `sync_size`, which the windowed examples drive once per frame.
fn wgpu_swapchain_sync_size(sc : WgpuSwapchainState) -> Unit raise RhiError {
  let (width, height) = @win.framebuffer_size(sc.window)
  if width <= 0 || height <= 0 || (width == sc.width && height == sc.height) {
    return
  }
  try {
    sc.surface.configure(
      sc.device.device,
      width,
      height,
      wgpu_texture_format(sc.format),
      present_mode=sc.present_mode,
      copy_src=sc.enable_readback,
    )
  } catch {
    e => raise wgpu_fail("reconfiguring the WebGPU surface", e)
  }
  sc.width = width
  sc.height = height
}

///|
/// Acquires the next back buffer and opens a recording for it.
fn wgpu_begin_frame_commands(sc : WgpuSwapchainState) -> WgpuCommandState raise RhiError {
  let list = try {
    sc.device.device.create_command_list()
  } catch {
    e => raise wgpu_fail("creating a WebGPU command list", e)
  }
  let target = try {
    sc.surface.acquire(sc.device.device)
  } catch {
    e => {
      list.destroy()
      raise wgpu_fail("acquiring the WebGPU back buffer", e)
    }
  }
  {
    device: sc.device.device,
    list: Some(list),
    bound: None,
    in_pass: false,
    pending_uniforms: [],
    pending_textures: [],
    transient_buffers: [],
    bind_group: None,
    target: Some(target),
    error: None,
  }
}

///|
/// The swapchain's depth attachment, created on demand and recreated whenever the
/// window size changed.
fn wgpu_swapchain_depth(sc : WgpuSwapchainState) -> @wgpu.Texture? raise RhiError {
  let format = match sc.depth_format {
    Some(format) => format
    None => return None
  }
  match sc.depth {
    Some(texture) => {
      if texture.width() == sc.width && texture.height() == sc.height {
        return Some(texture)
      }
      texture.destroy()
      sc.depth = None
    }
    None => ()
  }
  let texture = try {
    sc.device.device.create_texture(
      sc.width,
      sc.height,
      format=wgpu_texture_format(format),
      usage=@wgpu.TextureUsage::render_attachment(),
    )
  } catch {
    e => raise wgpu_fail("creating the WebGPU swapchain depth texture", e)
  }
  sc.depth = Some(texture)
  Some(texture)
}

///|
fn wgpu_begin_swapchain_pass(
  cmd : WgpuCommandState,
  load_op : LoadOp,
  clear_color : ClearColor?,
  fallback : ClearColor,
  depth : @wgpu.Texture?,
) -> Unit raise RhiError {
  let target = match cmd.target {
    Some(target) => target
    None => raise RhiError::CommandFailed("no WebGPU back buffer is acquired for this frame")
  }
  let clear = match clear_color {
    Some(color) => color
    None => fallback
  }
  let depth_attachment = match depth {
    Some(texture) => Some((texture, LoadOp::Clear, (1.0 : Float)))
    None => None
  }
  wgpu_begin_pass_on(cmd, target, load_op, clear, depth_attachment, None)
}

///|
fn wgpu_begin_frame(sc : WgpuSwapchainState) -> WgpuCommandState raise RhiError {
  let cmd = wgpu_begin_frame_commands(sc)
  let depth = wgpu_swapchain_depth(sc)
  let _ = wgpu_begin_swapchain_pass(cmd, LoadOp::Clear, None, sc.clear, depth)
  cmd
}

///|
/// Ends the pass, submits, reads the back buffer back when the swapchain was
/// created for verification, then presents.
fn wgpu_end_frame(sc : WgpuSwapchainState, cmd : WgpuCommandState) -> Unit raise RhiError {
  let list = match cmd.list {
    Some(list) => list
    None => raise RhiError::CommandFailed("this WebGPU command list was already submitted")
  }
  cmd.list = None
  if cmd.in_pass {
    cmd.in_pass = false
    try {
      list.end_pass()
    } catch {
      e => raise wgpu_fail("ending the WebGPU render pass", e)
    }
  }
  wgpu_release_bind_group(cmd)
  match cmd.error {
    Some(message) => {
      wgpu_release_transients(cmd)
      list.destroy()
      raise RhiError::BackendUnsupported(message)
    }
    None => ()
  }
  try {
    sc.device.device.submit(list)
  } catch {
    e => raise wgpu_fail("submitting the WebGPU frame", e)
  }
  let target = cmd.target
  cmd.target = None
  match target {
    Some(back_buffer) => {
      // The readback has to happen before `present`, while the acquired
      // texture is still valid.
      if sc.enable_readback {
        let state : WgpuTextureState = {
          device: sc.device.device,
          tex: back_buffer,
          width: sc.width,
          height: sc.height,
          format: sc.format,
          is_depth: false,
          samples: 1,
        }
        sc.pixels = Some(wgpu_texture_readback(state))
      }
      back_buffer.destroy()
    }
    None => raise RhiError::CommandFailed("no WebGPU back buffer is acquired for this frame")
  }
  try {
    sc.surface.present()
  } catch {
    e => raise wgpu_fail("presenting the WebGPU frame", e)
  }
}
