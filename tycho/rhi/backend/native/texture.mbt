// Vulkan backend — texture / sampler batch.
//
// Textures own an `@vk.VkImage` carved from the shared sub-allocator plus a
// default image view (and a cube/array aware view type). Uploads stage through
// host-visible sub-allocator buffers and one-shot commands, mirroring the
// buffer batch, so the backend never needs an app-managed staging buffer.
//
// Mip generation is a blit chain that only `create_texture_mipmapped` (and
// `TextureDesc::mip_levels == 0`) triggers; `create_texture_desc` with pixels and
// more than one level is rejected explicitly, matching the legacy semantics.

priv struct VkTextureState {
  d : VkDeviceState
  image : @vk.VkImage
  alloc : MemAlloc
  view : @vk.VkImageView
  format : @types.TextureFormat
  samples : @types.SampleCount
  width : Int
  height : Int
  mip_levels : Int
  layers : Int
  aspect : UInt32
  mut layout : UInt32
}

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

fn store_texture(state : VkTextureState) -> UInt64 {
  g_textures.val.push(Some(NativeTexture::Vk(state)))
  g_textures.val.length().to_uint64()
}

fn store_wgpu_texture(state : WgpuTextureState) -> UInt64 {
  g_textures.val.push(Some(NativeTexture::Wgpu(state)))
  g_textures.val.length().to_uint64()
}

fn peek_native_texture(id : UInt64) -> NativeTexture? {
  let index = id.to_int() - 1
  if index < 0 || index >= g_textures.val.length() {
    None
  } else {
    g_textures.val[index]
  }
}

fn peek_vk_texture(id : UInt64) -> VkTextureState? {
  match peek_native_texture(id) {
    Some(Vk(state)) => Some(state)
    Some(Wgpu(_)) => {
      set_error(
        "texture \{id} belongs to a webgpu device: this entry point is Vulkan-only so far",
      )
      None
    }
    None => None
  }
}

fn store_sampler(state : VkSamplerState) -> UInt64 {
  g_samplers.val.push(Some(NativeSampler::Vk(state)))
  g_samplers.val.length().to_uint64()
}

fn store_wgpu_sampler(state : WgpuSamplerState) -> UInt64 {
  g_samplers.val.push(Some(NativeSampler::Wgpu(state)))
  g_samplers.val.length().to_uint64()
}

fn peek_native_sampler(id : UInt64) -> NativeSampler? {
  let index = id.to_int() - 1
  if index < 0 || index >= g_samplers.val.length() {
    None
  } else {
    g_samplers.val[index]
  }
}

fn peek_vk_sampler(id : UInt64) -> VkSamplerState? {
  match peek_native_sampler(id) {
    Some(Vk(state)) => Some(state)
    Some(Wgpu(_)) => {
      set_error(
        "sampler \{id} belongs to a webgpu device: this entry point is Vulkan-only so far",
      )
      None
    }
    None => None
  }
}

// ---------------------------------------------------------------- formats

fn vk_texture_format(format : @types.TextureFormat) -> UInt32 {
  match format {
    @types.TextureFormat::RGBA8 => @vk.VK_FORMAT_R8G8B8A8_UNORM
    @types.TextureFormat::BGRA8 => @vk.VK_FORMAT_B8G8R8A8_UNORM
    @types.TextureFormat::RGBA8Srgb => @vk.VK_FORMAT_R8G8B8A8_SRGB
    @types.TextureFormat::BGRA8Srgb => @vk.VK_FORMAT_B8G8R8A8_SRGB
    @types.TextureFormat::RGBA16F => @vk.VK_FORMAT_R16G16B16A16_SFLOAT
    @types.TextureFormat::RG16F => @vk.VK_FORMAT_R16G16_SFLOAT
    @types.TextureFormat::R8 => @vk.VK_FORMAT_R8_UNORM
    @types.TextureFormat::RGBA32F => @vk.VK_FORMAT_R32G32B32A32_SFLOAT
    @types.TextureFormat::Depth32F => @vk.VK_FORMAT_D32_SFLOAT
    @types.TextureFormat::Depth24Stencil8 => @vk.VK_FORMAT_D24_UNORM_S8_UINT
  }
}

fn format_bytes(format : @types.TextureFormat) -> Int {
  match format {
    @types.TextureFormat::RGBA8 | @types.TextureFormat::BGRA8 |
    @types.TextureFormat::RGBA8Srgb |
    @types.TextureFormat::BGRA8Srgb => 4
    @types.TextureFormat::RGBA16F => 8
    @types.TextureFormat::RG16F => 4
    @types.TextureFormat::R8 => 1
    @types.TextureFormat::RGBA32F => 16
    @types.TextureFormat::Depth32F => 4
    @types.TextureFormat::Depth24Stencil8 => 4
  }
}

fn is_depth_format(format : @types.TextureFormat) -> Bool {
  format == @types.TextureFormat::Depth32F ||
  format == @types.TextureFormat::Depth24Stencil8
}

fn depth_aspect(format : @types.TextureFormat) -> UInt32 {
  if format == @types.TextureFormat::Depth24Stencil8 {
    @vk.VK_IMAGE_ASPECT_DEPTH_BIT | @vk.VK_IMAGE_ASPECT_STENCIL_BIT
  } else {
    @vk.VK_IMAGE_ASPECT_DEPTH_BIT
  }
}

fn vk_samples(samples : @types.SampleCount) -> UInt32 {
  match samples {
    @types.SampleCount::X1 => @vk.VK_SAMPLE_COUNT_1_BIT
    @types.SampleCount::X4 => @vk.VK_SAMPLE_COUNT_4_BIT
  }
}

fn vk_image_usage(usage : @types.TextureUsage, depth : Bool) -> UInt32 {
  let mut flags = (0 : UInt32)
  if usage.contains(@types.TextureUsage::sampled()) {
    flags = flags | @vk.VK_IMAGE_USAGE_SAMPLED_BIT
  }
  if usage.contains(@types.TextureUsage::storage()) {
    flags = flags | @vk.VK_IMAGE_USAGE_STORAGE_BIT
  }
  if usage.contains(@types.TextureUsage::render_attachment()) {
    flags = flags | (if depth {
      @vk.VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT
    } else {
      @vk.VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT
    })
  }
  if usage.contains(@types.TextureUsage::copy_src()) {
    flags = flags | @vk.VK_IMAGE_USAGE_TRANSFER_SRC_BIT
  }
  if usage.contains(@types.TextureUsage::copy_dst()) {
    flags = flags | @vk.VK_IMAGE_USAGE_TRANSFER_DST_BIT
  }
  flags
}

fn mip_count_for(width : Int, height : Int) -> Int {
  let longest = if width > height { width } else { height }
  let mut levels = 1
  let mut remaining = longest
  while remaining > 1 {
    remaining = remaining / 2
    levels = levels + 1
  }
  levels
}

// ---------------------------------------------------------------- image

fn image_barrier_mips(
  d : VkDeviceState,
  cmd : @vk.VkCommandBuffer,
  image : @vk.VkImage,
  aspect : UInt32,
  base_mip : Int,
  mip_count : Int,
  src_stage : UInt64,
  src_access : UInt64,
  dst_stage : UInt64,
  dst_access : UInt64,
  old_layout : UInt32,
  new_layout : UInt32,
  layer_count : Int,
) -> Unit {
  let range = @vk.VkImageSubresourceRange::new()
  range.set_aspectMask(aspect)
  range.set_baseMipLevel(base_mip.reinterpret_as_uint())
  range.set_levelCount(mip_count.reinterpret_as_uint())
  range.set_layerCount(layer_count.reinterpret_as_uint())
  let barrier = @vk.VkImageMemoryBarrier2::new()
  barrier.set_srcStageMask(src_stage)
  barrier.set_srcAccessMask(src_access)
  barrier.set_dstStageMask(dst_stage)
  barrier.set_dstAccessMask(dst_access)
  barrier.set_oldLayout(old_layout)
  barrier.set_newLayout(new_layout)
  barrier.set_srcQueueFamilyIndex((0xFFFFFFFF : UInt32))
  barrier.set_dstQueueFamilyIndex((0xFFFFFFFF : UInt32))
  barrier.set_image(image)
  barrier.set_subresourceRange(range)
  let dep = @vk.VkDependencyInfo::new()
  dep.set_imageMemoryBarrierCount((1 : UInt32))
  dep.set_pImageMemoryBarriers(barrier)
  (d.dfn.vkCmdPipelineBarrier2)(cmd, dep)
  dep.free()
  barrier.free()
  range.free()
}

fn create_image(
  d : VkDeviceState,
  width : Int,
  height : Int,
  vk_format : UInt32,
  usage : UInt32,
  samples : @types.SampleCount,
  mip_levels : Int,
  layers : Int,
  flags : UInt32,
) -> (@vk.VkImage, MemAlloc)? {
  let na = @vk.VkAllocationCallbacks::null()
  let extent = @vk.VkExtent3D::new()
  extent.set_width(width.reinterpret_as_uint())
  extent.set_height(height.reinterpret_as_uint())
  extent.set_depth((1 : UInt32))
  let ici = @vk.VkImageCreateInfo::new()
  ici.set_flags(flags)
  ici.set_imageType(@vk.VK_IMAGE_TYPE_2D)
  ici.set_format(vk_format)
  ici.set_extent(extent)
  ici.set_mipLevels(mip_levels.reinterpret_as_uint())
  ici.set_arrayLayers(layers.reinterpret_as_uint())
  ici.set_samples(vk_samples(samples))
  ici.set_tiling(@vk.VK_IMAGE_TILING_OPTIMAL)
  ici.set_usage(usage)
  ici.set_sharingMode(@vk.VK_SHARING_MODE_EXCLUSIVE)
  ici.set_initialLayout(@vk.VK_IMAGE_LAYOUT_UNDEFINED)
  let img_out = FixedArray::make(1, @vk.VkImage::null())
  let ir = (d.dfn.vkCreateImage)(d.dev, ici, na, img_out)
  extent.free()
  ici.free()
  if ir != 0 {
    set_error("vkCreateImage failed with code \{ir}")
    return None
  }
  let image = img_out[0]
  let req = @vk.VkMemoryRequirements::new()
  (d.dfn.vkGetImageMemoryRequirements)(d.dev, image, req)
  let alloc = match d.alloc.alloc(
    req,
    @vk.VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT,
    false,
    true,
  ) {
    Some(a) => a
    None => {
      req.free()
      (d.dfn.vkDestroyImage)(d.dev, image, na)
      return None
    }
  }
  req.free()
  let bind = (d.dfn.vkBindImageMemory)(d.dev, image, alloc.memory, alloc.offset)
  if bind != 0 {
    set_error("vkBindImageMemory failed with code \{bind}")
    d.alloc.free(alloc)
    (d.dfn.vkDestroyImage)(d.dev, image, na)
    return None
  }
  Some((image, alloc))
}

fn create_view(
  d : VkDeviceState,
  image : @vk.VkImage,
  vk_format : UInt32,
  aspect : UInt32,
  mip_levels : Int,
  layers : Int,
  view_type : UInt32,
) -> @vk.VkImageView? {
  let na = @vk.VkAllocationCallbacks::null()
  let range = @vk.VkImageSubresourceRange::new()
  range.set_aspectMask(aspect)
  range.set_levelCount(mip_levels.reinterpret_as_uint())
  range.set_layerCount(layers.reinterpret_as_uint())
  let ivci = @vk.VkImageViewCreateInfo::new()
  ivci.set_image(image)
  ivci.set_viewType(view_type)
  ivci.set_format(vk_format)
  ivci.set_subresourceRange(range)
  let out = FixedArray::make(1, @vk.VkImageView::null())
  let vr = (d.dfn.vkCreateImageView)(d.dev, ivci, na, out)
  ivci.free()
  range.free()
  if vr != 0 {
    set_error("vkCreateImageView failed with code \{vr}")
    None
  } else {
    Some(out[0])
  }
}

// ---------------------------------------------------------------- transfers

fn upload_region(
  t : VkTextureState,
  x : Int,
  y : Int,
  width : Int,
  height : Int,
  pixels : Bytes,
  layer : Int,
  mip : Int,
) -> Bool {
  let d = t.d
  let expected = width * height * format_bytes(t.format)
  if pixels.length() < expected {
    set_error(
      "upload bytes (\{pixels.length()}) smaller than the \{width}x\{height} region (\{expected})",
    )
    return false
  }
  let staging = create_buffer_impl(
    d,
    expected,
    @types.BufferUsage::copy_src(),
    @types.MemoryLocation::CpuToGpu,
  )
  if staging == (0 : UInt64) {
    return false
  }
  match peek_vk_buffer(staging) {
    None => false
    Some(sb) => {
      @vk.memcpy_ptr(sb.alloc.mapped, @vk.bytes_ptr(pixels), expected)
      let cmd = match one_time_begin(d) {
        Some(c) => c
        None => {
          destroy_buffer(staging)
          return false
        }
      }
      let previous = t.layout
      image_barrier_mips(
        d,
        cmd,
        t.image,
        t.aspect,
        mip,
        1,
        @vk.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT,
        @vk.VK_ACCESS_2_MEMORY_WRITE_BIT,
        @vk.VK_PIPELINE_STAGE_2_ALL_TRANSFER_BIT,
        @vk.VK_ACCESS_2_TRANSFER_WRITE_BIT,
        previous,
        @vk.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
        t.layers,
      )
      let offset = @vk.VkOffset3D::new()
      offset.set_x(x)
      offset.set_y(y)
      offset.set_z(0)
      let extent = @vk.VkExtent3D::new()
      extent.set_width(width.reinterpret_as_uint())
      extent.set_height(height.reinterpret_as_uint())
      extent.set_depth((1 : UInt32))
      let sub = @vk.VkImageSubresourceLayers::new()
      sub.set_aspectMask(t.aspect)
      sub.set_mipLevel(mip.reinterpret_as_uint())
      sub.set_baseArrayLayer(layer.reinterpret_as_uint())
      sub.set_layerCount((1 : UInt32))
      let region = @vk.VkBufferImageCopy::new()
      region.set_imageSubresource(sub)
      region.set_imageOffset(offset)
      region.set_imageExtent(extent)
      (d.dfn.vkCmdCopyBufferToImage)(
        cmd,
        sb.buffer,
        t.image,
        @vk.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
        (1 : UInt32),
        region,
      )
      let restore = if previous == @vk.VK_IMAGE_LAYOUT_UNDEFINED {
        @vk.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL
      } else {
        previous
      }
      image_barrier_mips(
        d,
        cmd,
        t.image,
        t.aspect,
        mip,
        1,
        @vk.VK_PIPELINE_STAGE_2_ALL_TRANSFER_BIT,
        @vk.VK_ACCESS_2_TRANSFER_WRITE_BIT,
        @vk.VK_PIPELINE_STAGE_2_FRAGMENT_SHADER_BIT |
        @vk.VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT,
        @vk.VK_ACCESS_2_SHADER_READ_BIT,
        @vk.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
        restore,
        t.layers,
      )
      one_time_end(d, cmd)
      offset.free()
      extent.free()
      sub.free()
      region.free()
      destroy_buffer(staging)
      t.layout = restore
      true
    }
  }
}

fn blit_offsets(width : Int, height : Int) -> Bytes {
  let arr : Array[Byte] = Array::make(24, (0 : Byte))
  arr[12] = (width & 0xFF).to_byte()
  arr[13] = ((width >> 8) & 0xFF).to_byte()
  arr[14] = ((width >> 16) & 0xFF).to_byte()
  arr[15] = ((width >> 24) & 0xFF).to_byte()
  arr[16] = (height & 0xFF).to_byte()
  arr[17] = ((height >> 8) & 0xFF).to_byte()
  arr[18] = ((height >> 16) & 0xFF).to_byte()
  arr[19] = ((height >> 24) & 0xFF).to_byte()
  arr[20] = (1 : Byte)
  Bytes::from_array(arr)
}

fn generate_mips(t : VkTextureState, first_mip : Int) -> Bool {
  if t.mip_levels <= first_mip + 1 {
    // Nothing to generate beyond the uploaded level; just expose it as sampled.
    let cmd = match one_time_begin(t.d) {
      Some(c) => c
      None => return false
    }
    image_barrier_mips(
      t.d,
      cmd,
      t.image,
      t.aspect,
      first_mip,
      1,
      @vk.VK_PIPELINE_STAGE_2_ALL_TRANSFER_BIT,
      @vk.VK_ACCESS_2_TRANSFER_WRITE_BIT,
      @vk.VK_PIPELINE_STAGE_2_FRAGMENT_SHADER_BIT |
      @vk.VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT,
      @vk.VK_ACCESS_2_SHADER_READ_BIT,
      @vk.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
      @vk.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
      t.layers,
    )
    one_time_end(t.d, cmd)
    t.layout = @vk.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL
    return true
  }
  let d = t.d
  let cmd = match one_time_begin(d) {
    Some(c) => c
    None => return false
  }
  let src_sub = @vk.VkImageSubresourceLayers::new()
  src_sub.set_aspectMask(t.aspect)
  src_sub.set_layerCount((1 : UInt32))
  let dst_sub = @vk.VkImageSubresourceLayers::new()
  dst_sub.set_aspectMask(t.aspect)
  dst_sub.set_layerCount((1 : UInt32))
  let blit = @vk.VkImageBlit::new()
  let mut mip_w = if first_mip > 0 { t.width >> first_mip } else { t.width }
  let mut mip_h = if first_mip > 0 { t.height >> first_mip } else { t.height }
  if mip_w < 1 { mip_w = 1 }
  if mip_h < 1 { mip_h = 1 }
  for level = first_mip + 1; level < t.mip_levels; level = level + 1 {
    image_barrier_mips(
      d,
      cmd,
      t.image,
      t.aspect,
      level - 1,
      1,
      @vk.VK_PIPELINE_STAGE_2_ALL_TRANSFER_BIT,
      @vk.VK_ACCESS_2_TRANSFER_WRITE_BIT,
      @vk.VK_PIPELINE_STAGE_2_ALL_TRANSFER_BIT,
      @vk.VK_ACCESS_2_TRANSFER_READ_BIT,
      @vk.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
      @vk.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
      t.layers,
    )
    let next_w = if mip_w > 1 { mip_w / 2 } else { 1 }
    let next_h = if mip_h > 1 { mip_h / 2 } else { 1 }
    src_sub.set_mipLevel((level - 1).reinterpret_as_uint())
    dst_sub.set_mipLevel(level.reinterpret_as_uint())
    blit.set_srcSubresource(src_sub)
    blit.set_dstSubresource(dst_sub)
    blit.set_srcOffsets(blit_offsets(mip_w, mip_h))
    blit.set_dstOffsets(blit_offsets(next_w, next_h))
    (d.dfn.vkCmdBlitImage)(
      cmd,
      t.image,
      @vk.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
      t.image,
      @vk.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
      (1 : UInt32),
      blit,
      @vk.VK_FILTER_LINEAR,
    )
    image_barrier_mips(
      d,
      cmd,
      t.image,
      t.aspect,
      level - 1,
      1,
      @vk.VK_PIPELINE_STAGE_2_ALL_TRANSFER_BIT,
      @vk.VK_ACCESS_2_TRANSFER_READ_BIT,
      @vk.VK_PIPELINE_STAGE_2_FRAGMENT_SHADER_BIT |
      @vk.VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT,
      @vk.VK_ACCESS_2_SHADER_READ_BIT,
      @vk.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
      @vk.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
      t.layers,
    )
    mip_w = next_w
    mip_h = next_h
  }
  image_barrier_mips(
    d,
    cmd,
    t.image,
    t.aspect,
    t.mip_levels - 1,
    1,
    @vk.VK_PIPELINE_STAGE_2_ALL_TRANSFER_BIT,
    @vk.VK_ACCESS_2_TRANSFER_WRITE_BIT,
    @vk.VK_PIPELINE_STAGE_2_FRAGMENT_SHADER_BIT |
    @vk.VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT,
    @vk.VK_ACCESS_2_SHADER_READ_BIT,
    @vk.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
    @vk.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
    t.layers,
  )
  one_time_end(d, cmd)
  src_sub.free()
  dst_sub.free()
  blit.free()
  t.layout = @vk.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL
  true
}

// ---------------------------------------------------------------- creation

fn create_texture_from_desc(
  d : VkDeviceState,
  desc : @types.TextureDesc,
  data : Bytes,
) -> UInt64 {
  if desc.width <= 0 || desc.height <= 0 {
    set_error("texture dimensions must be positive")
    return 0
  }
  let depth = is_depth_format(desc.format)
  if depth && desc.usage.contains(@types.TextureUsage::storage()) {
    set_error("depth textures cannot be storage images")
    return 0
  }
  let usage = vk_image_usage(desc.usage, depth)
  if usage == (0 : UInt32) {
    set_error("texture usage must request at least one role")
    return 0
  }
  let levels = if desc.mip_levels < 1 {
    mip_count_for(desc.width, desc.height)
  } else {
    desc.mip_levels
  }
  let (layers, view_type, flags) = match desc.dimension {
    @types.TextureDimension::D2 => (1, @vk.VK_IMAGE_VIEW_TYPE_2D, (0 : UInt32))
    @types.TextureDimension::D2Array(n) =>
      (
        if n < 1 { 1 } else { n },
        @vk.VK_IMAGE_VIEW_TYPE_2D_ARRAY,
        (0 : UInt32),
      )
    @types.TextureDimension::Cube =>
      (
        6,
        @vk.VK_IMAGE_VIEW_TYPE_CUBE,
        @vk.VK_IMAGE_CREATE_CUBE_COMPATIBLE_BIT,
      )
  }
  if data.length() > 0 && levels > 1 {
    set_error("pixel upload fills mip 0 only")
    return 0
  }
  if data.length() > 0 && depth {
    set_error("cannot upload pixels to a depth texture")
    return 0
  }
  if data.length() > 0 && desc.samples != @types.SampleCount::X1 {
    set_error("cannot upload pixels to a multisampled texture")
    return 0
  }
  let aspect = if depth {
    depth_aspect(desc.format)
  } else {
    @vk.VK_IMAGE_ASPECT_COLOR_BIT
  }
  let vk_format = vk_texture_format(desc.format)
  let (image, alloc) = match create_image(
    d,
    desc.width,
    desc.height,
    vk_format,
    usage,
    desc.samples,
    levels,
    layers,
    flags,
  ) {
    Some(pair) => pair
    None => return 0
  }
  let view = match create_view(
    d,
    image,
    vk_format,
    aspect,
    levels,
    layers,
    view_type,
  ) {
    Some(v) => v
    None => {
      d.alloc.free(alloc)
      (d.dfn.vkDestroyImage)(d.dev, image, @vk.VkAllocationCallbacks::null())
      return 0
    }
  }
  let state : VkTextureState = {
    d,
    image,
    alloc,
    view,
    format: desc.format,
    samples: desc.samples,
    width: desc.width,
    height: desc.height,
    mip_levels: levels,
    layers,
    aspect,
    layout: @vk.VK_IMAGE_LAYOUT_UNDEFINED,
  }
  if data.length() > 0 {
    let expected = desc.width * desc.height * format_bytes(desc.format)
    if !upload_region(state, 0, 0, desc.width, desc.height, data, 0, 0) {
      (d.dfn.vkDestroyImageView)(d.dev, view, @vk.VkAllocationCallbacks::null())
      d.alloc.free(alloc)
      (d.dfn.vkDestroyImage)(d.dev, image, @vk.VkAllocationCallbacks::null())
      let _ = expected
      return 0
    }
  }
  store_texture(state)
}

fn create_texture_mipmapped(
  d : VkDeviceState,
  width : Int,
  height : Int,
  format : @types.TextureFormat,
  pixels : Bytes,
) -> UInt64 {
  if is_depth_format(format) {
    set_error("depth textures cannot generate mipmaps")
    return 0
  }
  let levels = mip_count_for(width, height)
  let desc = @types.TextureDesc::new(
    width,
    height,
    format,
    usage=@types.TextureUsage::sampled()
      .combine(@types.TextureUsage::copy_src())
      .combine(@types.TextureUsage::copy_dst()),
    mip_levels=levels,
  )
  let vk_format = vk_texture_format(format)
  let usage = vk_image_usage(desc.usage, false)
  let (image, alloc) = match create_image(
    d,
    width,
    height,
    vk_format,
    usage,
    @types.SampleCount::X1,
    levels,
    1,
    (0 : UInt32),
  ) {
    Some(pair) => pair
    None => return 0
  }
  let view = match create_view(
    d,
    image,
    vk_format,
    @vk.VK_IMAGE_ASPECT_COLOR_BIT,
    levels,
    1,
    @vk.VK_IMAGE_VIEW_TYPE_2D,
  ) {
    Some(v) => v
    None => {
      d.alloc.free(alloc)
      (d.dfn.vkDestroyImage)(d.dev, image, @vk.VkAllocationCallbacks::null())
      return 0
    }
  }
  let state : VkTextureState = {
    d,
    image,
    alloc,
    view,
    format,
    samples: @types.SampleCount::X1,
    width,
    height,
    mip_levels: levels,
    layers: 1,
    aspect: @vk.VK_IMAGE_ASPECT_COLOR_BIT,
    layout: @vk.VK_IMAGE_LAYOUT_UNDEFINED,
  }
  if !upload_region(state, 0, 0, width, height, pixels, 0, 0) {
    (d.dfn.vkDestroyImageView)(d.dev, view, @vk.VkAllocationCallbacks::null())
    d.alloc.free(alloc)
    (d.dfn.vkDestroyImage)(d.dev, image, @vk.VkAllocationCallbacks::null())
    return 0
  }
  if !generate_mips(state, 0) {
    (d.dfn.vkDestroyImageView)(d.dev, view, @vk.VkAllocationCallbacks::null())
    d.alloc.free(alloc)
    (d.dfn.vkDestroyImage)(d.dev, image, @vk.VkAllocationCallbacks::null())
    return 0
  }
  store_texture(state)
}

fn readback_mip(t : VkTextureState, level : Int) -> Bytes? {
  if t.samples != @types.SampleCount::X1 {
    set_error("cannot read back a multisampled texture directly")
    return None
  }
  if level < 0 || level >= t.mip_levels {
    set_error("mip level \{level} out of range (0..\{t.mip_levels - 1})")
    return None
  }
  let mut mip_w = t.width >> level
  let mut mip_h = t.height >> level
  if mip_w < 1 { mip_w = 1 }
  if mip_h < 1 { mip_h = 1 }
  let d = t.d
  let bytes = mip_w * mip_h * format_bytes(t.format)
  let staging = create_buffer_impl(
    d,
    bytes,
    @types.BufferUsage::copy_dst(),
    @types.MemoryLocation::GpuToCpu,
  )
  if staging == (0 : UInt64) {
    return None
  }
  match peek_vk_buffer(staging) {
    None => None
    Some(sb) => {
      let cmd = match one_time_begin(d) {
        Some(c) => c
        None => {
          destroy_buffer(staging)
          return None
        }
      }
      let previous = t.layout
      image_barrier_mips(
        d,
        cmd,
        t.image,
        t.aspect,
        level,
        1,
        @vk.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT,
        @vk.VK_ACCESS_2_MEMORY_WRITE_BIT,
        @vk.VK_PIPELINE_STAGE_2_ALL_TRANSFER_BIT,
        @vk.VK_ACCESS_2_TRANSFER_READ_BIT,
        previous,
        @vk.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
        t.layers,
      )
      let extent = @vk.VkExtent3D::new()
      extent.set_width(mip_w.reinterpret_as_uint())
      extent.set_height(mip_h.reinterpret_as_uint())
      extent.set_depth((1 : UInt32))
      let sub = @vk.VkImageSubresourceLayers::new()
      sub.set_aspectMask(t.aspect)
      sub.set_mipLevel(level.reinterpret_as_uint())
      sub.set_layerCount((1 : UInt32))
      let region = @vk.VkBufferImageCopy::new()
      region.set_imageSubresource(sub)
      region.set_imageExtent(extent)
      (d.dfn.vkCmdCopyImageToBuffer)(
        cmd,
        t.image,
        @vk.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
        sb.buffer,
        (1 : UInt32),
        region,
      )
      let restore = if previous == @vk.VK_IMAGE_LAYOUT_UNDEFINED {
        @vk.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL
      } else {
        previous
      }
      image_barrier_mips(
        d,
        cmd,
        t.image,
        t.aspect,
        level,
        1,
        @vk.VK_PIPELINE_STAGE_2_ALL_TRANSFER_BIT,
        @vk.VK_ACCESS_2_TRANSFER_READ_BIT,
        @vk.VK_PIPELINE_STAGE_2_FRAGMENT_SHADER_BIT |
        @vk.VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT,
        @vk.VK_ACCESS_2_SHADER_READ_BIT,
        @vk.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
        restore,
        t.layers,
      )
      one_time_end(d, cmd)
      extent.free()
      sub.free()
      region.free()
      t.layout = restore
      let out = FixedArray::make(bytes, (0 : Byte))
      if bytes > 0 {
        @vk.memcpy_ptr(@vk.byte_ptr(out), sb.alloc.mapped, bytes)
      }
      destroy_buffer(staging)
      Some(Bytes::from_array(out[:]))
    }
  }
}

// ---------------------------------------------------------------- sampler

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

// ---------------------------------------------------------------- ABI

pub fn backend_device_create_texture(
  dev : UInt64,
  width : Int32,
  height : Int32,
  pixels : Bytes,
) -> UInt64 {
  backend_device_create_texture_format(
    dev,
    width,
    height,
    @types.TextureFormat::RGBA8,
    pixels,
  )
}

pub fn backend_device_create_texture_format(
  dev : UInt64,
  width : Int32,
  height : Int32,
  format : @types.TextureFormat,
  pixels : Bytes,
) -> UInt64 {
  let desc = @types.TextureDesc::new(
    width,
    height,
    format,
    usage=@types.TextureUsage::sampled()
      .combine(@types.TextureUsage::copy_src())
      .combine(@types.TextureUsage::copy_dst()),
  )
  backend_device_create_texture_desc(dev, desc, pixels)
}

pub fn backend_device_create_texture_desc(
  dev : UInt64,
  desc : @types.TextureDesc,
  data : Bytes,
) -> UInt64 {
  match peek_native(dev) {
    Some(Vulkan(d)) => create_texture_from_desc(d, desc, data)
    Some(Wgpu(state)) => create_wgpu_texture(state, desc, data)
    None => {
      set_error("create_texture_desc: unknown device id")
      (0 : UInt64)
    }
  }
}

pub fn backend_device_create_texture_array(
  dev : UInt64,
  width : Int32,
  height : Int32,
  layers : Int32,
  format : @types.TextureFormat,
  pixels : Bytes,
) -> UInt64 {
  match peek_vulkan(dev) {
    Some(d) => {
      let desc = @types.TextureDesc::new(
        width,
        height,
        format,
        usage=@types.TextureUsage::sampled()
          .combine(@types.TextureUsage::copy_src())
          .combine(@types.TextureUsage::copy_dst()),
        dimension=@types.TextureDimension::D2Array(layers.to_int()),
      )
      create_texture_from_desc(d, desc, pixels)
    }
    None => {
      set_error("create_texture_array: unknown device id")
      (0 : UInt64)
    }
  }
}

pub fn backend_device_create_texture_mipmapped(
  dev : UInt64,
  width : Int32,
  height : Int32,
  format : @types.TextureFormat,
  pixels : Bytes,
) -> UInt64 {
  match peek_vulkan(dev) {
    Some(d) => create_texture_mipmapped(d, width, height, format, pixels)
    None => {
      set_error("create_texture_mipmapped: unknown device id")
      (0 : UInt64)
    }
  }
}

pub fn backend_texture_upload_subregion(
  id : UInt64,
  x : Int32,
  y : Int32,
  width : Int32,
  height : Int32,
  pixels : Bytes,
  layer : Int32,
  mip_level : Int32,
) -> Int32 {
  match peek_vk_texture(id) {
    None => {
      set_error("texture upload: unknown texture id")
      (-1 : Int32)
    }
    Some(t) => {
      if x < 0 || y < 0 || width <= 0 || height <= 0 {
        set_error("subregion offset/size invalid")
        return (-1 : Int32)
      }
      if layer < 0 || layer >= t.layers || mip_level < 0 || mip_level >= t.mip_levels {
        set_error("subregion layer or mip_level out of range")
        return (-1 : Int32)
      }
      if is_depth_format(t.format) {
        set_error("cannot upload pixels to a depth texture")
        return (-1 : Int32)
      }
      if upload_region(t, x, y, width, height, pixels, layer, mip_level) {
        0
      } else {
        (-1 : Int32)
      }
    }
  }
}

pub fn backend_texture_readback(id : UInt64, out : FixedArray[FixedArray[Byte]]) -> Int32 {
  backend_texture_readback_mip(id, 0, out)
}

pub fn backend_texture_readback_mip(
  id : UInt64,
  level : Int32,
  out : FixedArray[FixedArray[Byte]],
) -> Int32 {
  match peek_native_texture(id) {
    Some(Wgpu(t)) => {
      // Only level 0 exists on the WebGPU path; anything else is a caller bug.
      if level != (0 : Int32) {
        set_error("the WebGPU backend has no mip levels to read back")
        return (-1 : Int32)
      }
      let bytes = readback_wgpu_texture(t)
      if bytes.length() == 0 {
        return (-1 : Int32)
      }
      if out.length() > 0 {
        out[0] = bytes
      }
      (0 : Int32)
    }
    None => {
      set_error("texture readback: unknown texture id")
      (-1 : Int32)
    }
    Some(Vk(t)) =>
      match readback_mip(t, level) {
        Some(bytes) => {
          if out.length() > 0 {
            out[0] = FixedArray::makei(bytes.length(), fn(i) { bytes[i] })
          }
          (0 : Int32)
        }
        None => (-1 : Int32)
      }
  }
}

pub fn backend_texture_width(id : UInt64) -> Int32 {
  match peek_native_texture(id) {
    Some(Vk(t)) => t.width
    Some(Wgpu(t)) => t.width
    None => (0 : Int32)
  }
}

pub fn backend_texture_height(id : UInt64) -> Int32 {
  match peek_native_texture(id) {
    Some(Vk(t)) => t.height
    Some(Wgpu(t)) => t.height
    None => (0 : Int32)
  }
}

pub fn backend_texture_layers(id : UInt64) -> Int32 {
  match peek_vk_texture(id) {
    Some(t) => t.layers
    None => (0 : Int32)
  }
}

pub fn backend_texture_mip_levels(id : UInt64) -> Int32 {
  match peek_vk_texture(id) {
    Some(t) => t.mip_levels
    None => (0 : Int32)
  }
}

pub fn backend_texture_format(id : UInt64) -> @types.TextureFormat {
  match peek_native_texture(id) {
    Some(Vk(t)) => t.format
    Some(Wgpu(t)) => t.format
    None => @types.TextureFormat::RGBA8
  }
}

pub fn backend_texture_destroy(id : UInt64) -> Unit {
  match peek_native_texture(id) {
    Some(Wgpu(t)) => {
      destroy_wgpu_texture(t)
      g_textures.val[id.to_int() - 1] = None
      return
    }
    _ => ()
  }
  match peek_vk_texture(id) {
    None => set_error("texture destroy: unknown texture id")
    Some(t) => {
      let na = @vk.VkAllocationCallbacks::null()
      (t.d.dfn.vkDestroyImageView)(t.d.dev, t.view, na)
      (t.d.dfn.vkDestroyImage)(t.d.dev, t.image, na)
      t.d.alloc.free(t.alloc)
      g_textures.val[id.to_int() - 1] = None
    }
  }
}

pub fn backend_device_create_sampler(dev : UInt64) -> UInt64 {
  backend_device_create_sampler_desc(dev, @types.SamplerDesc::new())
}

pub fn backend_device_create_sampler_desc(
  dev : UInt64,
  desc : @types.SamplerDesc,
) -> UInt64 {
  match peek_native(dev) {
    Some(Vulkan(d)) => create_sampler(d, desc)
    Some(Wgpu(state)) => create_wgpu_sampler(state, desc)
    None => {
      set_error("create_sampler_desc: unknown device id")
      (0 : UInt64)
    }
  }
}

pub fn backend_sampler_destroy(id : UInt64) -> Unit {
  match peek_native_sampler(id) {
    Some(Wgpu(s)) => {
      destroy_wgpu_sampler(s)
      g_samplers.val[id.to_int() - 1] = None
      return
    }
    _ => ()
  }
  match peek_vk_sampler(id) {
    None => set_error("sampler destroy: unknown sampler id")
    Some(s) => {
      (s.d.dfn.vkDestroySampler)(
        s.d.dev,
        s.sampler,
        @vk.VkAllocationCallbacks::null(),
      )
      g_samplers.val[id.to_int() - 1] = None
    }
  }
}
