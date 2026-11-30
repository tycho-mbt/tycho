// Vulkan backend — pipeline batch.
//
// Graphics and compute pipelines, descriptor set layouts + per-frame pools, the
// pipeline cache and the swapchain convenience entry points. Dynamic rendering
// is used throughout (the device requires Vulkan 1.3), so pipelines carry their
// attachment formats through `VkPipelineRenderingCreateInfo` rather than a
// render-pass object.
//
// Deliberately out of scope:
//   * mesh pipelines: the device does not enable `VK_EXT_mesh_shader`, so the
//     entry point reports the gap instead of building a pipeline that cannot
//     draw (the mesh batch enables the feature first);
//   * bindless heaps: `PipelineDesc::bindless_heap` is rejected until the
//     bindless batch lands, instead of silently dropping the extra set;
//   * descriptor binding itself, which belongs to the commands batch.

const SETS_PER_FRAME : Int = 16

priv struct VkPipelineState {
  d : VkDeviceState
  pipeline : @vk.VkPipeline
  layout : @vk.VkPipelineLayout
  set_layout : @vk.VkDescriptorSetLayout
  pools : Array[@vk.VkDescriptorPool]
  vert_module : @vk.VkShaderModule
  frag_module : @vk.VkShaderModule
  stage_flags : UInt32
  stencil_ref : UInt32?
  compute : Bool
  // Descriptor binding state. `frame_sets` holds pools of sets per frame slot;
  // `slot_dirty` marks that the recorded bindings changed since the last flush
  // and a fresh set must be written.
  frame_sets : FixedArray[Array[@vk.VkDescriptorSet]]
  set_cursor : FixedArray[Int]
  slot_dirty : FixedArray[Bool]
  last_gen : FixedArray[UInt64]
  uniform_slots : Int
  texture_slots : Int
  storage_slots : Int
  storage_image_slots : Int
  accel_slots : Int
  uniform_bindings : FixedArray[Int]
  texture_bindings : FixedArray[Int]
  storage_bindings : FixedArray[Int]
  storage_image_bindings : FixedArray[Int]
  cur_uniforms : FixedArray[(UInt64, Int, Int)?]
  cur_textures : FixedArray[(UInt64, UInt64)?]
  cur_storage : FixedArray[(UInt64, Int, Int)?]
  cur_storage_images : FixedArray[UInt64?]
}

priv enum NativePipeline {
  Vk(VkPipelineState)
  Wgpu(WgpuPipelineState)
}

let g_pipelines : Ref[Array[NativePipeline?]] = Ref([])

fn store_pipeline(state : VkPipelineState) -> UInt64 {
  g_pipelines.val.push(Some(NativePipeline::Vk(state)))
  g_pipelines.val.length().to_uint64()
}

fn store_wgpu_pipeline(state : WgpuPipelineState) -> UInt64 {
  g_pipelines.val.push(Some(NativePipeline::Wgpu(state)))
  g_pipelines.val.length().to_uint64()
}

fn peek_native_pipeline(id : UInt64) -> NativePipeline? {
  let index = id.to_int() - 1
  if index < 0 || index >= g_pipelines.val.length() {
    None
  } else {
    g_pipelines.val[index]
  }
}

fn peek_vk_pipeline(id : UInt64) -> VkPipelineState? {
  match peek_native_pipeline(id) {
    Some(Vk(state)) => Some(state)
    Some(Wgpu(_)) => {
      set_error(
        "pipeline \{id} belongs to a webgpu device: this entry point is Vulkan-only so far",
      )
      None
    }
    None => None
  }
}

// ---------------------------------------------------------------- mappings

fn vk_topology(topology : @types.PrimitiveTopology) -> UInt32 {
  match topology {
    @types.PrimitiveTopology::TriangleList => @vk.VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST
    @types.PrimitiveTopology::TriangleStrip => @vk.VK_PRIMITIVE_TOPOLOGY_TRIANGLE_STRIP
    @types.PrimitiveTopology::LineList => @vk.VK_PRIMITIVE_TOPOLOGY_LINE_LIST
    @types.PrimitiveTopology::LineStrip => @vk.VK_PRIMITIVE_TOPOLOGY_LINE_STRIP
    @types.PrimitiveTopology::PointList => @vk.VK_PRIMITIVE_TOPOLOGY_POINT_LIST
  }
}

fn vk_cull(mode : @types.CullMode) -> UInt32 {
  match mode {
    @types.CullMode::None => @vk.VK_CULL_MODE_NONE
    @types.CullMode::Back => @vk.VK_CULL_MODE_BACK_BIT
    @types.CullMode::Front => @vk.VK_CULL_MODE_FRONT_BIT
  }
}

fn vk_front_face(face : @types.FrontFace) -> UInt32 {
  match face {
    @types.FrontFace::Clockwise => @vk.VK_FRONT_FACE_CLOCKWISE
    @types.FrontFace::CounterClockwise => @vk.VK_FRONT_FACE_COUNTER_CLOCKWISE
  }
}

fn vk_step_mode(mode : @types.VertexStepMode) -> UInt32 {
  match mode {
    @types.VertexStepMode::Vertex => @vk.VK_VERTEX_INPUT_RATE_VERTEX
    @types.VertexStepMode::Instance => @vk.VK_VERTEX_INPUT_RATE_INSTANCE
  }
}

fn vk_vertex_format(format : @types.VertexFormat) -> UInt32 {
  match format {
    @types.VertexFormat::Float1 => @vk.VK_FORMAT_R32_SFLOAT
    @types.VertexFormat::Float2 => @vk.VK_FORMAT_R32G32_SFLOAT
    @types.VertexFormat::Float3 => @vk.VK_FORMAT_R32G32B32_SFLOAT
    @types.VertexFormat::Float4 => @vk.VK_FORMAT_R32G32B32A32_SFLOAT
    @types.VertexFormat::Int1 => @vk.VK_FORMAT_R32_SINT
    @types.VertexFormat::Uint1 => @vk.VK_FORMAT_R32_UINT
    @types.VertexFormat::Unorm8x4 => @vk.VK_FORMAT_R8G8B8A8_UNORM
    @types.VertexFormat::Uint16x4 => @vk.VK_FORMAT_R16G16B16A16_UINT
  }
}

fn vk_blend_factor(factor : @types.BlendFactor) -> UInt32 {
  match factor {
    @types.BlendFactor::Zero => @vk.VK_BLEND_FACTOR_ZERO
    @types.BlendFactor::One => @vk.VK_BLEND_FACTOR_ONE
    @types.BlendFactor::SrcColor => @vk.VK_BLEND_FACTOR_SRC_COLOR
    @types.BlendFactor::OneMinusSrcColor => @vk.VK_BLEND_FACTOR_ONE_MINUS_SRC_COLOR
    @types.BlendFactor::DstColor => @vk.VK_BLEND_FACTOR_DST_COLOR
    @types.BlendFactor::OneMinusDstColor => @vk.VK_BLEND_FACTOR_ONE_MINUS_DST_COLOR
    @types.BlendFactor::SrcAlpha => @vk.VK_BLEND_FACTOR_SRC_ALPHA
    @types.BlendFactor::OneMinusSrcAlpha => @vk.VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA
    @types.BlendFactor::DstAlpha => @vk.VK_BLEND_FACTOR_DST_ALPHA
    @types.BlendFactor::OneMinusDstAlpha => @vk.VK_BLEND_FACTOR_ONE_MINUS_DST_ALPHA
  }
}

fn vk_blend_op(op : @types.BlendOp) -> UInt32 {
  match op {
    @types.BlendOp::Add => @vk.VK_BLEND_OP_ADD
    @types.BlendOp::Subtract => @vk.VK_BLEND_OP_SUBTRACT
    @types.BlendOp::ReverseSubtract => @vk.VK_BLEND_OP_REVERSE_SUBTRACT
    @types.BlendOp::Min => @vk.VK_BLEND_OP_MIN
    @types.BlendOp::Max => @vk.VK_BLEND_OP_MAX
  }
}

fn vk_stencil_op(op : @types.StencilOp) -> UInt32 {
  match op {
    @types.StencilOp::Keep => @vk.VK_STENCIL_OP_KEEP
    @types.StencilOp::Zero => @vk.VK_STENCIL_OP_ZERO
    @types.StencilOp::Replace => @vk.VK_STENCIL_OP_REPLACE
    @types.StencilOp::IncrementAndClamp => @vk.VK_STENCIL_OP_INCREMENT_AND_CLAMP
    @types.StencilOp::DecrementAndClamp => @vk.VK_STENCIL_OP_DECREMENT_AND_CLAMP
    @types.StencilOp::Invert => @vk.VK_STENCIL_OP_INVERT
    @types.StencilOp::IncrementAndWrap => @vk.VK_STENCIL_OP_INCREMENT_AND_WRAP
    @types.StencilOp::DecrementAndWrap => @vk.VK_STENCIL_OP_DECREMENT_AND_WRAP
  }
}

fn vk_stencil_face(
  face : @types.StencilFaceState,
  compare_mask : UInt32,
  write_mask : UInt32,
  reference : UInt32,
) -> @vk.VkStencilOpState {
  let state = @vk.VkStencilOpState::new()
  state.set_failOp(vk_stencil_op(face.fail_op))
  state.set_passOp(vk_stencil_op(face.pass_op))
  state.set_depthFailOp(vk_stencil_op(face.depth_fail_op))
  state.set_compareOp(vk_compare(face.compare_op))
  state.set_compareMask(compare_mask)
  state.set_writeMask(write_mask)
  state.set_reference(reference)
  state
}

fn configure_blend_attachment(
  attachments : @vk.VkPipelineColorBlendAttachmentState,
  index : Int,
  mode : @types.BlendMode,
  write : Bool,
) -> Unit {
  let mask = if write {
    @vk.VK_COLOR_COMPONENT_R_BIT |
    @vk.VK_COLOR_COMPONENT_G_BIT |
    @vk.VK_COLOR_COMPONENT_B_BIT |
    @vk.VK_COLOR_COMPONENT_A_BIT
  } else {
    (0 : UInt32)
  }
  attachments.set_colorWriteMask_at(index, mask)
  let (src_color, dst_color, src_alpha, dst_alpha) = match mode {
    @types.BlendMode::Opaque => return
    @types.BlendMode::Alpha =>
      (
        @vk.VK_BLEND_FACTOR_SRC_ALPHA,
        @vk.VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA,
        @vk.VK_BLEND_FACTOR_ONE,
        @vk.VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA,
      )
    @types.BlendMode::Additive =>
      (
        @vk.VK_BLEND_FACTOR_SRC_ALPHA,
        @vk.VK_BLEND_FACTOR_ONE,
        @vk.VK_BLEND_FACTOR_ONE,
        @vk.VK_BLEND_FACTOR_ONE,
      )
    @types.BlendMode::Premultiplied =>
      (
        @vk.VK_BLEND_FACTOR_ONE,
        @vk.VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA,
        @vk.VK_BLEND_FACTOR_ONE,
        @vk.VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA,
      )
    @types.BlendMode::Multiply =>
      (
        @vk.VK_BLEND_FACTOR_DST_COLOR,
        @vk.VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA,
        @vk.VK_BLEND_FACTOR_ONE,
        @vk.VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA,
      )
    @types.BlendMode::DstIn =>
      (
        @vk.VK_BLEND_FACTOR_ZERO,
        @vk.VK_BLEND_FACTOR_SRC_ALPHA,
        @vk.VK_BLEND_FACTOR_ZERO,
        @vk.VK_BLEND_FACTOR_SRC_ALPHA,
      )
    @types.BlendMode::SrcIn =>
      (
        @vk.VK_BLEND_FACTOR_DST_ALPHA,
        @vk.VK_BLEND_FACTOR_ZERO,
        @vk.VK_BLEND_FACTOR_DST_ALPHA,
        @vk.VK_BLEND_FACTOR_ZERO,
      )
    @types.BlendMode::Clear =>
      (
        @vk.VK_BLEND_FACTOR_ZERO,
        @vk.VK_BLEND_FACTOR_ZERO,
        @vk.VK_BLEND_FACTOR_ZERO,
        @vk.VK_BLEND_FACTOR_ZERO,
      )
  }
  attachments.set_blendEnable_at(index, (1 : UInt32))
  attachments.set_srcColorBlendFactor_at(index, src_color)
  attachments.set_dstColorBlendFactor_at(index, dst_color)
  attachments.set_colorBlendOp_at(index, @vk.VK_BLEND_OP_ADD)
  attachments.set_srcAlphaBlendFactor_at(index, src_alpha)
  attachments.set_dstAlphaBlendFactor_at(index, dst_alpha)
  attachments.set_alphaBlendOp_at(index, @vk.VK_BLEND_OP_ADD)
}

fn configure_blend_state(
  attachments : @vk.VkPipelineColorBlendAttachmentState,
  index : Int,
  state : @types.BlendState,
) -> Unit {
  attachments.set_blendEnable_at(index, (1 : UInt32))
  attachments.set_srcColorBlendFactor_at(index, vk_blend_factor(state.src_color))
  attachments.set_dstColorBlendFactor_at(index, vk_blend_factor(state.dst_color))
  attachments.set_colorBlendOp_at(index, vk_blend_op(state.color_op))
  attachments.set_srcAlphaBlendFactor_at(index, vk_blend_factor(state.src_alpha))
  attachments.set_dstAlphaBlendFactor_at(index, vk_blend_factor(state.dst_alpha))
  attachments.set_alphaBlendOp_at(index, vk_blend_op(state.alpha_op))
}

fn resolve_slot_bindings(
  count : Int,
  explicit : Array[Int],
  default_start : Int,
) -> FixedArray[Int] {
  FixedArray::makei(count, fn(i) {
    if i < explicit.length() {
      explicit[i]
    } else {
      default_start + i
    }
  })
}

// ---------------------------------------------------------------- descriptors

fn alloc_pool_chunk(
  d : VkDeviceState,
  set_layout : @vk.VkDescriptorSetLayout,
  uniform_slots : Int,
  texture_slots : Int,
  storage_slots : Int,
  storage_image_slots : Int,
  accel_slots : Int,
  count : Int,
) -> (@vk.VkDescriptorPool, Array[@vk.VkDescriptorSet])? {
  let na = @vk.VkAllocationCallbacks::null()
  let kinds = (if uniform_slots > 0 { 1 } else { 0 }) +
    (if texture_slots > 0 { 1 } else { 0 }) +
    (if storage_slots > 0 { 1 } else { 0 }) +
    (if storage_image_slots > 0 { 1 } else { 0 }) +
    (if accel_slots > 0 { 1 } else { 0 })
  let sizes = @vk.VkDescriptorPoolSize::array(kinds)
  let mut si = 0
  if uniform_slots > 0 {
    sizes.set_type_at(si, @vk.VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER)
    sizes.set_descriptorCount_at(si, (uniform_slots * count).reinterpret_as_uint())
    si = si + 1
  }
  if texture_slots > 0 {
    sizes.set_type_at(si, @vk.VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER)
    sizes.set_descriptorCount_at(si, (texture_slots * count).reinterpret_as_uint())
    si = si + 1
  }
  if storage_slots > 0 {
    sizes.set_type_at(si, @vk.VK_DESCRIPTOR_TYPE_STORAGE_BUFFER)
    sizes.set_descriptorCount_at(si, (storage_slots * count).reinterpret_as_uint())
    si = si + 1
  }
  if storage_image_slots > 0 {
    sizes.set_type_at(si, @vk.VK_DESCRIPTOR_TYPE_STORAGE_IMAGE)
    sizes.set_descriptorCount_at(
      si,
      (storage_image_slots * count).reinterpret_as_uint(),
    )
    si = si + 1
  }
  if accel_slots > 0 {
    sizes.set_type_at(si, @vk.VK_DESCRIPTOR_TYPE_ACCELERATION_STRUCTURE_KHR)
    sizes.set_descriptorCount_at(si, (accel_slots * count).reinterpret_as_uint())
    si = si + 1
  }
  let dpci = @vk.VkDescriptorPoolCreateInfo::new()
  dpci.set_maxSets(count.reinterpret_as_uint())
  dpci.set_poolSizeCount(kinds.reinterpret_as_uint())
  if kinds > 0 {
    dpci.set_pPoolSizes(sizes)
  }
  let pool_out = FixedArray::make(1, @vk.VkDescriptorPool::null())
  let pr = (d.dfn.vkCreateDescriptorPool)(d.dev, dpci, na, pool_out)
  dpci.free()
  sizes.free()
  if pr != 0 {
    set_error("vkCreateDescriptorPool failed with code \{pr}")
    return None
  }
  let pool = pool_out[0]
  let layouts = FixedArray::make(count, set_layout)
  let ai = @vk.VkDescriptorSetAllocateInfo::new()
  ai.set_descriptorPool(pool)
  ai.set_descriptorSetCount(count.reinterpret_as_uint())
  ai.set_pSetLayouts(layouts)
  let sets = FixedArray::make(count, @vk.VkDescriptorSet::null())
  let ar = (d.dfn.vkAllocateDescriptorSets)(d.dev, ai, sets)
  ai.free()
  if ar != 0 {
    set_error("vkAllocateDescriptorSets failed with code \{ar}")
    (d.dfn.vkDestroyDescriptorPool)(d.dev, pool, na)
    return None
  }
  let list : Array[@vk.VkDescriptorSet] = []
  for i = 0; i < count; i = i + 1 {
    list.push(sets[i])
  }
  Some((pool, list))
}

fn create_descriptor_layout(
  d : VkDeviceState,
  u_bindings : FixedArray[Int],
  t_bindings : FixedArray[Int],
  s_bindings : FixedArray[Int],
  si_bindings : FixedArray[Int],
  a_bindings : FixedArray[Int],
  stages : UInt32,
) -> (@vk.VkDescriptorSetLayout, Array[@vk.VkDescriptorPool], FixedArray[Array[@vk.VkDescriptorSet]])? {
  let na = @vk.VkAllocationCallbacks::null()
  let total = u_bindings.length() +
    t_bindings.length() +
    s_bindings.length() +
    si_bindings.length() +
    a_bindings.length()
  let bindings = @vk.VkDescriptorSetLayoutBinding::array(total)
  let mut bi = 0
  for i = 0; i < u_bindings.length(); i = i + 1 {
    bindings.set_binding_at(bi, u_bindings[i].reinterpret_as_uint())
    bindings.set_descriptorType_at(bi, @vk.VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER)
    bindings.set_descriptorCount_at(bi, (1 : UInt32))
    bindings.set_stageFlags_at(bi, stages)
    bi = bi + 1
  }
  for i = 0; i < t_bindings.length(); i = i + 1 {
    bindings.set_binding_at(bi, t_bindings[i].reinterpret_as_uint())
    bindings.set_descriptorType_at(bi, @vk.VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER)
    bindings.set_descriptorCount_at(bi, (1 : UInt32))
    // Sampled textures can be read from any stage the pipeline was built for,
    // so the layout advertises every active stage rather than fragment only.
    bindings.set_stageFlags_at(bi, stages)
    bi = bi + 1
  }
  for i = 0; i < s_bindings.length(); i = i + 1 {
    bindings.set_binding_at(bi, s_bindings[i].reinterpret_as_uint())
    bindings.set_descriptorType_at(bi, @vk.VK_DESCRIPTOR_TYPE_STORAGE_BUFFER)
    bindings.set_descriptorCount_at(bi, (1 : UInt32))
    bindings.set_stageFlags_at(bi, stages | @vk.VK_SHADER_STAGE_COMPUTE_BIT)
    bi = bi + 1
  }
  for i = 0; i < si_bindings.length(); i = i + 1 {
    bindings.set_binding_at(bi, si_bindings[i].reinterpret_as_uint())
    bindings.set_descriptorType_at(bi, @vk.VK_DESCRIPTOR_TYPE_STORAGE_IMAGE)
    bindings.set_descriptorCount_at(bi, (1 : UInt32))
    bindings.set_stageFlags_at(bi, stages | @vk.VK_SHADER_STAGE_COMPUTE_BIT)
    bi = bi + 1
  }
  for i = 0; i < a_bindings.length(); i = i + 1 {
    bindings.set_binding_at(bi, a_bindings[i].reinterpret_as_uint())
    bindings.set_descriptorType_at(
      bi,
      @vk.VK_DESCRIPTOR_TYPE_ACCELERATION_STRUCTURE_KHR,
    )
    bindings.set_descriptorCount_at(bi, (1 : UInt32))
    bindings.set_stageFlags_at(bi, stages | @vk.VK_SHADER_STAGE_COMPUTE_BIT)
    bi = bi + 1
  }
  let dslci = @vk.VkDescriptorSetLayoutCreateInfo::new()
  dslci.set_bindingCount(total.reinterpret_as_uint())
  dslci.set_pBindings(bindings)
  let layout_out = FixedArray::make(1, @vk.VkDescriptorSetLayout::null())
  let lr = (d.dfn.vkCreateDescriptorSetLayout)(d.dev, dslci, na, layout_out)
  bindings.free()
  dslci.free()
  if lr != 0 {
    set_error("vkCreateDescriptorSetLayout failed with code \{lr}")
    return None
  }
  let set_layout = layout_out[0]
  let frame_sets : FixedArray[Array[@vk.VkDescriptorSet]] = FixedArray::makei(
    MAX_FRAMES,
    fn(_i) { [] },
  )
  let pools : Array[@vk.VkDescriptorPool] = []
  if total == 0 {
    return Some((set_layout, pools, frame_sets))
  }
  for f = 0; f < MAX_FRAMES; f = f + 1 {
    let chunk = alloc_pool_chunk(
      d,
      set_layout,
      u_bindings.length(),
      t_bindings.length(),
      s_bindings.length(),
      si_bindings.length(),
      a_bindings.length(),
      SETS_PER_FRAME,
    )
    match chunk {
      Some((pool, sets)) => {
        pools.push(pool)
        for s in sets {
          frame_sets[f].push(s)
        }
      }
      None => {
        for p in pools {
          (d.dfn.vkDestroyDescriptorPool)(d.dev, p, na)
        }
        (d.dfn.vkDestroyDescriptorSetLayout)(d.dev, set_layout, na)
        return None
      }
    }
  }
  Some((set_layout, pools, frame_sets))
}

fn create_shader_module(d : VkDeviceState, spv : FixedArray[UInt32]) -> @vk.VkShaderModule? {
  let ci = @vk.VkShaderModuleCreateInfo::new()
  ci.set_codeSize((spv.length() * 4).to_uint64())
  ci.set_pCode(spv)
  let out = FixedArray::make(1, @vk.VkShaderModule::null())
  let r = (d.dfn.vkCreateShaderModule)(
    d.dev,
    ci,
    @vk.VkAllocationCallbacks::null(),
    out,
  )
  ci.free()
  if r != 0 {
    set_error("vkCreateShaderModule failed with code \{r}")
    None
  } else {
    Some(out[0])
  }
}

// ---------------------------------------------------------------- graphics

fn create_graphics_pipeline(
  d : VkDeviceState,
  desc : @types.PipelineDesc,
  default_color_format : UInt32,
) -> UInt64 {
  let na = @vk.VkAllocationCallbacks::null()
  let raster = desc.raster
  let depth_state = desc.depth_or_default()
  if desc.vert.length() == 0 ||
    (!depth_state.depth_only && desc.frag.length() == 0) {
    set_error("graphics pipeline requires non-empty SPIR-V shaders")
    return 0
  }
  match desc.bindless_heap {
    Some(_) => {
      set_error("bindless pipelines need the bindless batch (not ported yet)")
      return 0
    }
    None => ()
  }
  let has_frag = desc.frag.length() > 0
  let vert_module = match create_shader_module(d, desc.vert) {
    Some(m) => m
    None => return 0
  }
  let frag_module = if has_frag {
    match create_shader_module(d, desc.frag) {
      Some(m) => m
      None => {
        (d.dfn.vkDestroyShaderModule)(d.dev, vert_module, na)
        return 0
      }
    }
  } else {
    @vk.VkShaderModule::null()
  }
  let stage_count = if has_frag { 2 } else { 1 }
  let stages = @vk.VkPipelineShaderStageCreateInfo::array(stage_count)
  stages.set_stage_at(0, @vk.VK_SHADER_STAGE_VERTEX_BIT)
  stages.set_module_at(0, vert_module)
  stages.set_pName_at(0, @vk.cstr(desc.vert_entry))
  if has_frag {
    stages.set_stage_at(1, @vk.VK_SHADER_STAGE_FRAGMENT_BIT)
    stages.set_module_at(1, frag_module)
    stages.set_pName_at(1, @vk.cstr(desc.frag_entry))
  }
  let stage_flags = if has_frag {
    @vk.VK_SHADER_STAGE_VERTEX_BIT | @vk.VK_SHADER_STAGE_FRAGMENT_BIT
  } else {
    @vk.VK_SHADER_STAGE_VERTEX_BIT
  }

  let use_layouts = desc.vertex_layouts.length() > 0
  let binding_count = if use_layouts {
    desc.vertex_layouts.length()
  } else if desc.vertex_formats.length() > 0 {
    1
  } else {
    0
  }
  let attribute_count = if use_layouts {
    let mut total = 0
    for layout in desc.vertex_layouts {
      total = total + layout.attributes.length()
    }
    total
  } else {
    desc.vertex_formats.length()
  }
  let attributes = @vk.VkVertexInputAttributeDescription::array(attribute_count)
  let vertex_bindings = @vk.VkVertexInputBindingDescription::array(binding_count)
  if use_layouts {
    let mut ai = 0
    for bi = 0; bi < desc.vertex_layouts.length(); bi = bi + 1 {
      let layout = desc.vertex_layouts[bi]
      vertex_bindings.set_binding_at(bi, bi.reinterpret_as_uint())
      vertex_bindings.set_stride_at(bi, layout.stride.reinterpret_as_uint())
      vertex_bindings.set_inputRate_at(bi, vk_step_mode(layout.step_mode))
      for attribute in layout.attributes {
        attributes.set_binding_at(ai, bi.reinterpret_as_uint())
        attributes.set_location_at(ai, attribute.location.reinterpret_as_uint())
        attributes.set_format_at(ai, vk_vertex_format(attribute.format))
        attributes.set_offset_at(ai, attribute.offset.reinterpret_as_uint())
        ai = ai + 1
      }
    }
  } else if desc.vertex_formats.length() > 0 {
    let mut offset = 0
    for i = 0; i < desc.vertex_formats.length(); i = i + 1 {
      let format = desc.vertex_formats[i]
      attributes.set_binding_at(i, (0 : UInt32))
      attributes.set_location_at(i, i.reinterpret_as_uint())
      attributes.set_format_at(i, vk_vertex_format(format))
      attributes.set_offset_at(i, offset.reinterpret_as_uint())
      offset = offset + format.bytes()
    }
    vertex_bindings.set_binding_at(0, (0 : UInt32))
    vertex_bindings.set_stride_at(0, offset.reinterpret_as_uint())
    vertex_bindings.set_inputRate_at(0, @vk.VK_VERTEX_INPUT_RATE_VERTEX)
  }
  let vertex_input = @vk.VkPipelineVertexInputStateCreateInfo::new()
  if binding_count > 0 {
    vertex_input.set_vertexBindingDescriptionCount(
      binding_count.reinterpret_as_uint(),
    )
    vertex_input.set_pVertexBindingDescriptions(vertex_bindings)
  }
  if attribute_count > 0 {
    vertex_input.set_vertexAttributeDescriptionCount(
      attribute_count.reinterpret_as_uint(),
    )
    vertex_input.set_pVertexAttributeDescriptions(attributes)
  }
  let input_assembly = @vk.VkPipelineInputAssemblyStateCreateInfo::new()
  input_assembly.set_topology(vk_topology(raster.topology))
  let viewport_state = @vk.VkPipelineViewportStateCreateInfo::new()
  viewport_state.set_viewportCount((1 : UInt32))
  viewport_state.set_scissorCount((1 : UInt32))

  let has_stencil = match depth_state.stencil {
    Some(_) => true
    None => false
  }
  let dyn_count = if has_stencil { 3 } else { 2 }
  let dyn_states = FixedArray::make(dyn_count, @vk.VK_DYNAMIC_STATE_VIEWPORT)
  dyn_states[1] = @vk.VK_DYNAMIC_STATE_SCISSOR
  if has_stencil {
    dyn_states[2] = @vk.VK_DYNAMIC_STATE_STENCIL_REFERENCE
  }
  let dynamic_state = @vk.VkPipelineDynamicStateCreateInfo::new()
  dynamic_state.set_dynamicStateCount(dyn_count.reinterpret_as_uint())
  dynamic_state.set_pDynamicStates(dyn_states)

  let rasterizer = @vk.VkPipelineRasterizationStateCreateInfo::new()
  rasterizer.set_polygonMode(@vk.VK_POLYGON_MODE_FILL)
  rasterizer.set_cullMode(vk_cull(raster.cull_mode))
  rasterizer.set_frontFace(vk_front_face(raster.front_face))
  rasterizer.set_lineWidth((1.0 : Float))
  if depth_state.bias {
    rasterizer.set_depthBiasEnable((1 : UInt32))
    rasterizer.set_depthBiasConstantFactor(depth_state.bias_constant)
    rasterizer.set_depthBiasSlopeFactor(depth_state.bias_slope)
  }
  let multisample = @vk.VkPipelineMultisampleStateCreateInfo::new()
  multisample.set_rasterizationSamples(vk_samples(raster.samples))

  let depth_stencil = @vk.VkPipelineDepthStencilStateCreateInfo::new()
  depth_stencil.set_depthTestEnable(
    if depth_state.depth_test { (1 : UInt32) } else { (0 : UInt32) },
  )
  depth_stencil.set_depthWriteEnable(
    if depth_state.write { (1 : UInt32) } else { (0 : UInt32) },
  )
  depth_stencil.set_depthCompareOp(vk_compare(depth_state.compare))
  let mut stencil_ref : UInt32? = None
  match depth_state.stencil {
    Some(state) => {
      depth_stencil.set_stencilTestEnable((1 : UInt32))
      let front = vk_stencil_face(
        state.front,
        state.compare_mask,
        state.write_mask,
        state.reference,
      )
      let back = vk_stencil_face(
        state.back,
        state.compare_mask,
        state.write_mask,
        state.reference,
      )
      depth_stencil.set_front(front)
      depth_stencil.set_back(back)
      front.free()
      back.free()
      stencil_ref = Some(state.reference)
    }
    None => ()
  }

  let color_formats : FixedArray[UInt32] = if depth_state.depth_only {
    FixedArray::make(0, (0 : UInt32))
  } else if desc.color_targets.length() > 0 {
    FixedArray::makei(desc.color_targets.length(), fn(i) {
      match desc.color_targets[i].format {
        Some(f) => vk_texture_format(f)
        None => default_color_format
      }
    })
  } else {
    FixedArray::make(1, default_color_format)
  }
  let color_count = color_formats.length()
  let blend_attachments = @vk.VkPipelineColorBlendAttachmentState::array(
    color_count,
  )
  for i = 0; i < color_count; i = i + 1 {
    let target = desc.color_target(i)
    configure_blend_attachment(
      blend_attachments,
      i,
      target.effective_blend_mode(),
      target.write,
    )
    match target.blend_state {
      Some(state) => configure_blend_state(blend_attachments, i, state)
      None => ()
    }
  }
  let color_blend = @vk.VkPipelineColorBlendStateCreateInfo::new()
  color_blend.set_attachmentCount(color_count.reinterpret_as_uint())
  color_blend.set_pAttachments(blend_attachments)

  let u_bindings = resolve_slot_bindings(
    desc.uniform_slots,
    desc.uniform_bindings,
    0,
  )
  let t_bindings = resolve_slot_bindings(
    desc.texture_slots,
    desc.texture_bindings,
    desc.uniform_slots,
  )
  let s_bindings = resolve_slot_bindings(
    desc.storage_slots,
    desc.storage_bindings,
    desc.uniform_slots + desc.texture_slots,
  )
  let si_bindings = resolve_slot_bindings(
    desc.storage_image_slots,
    desc.storage_image_bindings,
    desc.uniform_slots + desc.texture_slots + desc.storage_slots,
  )
  let a_bindings = resolve_slot_bindings(
    desc.accel_slots,
    desc.accel_bindings,
    desc.uniform_slots +
    desc.texture_slots +
    desc.storage_slots +
    desc.storage_image_slots,
  )
  let (set_layout, pools, frame_sets) = match create_descriptor_layout(
    d,
    u_bindings,
    t_bindings,
    s_bindings,
    si_bindings,
    a_bindings,
    stage_flags,
  ) {
    Some(triple) => triple
    None => {
      stages.free()
      attributes.free()
      vertex_bindings.free()
      vertex_input.free()
      input_assembly.free()
      viewport_state.free()
      dynamic_state.free()
      rasterizer.free()
      multisample.free()
      depth_stencil.free()
      blend_attachments.free()
      color_blend.free()
      (d.dfn.vkDestroyShaderModule)(d.dev, vert_module, na)
      if has_frag {
        (d.dfn.vkDestroyShaderModule)(d.dev, frag_module, na)
      }
      return 0
    }
  }
  let total_slots = desc.uniform_slots +
    desc.texture_slots +
    desc.storage_slots +
    desc.storage_image_slots +
    desc.accel_slots
  let layout_ci = @vk.VkPipelineLayoutCreateInfo::new()
  if total_slots > 0 {
    layout_ci.set_setLayoutCount((1 : UInt32))
    layout_ci.set_pSetLayouts(FixedArray::make(1, set_layout))
  }
  let push_range = @vk.VkPushConstantRange::new()
  if desc.push_constant_size > 0 {
    push_range.set_stageFlags(stage_flags)
    push_range.set_size(desc.push_constant_size.reinterpret_as_uint())
    layout_ci.set_pushConstantRangeCount((1 : UInt32))
    layout_ci.set_pPushConstantRanges(push_range)
  }
  let layout_out = FixedArray::make(1, @vk.VkPipelineLayout::null())
  let lr = (d.dfn.vkCreatePipelineLayout)(d.dev, layout_ci, na, layout_out)
  layout_ci.free()
  push_range.free()
  if lr != 0 {
    set_error("vkCreatePipelineLayout failed with code \{lr}")
    stages.free()
    attributes.free()
    vertex_bindings.free()
    vertex_input.free()
    input_assembly.free()
    viewport_state.free()
    dynamic_state.free()
    rasterizer.free()
    multisample.free()
    depth_stencil.free()
    blend_attachments.free()
    color_blend.free()
    for pool in pools {
      (d.dfn.vkDestroyDescriptorPool)(d.dev, pool, na)
    }
    (d.dfn.vkDestroyDescriptorSetLayout)(d.dev, set_layout, na)
    (d.dfn.vkDestroyShaderModule)(d.dev, vert_module, na)
    if has_frag {
      (d.dfn.vkDestroyShaderModule)(d.dev, frag_module, na)
    }
    return 0
  }

  let rendering_ci = @vk.VkPipelineRenderingCreateInfo::new()
  rendering_ci.set_colorAttachmentCount(color_count.reinterpret_as_uint())
  if color_count > 0 {
    rendering_ci.set_pColorAttachmentFormats(color_formats)
  }
  match depth_state.format {
    Some(format) => {
      let vk_depth = vk_texture_format(format)
      rendering_ci.set_depthAttachmentFormat(vk_depth)
      if format == @types.TextureFormat::Depth24Stencil8 {
        rendering_ci.set_stencilAttachmentFormat(vk_depth)
      }
    }
    None =>
      if depth_state.depth_test || depth_state.write {
        rendering_ci.set_depthAttachmentFormat(@vk.VK_FORMAT_D32_SFLOAT)
      }
  }
  let pipeline_ci = @vk.VkGraphicsPipelineCreateInfo::new()
  pipeline_ci.set_pNext(rendering_ci.as_ptr())
  pipeline_ci.set_stageCount(stage_count.reinterpret_as_uint())
  pipeline_ci.set_pStages(stages)
  pipeline_ci.set_pVertexInputState(vertex_input)
  pipeline_ci.set_pInputAssemblyState(input_assembly)
  pipeline_ci.set_pViewportState(viewport_state)
  pipeline_ci.set_pRasterizationState(rasterizer)
  pipeline_ci.set_pMultisampleState(multisample)
  pipeline_ci.set_pDepthStencilState(depth_stencil)
  pipeline_ci.set_pColorBlendState(color_blend)
  pipeline_ci.set_pDynamicState(dynamic_state)
  pipeline_ci.set_layout(layout_out[0])
  let pipeline_out = FixedArray::make(1, @vk.VkPipeline::null())
  let pr = (d.dfn.vkCreateGraphicsPipelines)(
    d.dev,
    d.pipeline_cache,
    (1 : UInt32),
    pipeline_ci,
    na,
    pipeline_out,
  )
  rendering_ci.free()
  pipeline_ci.free()
  stages.free()
  attributes.free()
  vertex_bindings.free()
  vertex_input.free()
  input_assembly.free()
  viewport_state.free()
  dynamic_state.free()
  rasterizer.free()
  multisample.free()
  depth_stencil.free()
  blend_attachments.free()
  color_blend.free()
  if pr != 0 {
    set_error("vkCreateGraphicsPipelines failed with code \{pr}")
    (d.dfn.vkDestroyPipelineLayout)(d.dev, layout_out[0], na)
    for pool in pools {
      (d.dfn.vkDestroyDescriptorPool)(d.dev, pool, na)
    }
    (d.dfn.vkDestroyDescriptorSetLayout)(d.dev, set_layout, na)
    (d.dfn.vkDestroyShaderModule)(d.dev, vert_module, na)
    if has_frag {
      (d.dfn.vkDestroyShaderModule)(d.dev, frag_module, na)
    }
    return 0
  }
  store_pipeline({
    d,
    pipeline: pipeline_out[0],
    layout: layout_out[0],
    set_layout,
    pools,
    vert_module,
    frag_module,
    stage_flags,
    stencil_ref,
    compute: false,
    frame_sets,
    set_cursor: FixedArray::make(MAX_FRAMES, 0),
    slot_dirty: FixedArray::make(MAX_FRAMES, true),
    last_gen: FixedArray::make(MAX_FRAMES, (0 : UInt64)),
    uniform_slots: desc.uniform_slots,
    texture_slots: desc.texture_slots,
    storage_slots: desc.storage_slots,
    storage_image_slots: desc.storage_image_slots,
    accel_slots: desc.accel_slots,
    uniform_bindings: u_bindings,
    texture_bindings: t_bindings,
    storage_bindings: s_bindings,
    storage_image_bindings: si_bindings,
    cur_uniforms: FixedArray::make(desc.uniform_slots, None),
    cur_textures: FixedArray::make(desc.texture_slots, None),
    cur_storage: FixedArray::make(desc.storage_slots, None),
    cur_storage_images: FixedArray::make(desc.storage_image_slots, None),
  })
}

// ---------------------------------------------------------------- compute

fn create_compute_pipeline(
  d : VkDeviceState,
  spv : FixedArray[UInt32],
  u_bindings : FixedArray[Int],
  t_bindings : FixedArray[Int],
  s_bindings : FixedArray[Int],
  si_bindings : FixedArray[Int],
  a_bindings : FixedArray[Int],
  push_constant_size : Int,
) -> UInt64 {
  let na = @vk.VkAllocationCallbacks::null()
  if spv.length() == 0 {
    set_error("compute pipeline requires a non-empty SPIR-V shader")
    return 0
  }
  let shader_module = match create_shader_module(d, spv) {
    Some(m) => m
    None => return 0
  }
  let stage = @vk.VkPipelineShaderStageCreateInfo::new()
  stage.set_stage(@vk.VK_SHADER_STAGE_COMPUTE_BIT)
  stage.set_module(shader_module)
  stage.set_pName(@vk.cstr("main"))
  let (set_layout, pools, frame_sets) = match create_descriptor_layout(
    d,
    u_bindings,
    t_bindings,
    s_bindings,
    si_bindings,
    a_bindings,
    @vk.VK_SHADER_STAGE_COMPUTE_BIT,
  ) {
    Some(triple) => triple
    None => {
      stage.free()
      (d.dfn.vkDestroyShaderModule)(d.dev, shader_module, na)
      return 0
    }
  }
  let total_slots = u_bindings.length() +
    t_bindings.length() +
    s_bindings.length() +
    si_bindings.length() +
    a_bindings.length()
  let layout_ci = @vk.VkPipelineLayoutCreateInfo::new()
  if total_slots > 0 {
    layout_ci.set_setLayoutCount((1 : UInt32))
    layout_ci.set_pSetLayouts(FixedArray::make(1, set_layout))
  }
  let push_range = @vk.VkPushConstantRange::new()
  if push_constant_size > 0 {
    push_range.set_stageFlags(@vk.VK_SHADER_STAGE_COMPUTE_BIT)
    push_range.set_size(push_constant_size.reinterpret_as_uint())
    layout_ci.set_pushConstantRangeCount((1 : UInt32))
    layout_ci.set_pPushConstantRanges(push_range)
  }
  let layout_out = FixedArray::make(1, @vk.VkPipelineLayout::null())
  let lr = (d.dfn.vkCreatePipelineLayout)(d.dev, layout_ci, na, layout_out)
  layout_ci.free()
  push_range.free()
  if lr != 0 {
    set_error("compute: vkCreatePipelineLayout failed with code \{lr}")
    stage.free()
    for pool in pools {
      (d.dfn.vkDestroyDescriptorPool)(d.dev, pool, na)
    }
    (d.dfn.vkDestroyDescriptorSetLayout)(d.dev, set_layout, na)
    (d.dfn.vkDestroyShaderModule)(d.dev, shader_module, na)
    return 0
  }
  let pipeline_ci = @vk.VkComputePipelineCreateInfo::new()
  pipeline_ci.set_stage(stage)
  pipeline_ci.set_layout(layout_out[0])
  let pipeline_out = FixedArray::make(1, @vk.VkPipeline::null())
  let pr = (d.dfn.vkCreateComputePipelines)(
    d.dev,
    d.pipeline_cache,
    (1 : UInt32),
    pipeline_ci,
    na,
    pipeline_out,
  )
  stage.free()
  pipeline_ci.free()
  if pr != 0 {
    set_error("vkCreateComputePipelines failed with code \{pr}")
    (d.dfn.vkDestroyPipelineLayout)(d.dev, layout_out[0], na)
    for pool in pools {
      (d.dfn.vkDestroyDescriptorPool)(d.dev, pool, na)
    }
    (d.dfn.vkDestroyDescriptorSetLayout)(d.dev, set_layout, na)
    (d.dfn.vkDestroyShaderModule)(d.dev, shader_module, na)
    return 0
  }
  store_pipeline({
    d,
    pipeline: pipeline_out[0],
    layout: layout_out[0],
    set_layout,
    pools,
    vert_module: shader_module,
    frag_module: @vk.VkShaderModule::null(),
    stage_flags: @vk.VK_SHADER_STAGE_COMPUTE_BIT,
    stencil_ref: None,
    compute: true,
    frame_sets,
    set_cursor: FixedArray::make(MAX_FRAMES, 0),
    slot_dirty: FixedArray::make(MAX_FRAMES, true),
    last_gen: FixedArray::make(MAX_FRAMES, (0 : UInt64)),
    uniform_slots: u_bindings.length(),
    texture_slots: 0,
    storage_slots: s_bindings.length(),
    storage_image_slots: si_bindings.length(),
    accel_slots: a_bindings.length(),
    uniform_bindings: u_bindings,
    texture_bindings: FixedArray::make(0, 0),
    storage_bindings: s_bindings,
    storage_image_bindings: si_bindings,
    cur_uniforms: FixedArray::make(u_bindings.length(), None),
    cur_textures: FixedArray::make(0, None),
    cur_storage: FixedArray::make(s_bindings.length(), None),
    cur_storage_images: FixedArray::make(si_bindings.length(), None),
  })
}

fn destroy_pipeline(state : VkPipelineState, id : UInt64) -> Unit {
  let na = @vk.VkAllocationCallbacks::null()
  let d = state.d
  let _ = (d.dfn.vkDeviceWaitIdle)(d.dev)
  (d.dfn.vkDestroyPipeline)(d.dev, state.pipeline, na)
  (d.dfn.vkDestroyPipelineLayout)(d.dev, state.layout, na)
  for pool in state.pools {
    (d.dfn.vkDestroyDescriptorPool)(d.dev, pool, na)
  }
  (d.dfn.vkDestroyDescriptorSetLayout)(d.dev, state.set_layout, na)
  if state.vert_module.as_ptr() != (0 : UInt64) {
    (d.dfn.vkDestroyShaderModule)(d.dev, state.vert_module, na)
  }
  if state.frag_module.as_ptr() != (0 : UInt64) {
    (d.dfn.vkDestroyShaderModule)(d.dev, state.frag_module, na)
  }
  g_pipelines.val[id.to_int() - 1] = None
}

// ---------------------------------------------------------------- ABI

pub fn backend_device_create_graphics_pipeline(
  dev : UInt64,
  desc : @types.PipelineDesc,
) -> UInt64 {
  match peek_native(dev) {
    Some(Vulkan(d)) => create_graphics_pipeline(d, desc, @vk.VK_FORMAT_R8G8B8A8_UNORM)
    Some(Wgpu(state)) => create_wgpu_pipeline(state, desc)
    None => {
      set_error("create_graphics_pipeline: unknown device id")
      (0 : UInt64)
    }
  }
}

pub fn backend_device_create_mesh_pipeline(
  dev : UInt64,
  _desc : @types.MeshPipelineDesc,
) -> UInt64 {
  match peek_vulkan(dev) {
    Some(d) =>
      if !d.caps.supports_mesh_shader {
        set_error(
          "mesh pipelines need VK_EXT_mesh_shader, which this device does not enable yet",
        )
        (0 : UInt64)
      } else {
        set_error("mesh pipeline creation is not implemented yet")
        (0 : UInt64)
      }
    None => {
      set_error("create_mesh_pipeline: unknown device id")
      (0 : UInt64)
    }
  }
}

pub fn backend_device_create_compute_pipeline(
  dev : UInt64,
  spv : FixedArray[UInt32],
  uniform_slots : Int32,
  storage_slots : Int32,
  storage_image_slots : Int32,
  accel_slots : Int32,
  push_constant_size : Int32,
) -> UInt64 {
  match peek_native(dev) {
    Some(Wgpu(_)) => {
      // The legacy backend had no compute path either; saying so beats returning
      // a zero handle that fails later during bind.
      set_error("compute pipelines are not implemented on the WebGPU backend yet")
      (0 : UInt64)
    }
    Some(Vulkan(d)) => {
      // The ABI carries slot counts, so bindings are contiguous from zero:
      // uniforms, then storage buffers, then storage images, then accel structs.
      let u_bindings = resolve_slot_bindings(uniform_slots, [], 0)
      let s_bindings = resolve_slot_bindings(
        storage_slots,
        [],
        uniform_slots,
      )
      let si_bindings = resolve_slot_bindings(
        storage_image_slots,
        [],
        uniform_slots + storage_slots,
      )
      let a_bindings = resolve_slot_bindings(
        accel_slots,
        [],
        uniform_slots + storage_slots + storage_image_slots,
      )
      create_compute_pipeline(
        d,
        spv,
        u_bindings,
        FixedArray::make(0, 0),
        s_bindings,
        si_bindings,
        a_bindings,
        push_constant_size,
      )
    }
    None => {
      set_error("create_compute_pipeline: unknown device id")
      (0 : UInt64)
    }
  }
}

pub fn backend_device_create_compute_pipeline_auto(
  dev : UInt64,
  spv : FixedArray[UInt32],
) -> UInt64 {
  backend_device_create_compute_pipeline(dev, spv, 0, 0, 0, 0, 0)
}

pub fn backend_pipeline_destroy(id : UInt64) -> Unit {
  match peek_native_pipeline(id) {
    Some(Vk(state)) => destroy_pipeline(state, id)
    Some(Wgpu(state)) => {
      destroy_wgpu_pipeline(state)
      g_pipelines.val[id.to_int() - 1] = None
    }
    None => set_error("pipeline destroy: unknown pipeline id")
  }
}

pub fn backend_device_pipeline_cache_data(dev : UInt64) -> Bytes {
  match peek_vulkan(dev) {
    None => b""
    Some(d) => {
      if d.pipeline_cache.as_ptr() == (0 : UInt64) {
        return b""
      }
      let size = FixedArray::make(1, (0 : UInt64))
      let r0 = (d.dfn.vkGetPipelineCacheData)(
        d.dev,
        d.pipeline_cache,
        size,
        (0 : UInt64),
      )
      if r0 != 0 || size[0] == (0 : UInt64) {
        return b""
      }
      let out = FixedArray::make(size[0].to_int(), (0 : Byte))
      let r1 = (d.dfn.vkGetPipelineCacheData)(
        d.dev,
        d.pipeline_cache,
        size,
        @vk.byte_ptr(out),
      )
      if r1 != 0 {
        return b""
      }
      Bytes::from_array(out[:])
    }
  }
}

pub fn backend_swapchain_create_pipeline_desc(
  id : UInt64,
  desc : @types.PipelineDesc,
) -> UInt64 {
  match peek_vk_swap(id) {
    Some(s) => create_graphics_pipeline(s.d, desc, s.format)
    None => {
      set_error("swapchain create_pipeline_desc: unknown swapchain id")
      (0 : UInt64)
    }
  }
}

pub fn backend_swapchain_create_pipeline(
  id : UInt64,
  vert : FixedArray[UInt32],
  frag : FixedArray[UInt32],
  uniform_slots : Int32,
) -> UInt64 {
  match peek_vk_swap(id) {
    Some(s) => create_graphics_pipeline(
      s.d,
      @types.PipelineDesc::new(vert, frag, uniform_slots~),
      s.format,
    )
    None => {
      set_error("swapchain create_pipeline: unknown swapchain id")
      (0 : UInt64)
    }
  }
}

pub fn backend_swapchain_create_mesh_pipeline(
  id : UInt64,
  _desc : @types.MeshPipelineDesc,
) -> UInt64 {
  match peek_vk_swap(id) {
    Some(_) => {
      set_error("mesh pipelines are not implemented yet")
      (0 : UInt64)
    }
    None => {
      set_error("swapchain create_mesh_pipeline: unknown swapchain id")
      (0 : UInt64)
    }
  }
}
