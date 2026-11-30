// Vulkan samplers: the descriptor translation and vkCreateSampler.

priv struct VkSamplerState {
  d : VkDeviceState
  sampler : @vk.VkSampler
}

// Textures follow the same kind-carrying table as devices, swapchains and
// buffers.
priv enum NativeTexture {
  Vk(VkTextureState)
  Wgpu(WgpuTextureState)
}

let g_textures : Ref[Array[NativeTexture?]] = Ref([])
priv enum NativeSampler {
  Vk(VkSamplerState)
  Wgpu(WgpuSamplerState)
}

let g_samplers : Ref[Array[NativeSampler?]] = Ref([])



fn vk_filter(filter : @types.Filter) -> UInt32 {
  match filter {
    @types.Filter::Nearest => @vk.VK_FILTER_NEAREST
    @types.Filter::Linear => @vk.VK_FILTER_LINEAR
  }
}

fn vk_address(mode : @types.AddressMode) -> UInt32 {
  match mode {
    @types.AddressMode::Repeat => @vk.VK_SAMPLER_ADDRESS_MODE_REPEAT
    @types.AddressMode::ClampToEdge => @vk.VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE
    @types.AddressMode::ClampToBorder =>
      @vk.VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_BORDER
  }
}

fn vk_border(color : @types.BorderColor) -> UInt32 {
  match color {
    @types.BorderColor::TransparentBlack =>
      @vk.VK_BORDER_COLOR_FLOAT_TRANSPARENT_BLACK
    @types.BorderColor::OpaqueBlack =>
      @vk.VK_BORDER_COLOR_FLOAT_OPAQUE_BLACK
    @types.BorderColor::OpaqueWhite =>
      @vk.VK_BORDER_COLOR_FLOAT_OPAQUE_WHITE
  }
}

fn vk_compare(op : @types.CompareOp) -> UInt32 {
  match op {
    @types.CompareOp::Never => @vk.VK_COMPARE_OP_NEVER
    @types.CompareOp::Less => @vk.VK_COMPARE_OP_LESS
    @types.CompareOp::Equal => @vk.VK_COMPARE_OP_EQUAL
    @types.CompareOp::LessEqual => @vk.VK_COMPARE_OP_LESS_OR_EQUAL
    @types.CompareOp::Greater => @vk.VK_COMPARE_OP_GREATER
    @types.CompareOp::NotEqual => @vk.VK_COMPARE_OP_NOT_EQUAL
    @types.CompareOp::GreaterEqual => @vk.VK_COMPARE_OP_GREATER_OR_EQUAL
    @types.CompareOp::Always => @vk.VK_COMPARE_OP_ALWAYS
  }
}

fn create_sampler(d : VkDeviceState, desc : @types.SamplerDesc) -> UInt64 {
  let ci = @vk.VkSamplerCreateInfo::new()
  ci.set_magFilter(vk_filter(desc.mag))
  ci.set_minFilter(vk_filter(desc.min))
  ci.set_addressModeU(vk_address(desc.address))
  ci.set_addressModeV(vk_address(desc.address))
  ci.set_addressModeW(vk_address(desc.address))
  ci.set_borderColor(vk_border(desc.border_color))
  if desc.anisotropy > (1.0 : Float) && d.caps.supports_anisotropy {
    let clamped = if desc.anisotropy > d.caps.max_sampler_anisotropy {
      d.caps.max_sampler_anisotropy
    } else {
      desc.anisotropy
    }
    ci.set_anisotropyEnable((1 : UInt32))
    ci.set_maxAnisotropy(clamped)
  } else {
    ci.set_anisotropyEnable((0 : UInt32))
    ci.set_maxAnisotropy((1.0 : Float))
  }
  ci.set_mipmapMode(
    match desc.mipmap {
      @types.Filter::Nearest => @vk.VK_SAMPLER_MIPMAP_MODE_NEAREST
      @types.Filter::Linear => @vk.VK_SAMPLER_MIPMAP_MODE_LINEAR
    },
  )
  match desc.compare_op {
    Some(op) => {
      ci.set_compareEnable((1 : UInt32))
      ci.set_compareOp(vk_compare(op))
    }
    None => ci.set_compareEnable((0 : UInt32))
  }
  ci.set_mipLodBias(desc.mip_lod_bias)
  ci.set_minLod(desc.min_lod)
  ci.set_maxLod(desc.max_lod)
  let out = FixedArray::make(1, @vk.VkSampler::null())
  let r = (d.dfn.vkCreateSampler)(
    d.dev,
    ci,
    @vk.VkAllocationCallbacks::null(),
    out,
  )
  ci.free()
  if r != 0 {
    set_error("vkCreateSampler failed with code \{r}")
    return 0
  }
  store_sampler({ d, sampler: out[0] })
}

