// Vulkan backend — surface + swapchain batch.
//
// Ports the windowing half of the legacy `vk_backend.mbt`: surface creation from
// a `@tycho_plat.Window`, swapchain/image-view/depth resources, acquire +
// submit + present, readback, resize recreation and the window proxy calls the
// `Swapchain` API exposes.
//
// Deliberately out of scope here (still generated stubs in `impl.mbt`):
// `backend_swapchain_create_pipeline*`, `backend_swapchain_create_mesh_pipeline`
// and `backend_swapchain_present_texture`, which belong to the pipeline and
// texture batches. This file also owns the two command-buffer entry points
// needed to draw into a swapchain image (`begin/end_swapchain_pass`); the rest
// of the command ABI stays with the commands batch.
//
// Memory is allocated straight from `vkAllocateMemory` instead of the
// sub-allocator: the allocator batch is not ported yet, and a swapchain only
// needs one depth image plus one staging buffer.

const MAX_FRAMES : Int = 2

priv struct VkSwapState {
  d : VkDeviceState
  win : @tycho_plat.Window
  window_id : UInt64
  surface : @vk.VkSurfaceKHR
  mut swapchain : @vk.VkSwapchainKHR
  mut format : UInt32
  mut width : Int
  mut height : Int
  mut images : FixedArray[@vk.VkImage]
  mut views : FixedArray[@vk.VkImageView]
  has_depth : Bool
  depth_format : @types.TextureFormat
  mut depth_image : @vk.VkImage
  mut depth_view : @vk.VkImageView
  mut depth_alloc : MemAlloc?
  has_readback : Bool
  readback_buf : @vk.VkBuffer
  readback_alloc : MemAlloc?
  pool : @vk.VkCommandPool
  cmds : FixedArray[@vk.VkCommandBuffer]
  mut render_finished : Array[@vk.VkSemaphore]
  image_available : FixedArray[@vk.VkSemaphore]
  in_flight : FixedArray[@vk.VkFence]
  clear_color : @types.ClearColor
  mut fullscreen : Bool
  mut frame_idx : Int
  mut last_frame_idx : Int
  mut image_index : Int
  mut needs_recreate : Bool
  mut frame_gen : UInt64
}

// Command buffer handed to the caller by `backend_swapchain_begin_frame`.
priv struct VkCmdState {
  // A command buffer recorded against a swapchain carries it; an offscreen one
  // (from `Device::begin_commands`) has `None` and sizes itself from the render
  // targets instead.
  s : VkSwapState?
  dev : VkDeviceState
  cmd : @vk.VkCommandBuffer
  frame : Int
  image_index : Int
  mut in_pass : Bool
  mut image_initialized : Bool
  // Pipeline bound by `bind_pipeline`; descriptor sets are flushed on draw.
  mut bound : UInt64?
  // Monotonic per-frame generation used to decide when descriptor sets need a
  // rewrite (one set per recorded frame).
  gen : UInt64
  // Offscreen render pass state. Empty for the swapchain pass, which clears and
  // stores its own image.
  mut active_colors : Array[@types.RenderTargetDesc]
  mut active_depth : @types.DepthTargetDesc?
  mut render_w : Int
  mut render_h : Int
}

// A swapchain belongs to the device that created it, so the kind is resolved
// through the same enum the device table uses.
priv enum NativeSwap {
  Vk(VkSwapState)
  Wgpu(WgpuSwapState)
}

let g_swaps : Ref[Array[NativeSwap?]] = Ref([])
priv enum NativeCmd {
  Vk(VkCmdState)
  Wgpu(WgpuCmdState)
}

let g_cmds : Ref[Array[NativeCmd?]] = Ref([])

fn store_swap(state : VkSwapState) -> UInt64 {
  g_swaps.val.push(Some(NativeSwap::Vk(state)))
  g_swaps.val.length().to_uint64()
}

fn store_wgpu_swap(state : WgpuSwapState) -> UInt64 {
  g_swaps.val.push(Some(NativeSwap::Wgpu(state)))
  g_swaps.val.length().to_uint64()
}

fn peek_native_swap(id : UInt64) -> NativeSwap? {
  let index = id.to_int() - 1
  if index < 0 || index >= g_swaps.val.length() {
    None
  } else {
    g_swaps.val[index]
  }
}

fn peek_vk_swap(id : UInt64) -> VkSwapState? {
  match peek_native_swap(id) {
    Some(Vk(state)) => Some(state)
    Some(Wgpu(_)) => {
      set_error(
        "swapchain \{id} belongs to a webgpu device: this entry point is Vulkan-only so far",
      )
      None
    }
    None => None
  }
}

fn store_cmd(state : VkCmdState) -> UInt64 {
  g_cmds.val.push(Some(NativeCmd::Vk(state)))
  g_cmds.val.length().to_uint64()
}

fn store_wgpu_cmd(state : WgpuCmdState) -> UInt64 {
  g_cmds.val.push(Some(NativeCmd::Wgpu(state)))
  g_cmds.val.length().to_uint64()
}

fn peek_native_cmd(id : UInt64) -> NativeCmd? {
  let index = id.to_int() - 1
  if index < 0 || index >= g_cmds.val.length() {
    None
  } else {
    g_cmds.val[index]
  }
}

fn peek_vk_cmd(id : UInt64) -> VkCmdState? {
  match peek_native_cmd(id) {
    Some(Vk(state)) => Some(state)
    Some(Wgpu(_)) => {
      set_error(
        "command \{id} belongs to a webgpu device: this entry point is Vulkan-only so far",
      )
      None
    }
    None => None
  }
}

// ---------------------------------------------------------------- memory

fn create_depth_resources(
  d : VkDeviceState,
  width : Int,
  height : Int,
  format : @types.TextureFormat,
) -> (@vk.VkImage, @vk.VkImageView, MemAlloc)? {
  let na = @vk.VkAllocationCallbacks::null()
  let vk_format = if format == @types.TextureFormat::Depth24Stencil8 {
    @vk.VK_FORMAT_D24_UNORM_S8_UINT
  } else {
    @vk.VK_FORMAT_D32_SFLOAT
  }
  let aspect = if format == @types.TextureFormat::Depth24Stencil8 {
    @vk.VK_IMAGE_ASPECT_DEPTH_BIT | @vk.VK_IMAGE_ASPECT_STENCIL_BIT
  } else {
    @vk.VK_IMAGE_ASPECT_DEPTH_BIT
  }
  let extent = @vk.VkExtent3D::new()
  extent.set_width(width.reinterpret_as_uint())
  extent.set_height(height.reinterpret_as_uint())
  extent.set_depth((1 : UInt32))
  let ici = @vk.VkImageCreateInfo::new()
  ici.set_imageType(@vk.VK_IMAGE_TYPE_2D)
  ici.set_format(vk_format)
  ici.set_extent(extent)
  ici.set_mipLevels((1 : UInt32))
  ici.set_arrayLayers((1 : UInt32))
  ici.set_samples(@vk.VK_SAMPLE_COUNT_1_BIT)
  ici.set_tiling(@vk.VK_IMAGE_TILING_OPTIMAL)
  ici.set_usage(@vk.VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT)
  ici.set_sharingMode(@vk.VK_SHARING_MODE_EXCLUSIVE)
  ici.set_initialLayout(@vk.VK_IMAGE_LAYOUT_UNDEFINED)
  let img_out = FixedArray::make(1, @vk.VkImage::null())
  let ir = (d.dfn.vkCreateImage)(d.dev, ici, na, img_out)
  extent.free()
  ici.free()
  if ir != 0 {
    set_error("vkCreateImage(depth) failed with code \{ir}")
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
    set_error("vkBindImageMemory(depth) failed with code \{bind}")
    d.alloc.free(alloc)
    (d.dfn.vkDestroyImage)(d.dev, image, na)
    return None
  }
  let range = @vk.VkImageSubresourceRange::new()
  range.set_aspectMask(aspect)
  range.set_levelCount((1 : UInt32))
  range.set_layerCount((1 : UInt32))
  let ivci = @vk.VkImageViewCreateInfo::new()
  ivci.set_image(image)
  ivci.set_viewType(@vk.VK_IMAGE_VIEW_TYPE_2D)
  ivci.set_format(vk_format)
  ivci.set_subresourceRange(range)
  let view_out = FixedArray::make(1, @vk.VkImageView::null())
  let vr = (d.dfn.vkCreateImageView)(d.dev, ivci, na, view_out)
  ivci.free()
  range.free()
  if vr != 0 {
    set_error("vkCreateImageView(depth) failed with code \{vr}")
    d.alloc.free(alloc)
    (d.dfn.vkDestroyImage)(d.dev, image, na)
    return None
  }
  Some((image, view_out[0], alloc))
}

fn create_readback_buffer(
  d : VkDeviceState,
  bytes : Int,
) -> (@vk.VkBuffer, MemAlloc)? {
  let na = @vk.VkAllocationCallbacks::null()
  let bci = @vk.VkBufferCreateInfo::new()
  bci.set_size(bytes.to_uint64())
  bci.set_usage(@vk.VK_BUFFER_USAGE_TRANSFER_DST_BIT)
  bci.set_sharingMode(@vk.VK_SHARING_MODE_EXCLUSIVE)
  let buf_out = FixedArray::make(1, @vk.VkBuffer::null())
  let br = (d.dfn.vkCreateBuffer)(d.dev, bci, na, buf_out)
  bci.free()
  if br != 0 {
    set_error("vkCreateBuffer(readback) failed with code \{br}")
    return None
  }
  let buf = buf_out[0]
  let req = @vk.VkMemoryRequirements::new()
  (d.dfn.vkGetBufferMemoryRequirements)(d.dev, buf, req)
  let want = @vk.VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT |
    @vk.VK_MEMORY_PROPERTY_HOST_COHERENT_BIT
  let alloc = match d.alloc.alloc(req, want, true, false) {
    Some(a) => a
    None => {
      req.free()
      (d.dfn.vkDestroyBuffer)(d.dev, buf, na)
      return None
    }
  }
  req.free()
  let bind = (d.dfn.vkBindBufferMemory)(d.dev, buf, alloc.memory, alloc.offset)
  if bind != 0 {
    set_error("vkBindBufferMemory(readback) failed with code \{bind}")
    d.alloc.free(alloc)
    (d.dfn.vkDestroyBuffer)(d.dev, buf, na)
    return None
  }
  Some((buf, alloc))
}

// ---------------------------------------------------------------- barriers

fn image_barrier2(
  d : VkDeviceState,
  cmd : @vk.VkCommandBuffer,
  image : @vk.VkImage,
  aspect : UInt32,
  src_stage : UInt64,
  src_access : UInt64,
  dst_stage : UInt64,
  dst_access : UInt64,
  old_layout : UInt32,
  new_layout : UInt32,
) -> Unit {
  let range = @vk.VkImageSubresourceRange::new()
  range.set_aspectMask(aspect)
  range.set_levelCount((1 : UInt32))
  range.set_layerCount((1 : UInt32))
  let b2 = @vk.VkImageMemoryBarrier2::new()
  b2.set_srcStageMask(src_stage)
  b2.set_srcAccessMask(src_access)
  b2.set_dstStageMask(dst_stage)
  b2.set_dstAccessMask(dst_access)
  b2.set_oldLayout(old_layout)
  b2.set_newLayout(new_layout)
  b2.set_srcQueueFamilyIndex((0xFFFFFFFF : UInt32))
  b2.set_dstQueueFamilyIndex((0xFFFFFFFF : UInt32))
  b2.set_image(image)
  b2.set_subresourceRange(range)
  let dep = @vk.VkDependencyInfo::new()
  dep.set_imageMemoryBarrierCount((1 : UInt32))
  dep.set_pImageMemoryBarriers(b2)
  (d.dfn.vkCmdPipelineBarrier2)(cmd, dep)
  dep.free()
  b2.free()
  range.free()
}

fn set_viewport_scissor(
  d : VkDeviceState,
  cmd : @vk.VkCommandBuffer,
  width : Int,
  height : Int,
) -> Unit {
  let vp = @vk.VkViewport::new()
  vp.set_x((0.0 : Float))
  vp.set_y((0.0 : Float))
  vp.set_width(Float::from_int(width))
  vp.set_height(Float::from_int(height))
  vp.set_minDepth((0.0 : Float))
  vp.set_maxDepth((1.0 : Float))
  (d.dfn.vkCmdSetViewport)(cmd, (0 : UInt32), (1 : UInt32), vp)
  vp.free()
  let ext = @vk.VkExtent2D::new()
  ext.set_width(width.reinterpret_as_uint())
  ext.set_height(height.reinterpret_as_uint())
  let sc = @vk.VkRect2D::new()
  sc.set_extent(ext)
  (d.dfn.vkCmdSetScissor)(cmd, (0 : UInt32), (1 : UInt32), sc)
  ext.free()
  sc.free()
}

// ---------------------------------------------------------------- swapchain

fn pick_present_mode(
  d : VkDeviceState,
  surface : @vk.VkSurfaceKHR,
  requested : @types.PresentMode,
) -> UInt32 {
  let target = match requested {
    @types.PresentMode::Fifo => @vk.VK_PRESENT_MODE_FIFO_KHR
    @types.PresentMode::Mailbox => @vk.VK_PRESENT_MODE_MAILBOX_KHR
    @types.PresentMode::Immediate => @vk.VK_PRESENT_MODE_IMMEDIATE_KHR
  }
  let count = FixedArray::make(1, (0 : UInt32))
  let _ = (d.ifn.vkGetPhysicalDeviceSurfacePresentModesKHR)(
    d.phys,
    surface,
    count,
    FixedArray::make(0, (0 : UInt32)),
  )
  let n = count[0].reinterpret_as_int()
  if n <= 0 {
    return @vk.VK_PRESENT_MODE_FIFO_KHR
  }
  let modes = FixedArray::make(n, (0 : UInt32))
  let _ = (d.ifn.vkGetPhysicalDeviceSurfacePresentModesKHR)(
    d.phys,
    surface,
    count,
    modes,
  )
  let mut chosen = @vk.VK_PRESENT_MODE_FIFO_KHR
  for i = 0; i < n; i = i + 1 {
    if modes[i] == target {
      chosen = target
      break
    }
  }
  chosen
}

fn build_swapchain(
  d : VkDeviceState,
  surface : @vk.VkSurfaceKHR,
  win : @tycho_plat.Window,
  req_w : Int,
  req_h : Int,
  old : @vk.VkSwapchainKHR,
  has_depth : Bool,
  depth_format : @types.TextureFormat,
  present_mode : @types.PresentMode,
) -> (
  @vk.VkSwapchainKHR,
  UInt32,
  Int,
  Int,
  FixedArray[@vk.VkImage],
  FixedArray[@vk.VkImageView],
  Array[@vk.VkSemaphore],
  @vk.VkImage,
  @vk.VkImageView,
  MemAlloc?,
)? {
  let na = @vk.VkAllocationCallbacks::null()
  let support = FixedArray::make(1, (0 : UInt32))
  let sr = (d.ifn.vkGetPhysicalDeviceSurfaceSupportKHR)(
    d.phys,
    d.queue_family,
    surface,
    support,
  )
  if sr != 0 || support[0] == (0 : UInt32) {
    set_error("physical device cannot present to this surface")
    return None
  }
  let caps = @vk.VkSurfaceCapabilitiesKHR::new()
  let cr = (d.ifn.vkGetPhysicalDeviceSurfaceCapabilitiesKHR)(
    d.phys,
    surface,
    caps,
  )
  if cr != 0 {
    caps.free()
    set_error("vkGetPhysicalDeviceSurfaceCapabilitiesKHR failed: \{cr}")
    return None
  }
  let fcount = FixedArray::make(1, (0 : UInt32))
  let _ = (d.ifn.vkGetPhysicalDeviceSurfaceFormatsKHR)(
    d.phys,
    surface,
    fcount,
    @vk.VkSurfaceFormatKHR::null(),
  )
  let nfmt = fcount[0].reinterpret_as_int()
  if nfmt <= 0 {
    caps.free()
    set_error("no surface formats available")
    return None
  }
  let formats = @vk.VkSurfaceFormatKHR::array(nfmt)
  let _ = (d.ifn.vkGetPhysicalDeviceSurfaceFormatsKHR)(
    d.phys,
    surface,
    fcount,
    formats,
  )
  // BGRA8 matches the byte order every desktop driver hands back on readback.
  let mut format = formats.get_format_at(0)
  let mut color_space = formats.get_colorSpace_at(0)
  for i = 0; i < nfmt; i = i + 1 {
    if formats.get_format_at(i) == @vk.VK_FORMAT_B8G8R8A8_UNORM {
      format = formats.get_format_at(i)
      color_space = formats.get_colorSpace_at(i)
      break
    }
  }
  formats.free()

  let cur = caps.get_currentExtent()
  let mut width = if cur.get_width() != (0xFFFFFFFF : UInt32) {
    cur.get_width().reinterpret_as_int()
  } else {
    let ww = win.width()
    if ww > 0 { ww } else { req_w }
  }
  let mut height = if cur.get_height() != (0xFFFFFFFF : UInt32) {
    cur.get_height().reinterpret_as_int()
  } else {
    let wh = win.height()
    if wh > 0 { wh } else { req_h }
  }
  if width < 1 { width = 1 }
  if height < 1 { height = 1 }
  let min_ext = caps.get_minImageExtent()
  let max_ext = caps.get_maxImageExtent()
  let min_w = min_ext.get_width().reinterpret_as_int()
  let max_w = max_ext.get_width().reinterpret_as_int()
  let min_h = min_ext.get_height().reinterpret_as_int()
  let max_h = max_ext.get_height().reinterpret_as_int()
  if width < min_w { width = min_w }
  if max_w > 0 && width > max_w { width = max_w }
  if height < min_h { height = min_h }
  if max_h > 0 && height > max_h { height = max_h }

  let mut min_images = caps.get_minImageCount() + (1 : UInt32)
  let max_images = caps.get_maxImageCount()
  if max_images > (0 : UInt32) && min_images > max_images {
    min_images = max_images
  }

  let extent = @vk.VkExtent2D::new()
  extent.set_width(width.reinterpret_as_uint())
  extent.set_height(height.reinterpret_as_uint())
  let swci = @vk.VkSwapchainCreateInfoKHR::new()
  swci.set_surface(surface)
  swci.set_minImageCount(min_images)
  swci.set_imageFormat(format)
  swci.set_imageColorSpace(color_space)
  swci.set_imageExtent(extent)
  swci.set_imageArrayLayers((1 : UInt32))
  swci.set_imageUsage(
    @vk.VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT |
    @vk.VK_IMAGE_USAGE_TRANSFER_SRC_BIT |
    @vk.VK_IMAGE_USAGE_TRANSFER_DST_BIT,
  )
  swci.set_imageSharingMode(@vk.VK_SHARING_MODE_EXCLUSIVE)
  swci.set_preTransform(caps.get_currentTransform())
  swci.set_compositeAlpha(@vk.VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR)
  swci.set_presentMode(pick_present_mode(d, surface, present_mode))
  swci.set_clipped((1 : UInt32))
  swci.set_oldSwapchain(old)
  let sc_out = FixedArray::make(1, @vk.VkSwapchainKHR::null())
  let swr = (d.dfn.vkCreateSwapchainKHR)(d.dev, swci, na, sc_out)
  extent.free()
  swci.free()
  caps.free()
  if swr != 0 {
    set_error("vkCreateSwapchainKHR failed with code \{swr}")
    return None
  }
  let swapchain = sc_out[0]
  let img_count = FixedArray::make(1, (16 : UInt32))
  let img_buf = FixedArray::make(16, @vk.VkImage::null())
  let mut gir = (d.dfn.vkGetSwapchainImagesKHR)(d.dev, swapchain, img_count, img_buf)
  let nimg = img_count[0].reinterpret_as_int()
  let images = if gir == 5 && nimg > 16 {
    let big = FixedArray::make(nimg, @vk.VkImage::null())
    gir = (d.dfn.vkGetSwapchainImagesKHR)(d.dev, swapchain, img_count, big)
    big
  } else {
    FixedArray::makei(nimg, fn(i) { img_buf[i] })
  }
  if gir != 0 {
    (d.dfn.vkDestroySwapchainKHR)(d.dev, swapchain, na)
    set_error("vkGetSwapchainImagesKHR failed with code \{gir}")
    return None
  }
  let views = FixedArray::make(nimg, @vk.VkImageView::null())
  let range = @vk.VkImageSubresourceRange::new()
  range.set_aspectMask(@vk.VK_IMAGE_ASPECT_COLOR_BIT)
  range.set_levelCount((1 : UInt32))
  range.set_layerCount((1 : UInt32))
  for i = 0; i < nimg; i = i + 1 {
    let ivci = @vk.VkImageViewCreateInfo::new()
    ivci.set_image(images[i])
    ivci.set_viewType(@vk.VK_IMAGE_VIEW_TYPE_2D)
    ivci.set_format(format)
    ivci.set_subresourceRange(range)
    let iv_out = FixedArray::make(1, @vk.VkImageView::null())
    let _ = (d.dfn.vkCreateImageView)(d.dev, ivci, na, iv_out)
    views[i] = iv_out[0]
    ivci.free()
  }
  range.free()

  let render_finished : Array[@vk.VkSemaphore] = []
  let semci = @vk.VkSemaphoreCreateInfo::new()
  for i = 0; i < nimg; i = i + 1 {
    let s_out = FixedArray::make(1, @vk.VkSemaphore::null())
    let _ = (d.dfn.vkCreateSemaphore)(d.dev, semci, na, s_out)
    render_finished.push(s_out[0])
  }
  semci.free()

  let mut depth_image = @vk.VkImage::null()
  let mut depth_view = @vk.VkImageView::null()
  let mut depth_alloc : MemAlloc? = None
  if has_depth {
    match create_depth_resources(d, width, height, depth_format) {
      Some((img, view, alloc)) => {
        depth_image = img
        depth_view = view
        depth_alloc = Some(alloc)
      }
      None => {
        for i = 0; i < nimg; i = i + 1 {
          (d.dfn.vkDestroyImageView)(d.dev, views[i], na)
        }
        for sem in render_finished {
          (d.dfn.vkDestroySemaphore)(d.dev, sem, na)
        }
        (d.dfn.vkDestroySwapchainKHR)(d.dev, swapchain, na)
        return None
      }
    }
  }
  Some(
    (
      swapchain,
      format,
      width,
      height,
      images,
      views,
      render_finished,
      depth_image,
      depth_view,
      depth_alloc,
    ),
  )
}

fn recreate_swapchain(s : VkSwapState) -> Bool {
  let na = @vk.VkAllocationCallbacks::null()
  let d = s.d
  let _ = (d.dfn.vkDeviceWaitIdle)(d.dev)
  let old_swapchain = s.swapchain
  let old_views = s.views
  let old_sems = s.render_finished
  let old_depth_image = s.depth_image
  let old_depth_view = s.depth_view
  let old_depth_alloc = s.depth_alloc
  match build_swapchain(
    d,
    s.surface,
    s.win,
    s.width,
    s.height,
    old_swapchain,
    s.has_depth,
    s.depth_format,
    @types.PresentMode::Fifo,
  ) {
    Some((new_sw, fmt, w, h, imgs, views, sems, dimg, dview, dalloc)) => {
      for i = 0; i < old_views.length(); i = i + 1 {
        (d.dfn.vkDestroyImageView)(d.dev, old_views[i], na)
      }
      for sem in old_sems {
        (d.dfn.vkDestroySemaphore)(d.dev, sem, na)
      }
      if s.has_depth {
        (d.dfn.vkDestroyImageView)(d.dev, old_depth_view, na)
        (d.dfn.vkDestroyImage)(d.dev, old_depth_image, na)
        match old_depth_alloc {
          Some(alloc) => d.alloc.free(alloc)
          None => ()
        }
      }
      (d.dfn.vkDestroySwapchainKHR)(d.dev, old_swapchain, na)
      s.swapchain = new_sw
      s.format = fmt
      s.width = w
      s.height = h
      s.images = imgs
      s.views = views
      s.render_finished = sems
      s.depth_image = dimg
      s.depth_view = dview
      s.depth_alloc = dalloc
      s.needs_recreate = false
      true
    }
    None => false
  }
}

fn create_swapchain_from_desc(d : VkDeviceState, desc : @types.SwapchainDesc) -> UInt64 {
  let na = @vk.VkAllocationCallbacks::null()
  if d.headless {
    set_error("cannot create a swapchain on a headless device")
    return 0
  }
  let win = try {
    @tycho_plat.Window::new(desc.width, desc.height, desc.title)
  } catch {
    _ => {
      set_error("failed to create the platform window")
      return 0
    }
  }
  let surface = @win.create_surface(d.inst, win.handle())
  if surface.as_ptr() == (0 : UInt64) {
    win.destroy()
    set_error("failed to create a Vulkan surface for the window")
    return 0
  }
  let built = build_swapchain(
    d,
    surface,
    win,
    desc.width,
    desc.height,
    @vk.VkSwapchainKHR::null(),
    desc.depth,
    desc.depth_format,
    desc.present_mode,
  )
  let (swapchain, format, width, height, images, views, sems, dimg, dview, dalloc) =
    match built {
      Some(v) => v
      None => {
        (d.ifn.vkDestroySurfaceKHR)(d.inst, surface, na)
        win.destroy()
        return 0
      }
    }

  let cpci = @vk.VkCommandPoolCreateInfo::new()
  cpci.set_queueFamilyIndex(d.queue_family)
  cpci.set_flags(@vk.VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT)
  let pool_out = FixedArray::make(1, @vk.VkCommandPool::null())
  let _ = (d.dfn.vkCreateCommandPool)(d.dev, cpci, na, pool_out)
  cpci.free()
  let pool = pool_out[0]
  let cmds = FixedArray::make(MAX_FRAMES, @vk.VkCommandBuffer::null())
  let cbai = @vk.VkCommandBufferAllocateInfo::new()
  cbai.set_commandPool(pool)
  cbai.set_level(@vk.VK_COMMAND_BUFFER_LEVEL_PRIMARY)
  cbai.set_commandBufferCount(MAX_FRAMES.reinterpret_as_uint())
  let _ = (d.dfn.vkAllocateCommandBuffers)(d.dev, cbai, cmds)
  cbai.free()

  let image_available = FixedArray::make(MAX_FRAMES, @vk.VkSemaphore::null())
  let in_flight = FixedArray::make(MAX_FRAMES, @vk.VkFence::null())
  let semci = @vk.VkSemaphoreCreateInfo::new()
  let fci = @vk.VkFenceCreateInfo::new()
  fci.set_flags(@vk.VK_FENCE_CREATE_SIGNALED_BIT)
  for i = 0; i < MAX_FRAMES; i = i + 1 {
    let sa = FixedArray::make(1, @vk.VkSemaphore::null())
    let _ = (d.dfn.vkCreateSemaphore)(d.dev, semci, na, sa)
    image_available[i] = sa[0]
    let fa = FixedArray::make(1, @vk.VkFence::null())
    let _ = (d.dfn.vkCreateFence)(d.dev, fci, na, fa)
    in_flight[i] = fa[0]
  }
  semci.free()
  fci.free()

  let mut readback_buf = @vk.VkBuffer::null()
  let mut readback_alloc : MemAlloc? = None
  if desc.enable_readback {
    match create_readback_buffer(d, width * height * 4) {
      Some((buf, alloc)) => {
        readback_buf = buf
        readback_alloc = Some(alloc)
      }
      // Readback is a debug aid; fall back to a present-only swapchain and
      // keep the allocation error in `last_error` for the caller to inspect.
      None => ()
    }
  }
  store_swap(
    {
      d,
      win,
      window_id: win.handle(),
      surface,
      swapchain,
      format,
      width,
      height,
      images,
      views,
      has_depth: desc.depth,
      depth_format: desc.depth_format,
      depth_image: dimg,
      depth_view: dview,
      depth_alloc: dalloc,
      has_readback: readback_alloc is Some(_),
      readback_buf,
      readback_alloc,
      pool,
      cmds,
      render_finished: sems,
      image_available,
      in_flight,
      clear_color: desc.clear_color,
      fullscreen: false,
      frame_idx: 0,
      last_frame_idx: 0,
      image_index: 0,
      needs_recreate: false,
      frame_gen: (0 : UInt64),
    },
  )
}

// ---------------------------------------------------------------- frame path

fn vk_load_op(load : @types.LoadOp) -> UInt32 {
  match load {
    @types.LoadOp::Clear => @vk.VK_ATTACHMENT_LOAD_OP_CLEAR
    @types.LoadOp::Load => @vk.VK_ATTACHMENT_LOAD_OP_LOAD
    @types.LoadOp::DontCare => @vk.VK_ATTACHMENT_LOAD_OP_DONT_CARE
  }
}

fn begin_swapchain_pass(
  c : VkCmdState,
  load_op : @types.LoadOp,
  clear_color : @types.ClearColor?,
) -> Unit {
  let s = match c.s {
    Some(s) => s
    None => {
      set_error("begin_swapchain_pass: this command buffer has no swapchain")
      return
    }
  }
  let d = c.dev
  image_barrier2(
    d,
    c.cmd,
    s.images[c.image_index],
    @vk.VK_IMAGE_ASPECT_COLOR_BIT,
    @vk.VK_PIPELINE_STAGE_2_TOP_OF_PIPE_BIT,
    @vk.VK_ACCESS_2_NONE,
    @vk.VK_PIPELINE_STAGE_2_COLOR_ATTACHMENT_OUTPUT_BIT,
    @vk.VK_ACCESS_2_COLOR_ATTACHMENT_WRITE_BIT |
    @vk.VK_ACCESS_2_COLOR_ATTACHMENT_READ_BIT,
    @vk.VK_IMAGE_LAYOUT_UNDEFINED,
    @vk.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL,
  )
  c.image_initialized = true
  if s.has_depth {
    let depth_aspect = if s.depth_format == @types.TextureFormat::Depth24Stencil8 {
      @vk.VK_IMAGE_ASPECT_DEPTH_BIT | @vk.VK_IMAGE_ASPECT_STENCIL_BIT
    } else {
      @vk.VK_IMAGE_ASPECT_DEPTH_BIT
    }
    image_barrier2(
      d,
      c.cmd,
      s.depth_image,
      depth_aspect,
      @vk.VK_PIPELINE_STAGE_2_EARLY_FRAGMENT_TESTS_BIT |
      @vk.VK_PIPELINE_STAGE_2_LATE_FRAGMENT_TESTS_BIT,
      @vk.VK_ACCESS_2_NONE,
      @vk.VK_PIPELINE_STAGE_2_EARLY_FRAGMENT_TESTS_BIT |
      @vk.VK_PIPELINE_STAGE_2_LATE_FRAGMENT_TESTS_BIT,
      @vk.VK_ACCESS_2_DEPTH_STENCIL_ATTACHMENT_READ_BIT |
      @vk.VK_ACCESS_2_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT,
      @vk.VK_IMAGE_LAYOUT_UNDEFINED,
      @vk.VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL,
    )
  }

  let color = match clear_color {
    Some(col) => col
    None => s.clear_color
  }
  let extent = @vk.VkExtent2D::new()
  extent.set_width(s.width.reinterpret_as_uint())
  extent.set_height(s.height.reinterpret_as_uint())
  let area = @vk.VkRect2D::new()
  area.set_extent(extent)
  let clear_value = @vk.VkClearValue::new()
  clear_value.set_color_rgba(color.r, color.g, color.b, color.a)
  let color_att = @vk.VkRenderingAttachmentInfo::new()
  color_att.set_imageView(s.views[c.image_index])
  color_att.set_imageLayout(@vk.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL)
  color_att.set_loadOp(vk_load_op(load_op))
  color_att.set_storeOp(@vk.VK_ATTACHMENT_STORE_OP_STORE)
  color_att.set_clearValue(clear_value)

  let rendering = @vk.VkRenderingInfo::new()
  rendering.set_renderArea(area)
  rendering.set_layerCount((1 : UInt32))
  rendering.set_colorAttachmentCount((1 : UInt32))
  rendering.set_pColorAttachments(color_att)

  let depth_value = @vk.VkClearValue::new()
  let depth_att = @vk.VkRenderingAttachmentInfo::new()
  if s.has_depth {
    depth_value.set_depth_stencil((1.0 : Float), (0 : UInt32))
    depth_att.set_imageView(s.depth_view)
    depth_att.set_imageLayout(@vk.VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL)
    depth_att.set_loadOp(@vk.VK_ATTACHMENT_LOAD_OP_CLEAR)
    depth_att.set_storeOp(@vk.VK_ATTACHMENT_STORE_OP_DONT_CARE)
    depth_att.set_clearValue(depth_value)
    rendering.set_pDepthAttachment(depth_att)
  }

  (d.dfn.vkCmdBeginRendering)(c.cmd, rendering)
  extent.free()
  area.free()
  clear_value.free()
  color_att.free()
  depth_value.free()
  depth_att.free()
  rendering.free()

  set_viewport_scissor(d, c.cmd, s.width, s.height)
  c.in_pass = true
}

fn end_swapchain_pass(c : VkCmdState) -> Unit {
  if c.in_pass {
    (c.dev.dfn.vkCmdEndRendering)(c.cmd)
    c.in_pass = false
  }
}

fn acquire_and_begin(s : VkSwapState) -> UInt64 {
  let d = s.d
  if s.needs_recreate {
    if !recreate_swapchain(s) {
      return 0
    }
  }
  let fi = s.frame_idx
  let fence = FixedArray::make(1, s.in_flight[fi])
  let wr = (d.dfn.vkWaitForFences)(
    d.dev,
    (1 : UInt32),
    fence,
    (1 : UInt32),
    (0xFFFFFFFFFFFFFFFF : UInt64),
  )
  if wr != 0 {
    set_error("vkWaitForFences failed: \{wr}")
    return 0
  }
  let index_out = FixedArray::make(1, (0 : UInt32))
  let mut ar = (d.dfn.vkAcquireNextImageKHR)(
    d.dev,
    s.swapchain,
    (0xFFFFFFFFFFFFFFFF : UInt64),
    s.image_available[fi],
    @vk.VkFence::null(),
    index_out,
  )
  if ar == (-1000001004 : Int32) {
    if !recreate_swapchain(s) {
      return 0
    }
    ar = (d.dfn.vkAcquireNextImageKHR)(
      d.dev,
      s.swapchain,
      (0xFFFFFFFFFFFFFFFF : UInt64),
      s.image_available[fi],
      @vk.VkFence::null(),
      index_out,
    )
  }
  if ar != 0 && ar != (1000001003 : Int32) {
    set_error("vkAcquireNextImageKHR failed with code \{ar}")
    return 0
  }
  if ar == (1000001003 : Int32) &&
    (s.win.width() != s.width || s.win.height() != s.height) {
    s.needs_recreate = true
  }
  let _ = (d.dfn.vkResetFences)(d.dev, (1 : UInt32), fence)
  s.image_index = index_out[0].reinterpret_as_int()
  let cmd = s.cmds[fi]
  let _ = (d.dfn.vkResetCommandBuffer)(cmd, (0 : UInt32))
  let cbi = @vk.VkCommandBufferBeginInfo::new()
  cbi.set_flags(@vk.VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT)
  let br = (d.dfn.vkBeginCommandBuffer)(cmd, cbi)
  cbi.free()
  if br != 0 {
    set_error("vkBeginCommandBuffer failed: \{br}")
    return 0
  }
  s.frame_gen = s.frame_gen + (1 : UInt64)
  store_cmd(
    {
      s: Some(s),
      cmd, dev: s.d,
      frame: fi,
      image_index: s.image_index,
      in_pass: false,
      image_initialized: false,
      bound: None,
      gen: s.frame_gen,
      active_colors: [],
      active_depth: None,
      render_w: s.width,
      render_h: s.height,
    },
  )
}

fn submit_and_present(s : VkSwapState, c : VkCmdState) -> Int32 {
  let d = s.d
  let fi = c.frame
  let img_idx = c.image_index
  end_swapchain_pass(c)
  if c.image_initialized {
    if s.has_readback {
      image_barrier2(
        d,
        c.cmd,
        s.images[img_idx],
        @vk.VK_IMAGE_ASPECT_COLOR_BIT,
        @vk.VK_PIPELINE_STAGE_2_COLOR_ATTACHMENT_OUTPUT_BIT,
        @vk.VK_ACCESS_2_COLOR_ATTACHMENT_WRITE_BIT,
        @vk.VK_PIPELINE_STAGE_2_ALL_TRANSFER_BIT,
        @vk.VK_ACCESS_2_TRANSFER_READ_BIT,
        @vk.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL,
        @vk.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
      )
      let extent = @vk.VkExtent3D::new()
      extent.set_width(s.width.reinterpret_as_uint())
      extent.set_height(s.height.reinterpret_as_uint())
      extent.set_depth((1 : UInt32))
      let sub = @vk.VkImageSubresourceLayers::new()
      sub.set_aspectMask(@vk.VK_IMAGE_ASPECT_COLOR_BIT)
      sub.set_layerCount((1 : UInt32))
      let region = @vk.VkBufferImageCopy::new()
      region.set_imageSubresource(sub)
      region.set_imageExtent(extent)
      (d.dfn.vkCmdCopyImageToBuffer)(
        c.cmd,
        s.images[img_idx],
        @vk.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
        s.readback_buf,
        (1 : UInt32),
        region,
      )
      extent.free()
      sub.free()
      region.free()
      image_barrier2(
        d,
        c.cmd,
        s.images[img_idx],
        @vk.VK_IMAGE_ASPECT_COLOR_BIT,
        @vk.VK_PIPELINE_STAGE_2_ALL_TRANSFER_BIT,
        @vk.VK_ACCESS_2_TRANSFER_READ_BIT,
        @vk.VK_PIPELINE_STAGE_2_NONE,
        @vk.VK_ACCESS_2_NONE,
        @vk.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
        @vk.VK_IMAGE_LAYOUT_PRESENT_SRC_KHR,
      )
    } else {
      image_barrier2(
        d,
        c.cmd,
        s.images[img_idx],
        @vk.VK_IMAGE_ASPECT_COLOR_BIT,
        @vk.VK_PIPELINE_STAGE_2_COLOR_ATTACHMENT_OUTPUT_BIT,
        @vk.VK_ACCESS_2_COLOR_ATTACHMENT_WRITE_BIT,
        @vk.VK_PIPELINE_STAGE_2_NONE,
        @vk.VK_ACCESS_2_NONE,
        @vk.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL,
        @vk.VK_IMAGE_LAYOUT_PRESENT_SRC_KHR,
      )
    }
  }
  let er = (d.dfn.vkEndCommandBuffer)(c.cmd)
  if er != 0 {
    set_error("vkEndCommandBuffer failed: \{er}")
    return er
  }
  let wait_si = @vk.VkSemaphoreSubmitInfo::new()
  wait_si.set_semaphore(s.image_available[fi])
  wait_si.set_stageMask(@vk.VK_PIPELINE_STAGE_2_COLOR_ATTACHMENT_OUTPUT_BIT)
  let signal_si = @vk.VkSemaphoreSubmitInfo::new()
  signal_si.set_semaphore(s.render_finished[img_idx])
  signal_si.set_stageMask(@vk.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT)
  let cmd_si = @vk.VkCommandBufferSubmitInfo::new()
  cmd_si.set_commandBuffer(c.cmd)
  let submit = @vk.VkSubmitInfo2::new()
  submit.set_waitSemaphoreInfoCount((1 : UInt32))
  submit.set_pWaitSemaphoreInfos(wait_si)
  submit.set_commandBufferInfoCount((1 : UInt32))
  submit.set_pCommandBufferInfos(cmd_si)
  submit.set_signalSemaphoreInfoCount((1 : UInt32))
  submit.set_pSignalSemaphoreInfos(signal_si)
  let sr = (d.dfn.vkQueueSubmit2)(d.queue, (1 : UInt32), submit, s.in_flight[fi])
  submit.free()
  wait_si.free()
  signal_si.free()
  cmd_si.free()
  if sr != 0 {
    set_error("vkQueueSubmit2 failed: \{sr}")
    return sr
  }
  let wait_sems = FixedArray::make(1, s.render_finished[img_idx])
  let swapchains = FixedArray::make(1, s.swapchain)
  let indices = FixedArray::make(1, img_idx.reinterpret_as_uint())
  let present = @vk.VkPresentInfoKHR::new()
  present.set_waitSemaphoreCount((1 : UInt32))
  present.set_pWaitSemaphores(wait_sems)
  present.set_swapchainCount((1 : UInt32))
  present.set_pSwapchains(swapchains)
  present.set_pImageIndices(indices)
  let pr = (d.dfn.vkQueuePresentKHR)(d.queue, present)
  present.free()
  if pr == (-1000001004 : Int32) ||
    (pr == (1000001003 : Int32) &&
      (s.win.width() != s.width || s.win.height() != s.height)) {
    s.needs_recreate = true
  } else if pr != 0 && pr != (1000001003 : Int32) {
    set_error("vkQueuePresentKHR failed: \{pr}")
  }
  s.last_frame_idx = fi
  s.frame_idx = (fi + 1) % MAX_FRAMES
  pr
}

fn swapchain_readback(s : VkSwapState) -> FixedArray[Byte] {
  if !s.has_readback {
    return FixedArray::make(0, (0 : Byte))
  }
  let d = s.d
  let fence = FixedArray::make(1, s.in_flight[s.last_frame_idx])
  let _ = (d.dfn.vkWaitForFences)(
    d.dev,
    (1 : UInt32),
    fence,
    (1 : UInt32),
    (0xFFFFFFFFFFFFFFFF : UInt64),
  )
  let bytes = s.width * s.height * 4
  let out = FixedArray::make(bytes, (0 : Byte))
  match s.readback_alloc {
    Some(alloc) =>
      if bytes > 0 && alloc.mapped != (0 : UInt64) {
        @vk.memcpy_ptr(@vk.byte_ptr(out), alloc.mapped, bytes)
      }
    None => ()
  }
  out
}

fn swapchain_sync_size(s : VkSwapState) -> Int32 {
  let w = s.win.width()
  let h = s.win.height()
  if s.needs_recreate || w != s.width || h != s.height {
    if !recreate_swapchain(s) {
      return (-1 : Int32)
    }
  }
  (0 : Int32)
}

fn swapchain_destroy(s : VkSwapState, id : UInt64) -> Unit {
  let na = @vk.VkAllocationCallbacks::null()
  let d = s.d
  let _ = (d.dfn.vkDeviceWaitIdle)(d.dev)
  for i = 0; i < MAX_FRAMES; i = i + 1 {
    (d.dfn.vkDestroyFence)(d.dev, s.in_flight[i], na)
    (d.dfn.vkDestroySemaphore)(d.dev, s.image_available[i], na)
  }
  for sem in s.render_finished {
    (d.dfn.vkDestroySemaphore)(d.dev, sem, na)
  }
  (d.dfn.vkDestroyCommandPool)(d.dev, s.pool, na)
  for i = 0; i < s.views.length(); i = i + 1 {
    (d.dfn.vkDestroyImageView)(d.dev, s.views[i], na)
  }
  if s.has_depth {
    (d.dfn.vkDestroyImageView)(d.dev, s.depth_view, na)
    (d.dfn.vkDestroyImage)(d.dev, s.depth_image, na)
    match s.depth_alloc {
      Some(alloc) => d.alloc.free(alloc)
      None => ()
    }
  }
  if s.has_readback {
    (d.dfn.vkDestroyBuffer)(d.dev, s.readback_buf, na)
    match s.readback_alloc {
      Some(alloc) => d.alloc.free(alloc)
      None => ()
    }
  }
  (d.dfn.vkDestroySwapchainKHR)(d.dev, s.swapchain, na)
  (d.ifn.vkDestroySurfaceKHR)(d.inst, s.surface, na)
  s.win.destroy()
  g_swaps.val[id.to_int() - 1] = None
}

// ---------------------------------------------------------------- ABI

pub fn backend_device_create_swapchain(
  dev : UInt64,
  title : String,
  width : Int32,
  height : Int32,
) -> UInt64 {
  match peek_vulkan(dev) {
    Some(d) => {
      let desc = @types.SwapchainDesc::new(title, width.to_int(), height.to_int())
      create_swapchain_from_desc(d, desc)
    }
    None => {
      set_error("backend_device_create_swapchain: unknown device id")
      (0 : UInt64)
    }
  }
}

pub fn backend_device_create_swapchain_desc(
  dev : UInt64,
  desc : @types.SwapchainDesc,
) -> UInt64 {
  match peek_native(dev) {
    Some(Vulkan(d)) => create_swapchain_from_desc(d, desc)
    Some(Wgpu(state)) => create_wgpu_swapchain(state, desc)
    None => {
      set_error("backend_device_create_swapchain_desc: unknown device id")
      (0 : UInt64)
    }
  }
}

pub fn backend_swapchain_begin_frame(id : UInt64) -> UInt64 {
  match peek_native_swap(id) {
    Some(Wgpu(sc)) => return begin_wgpu_frame(sc)
    _ => ()
  }
  match peek_vk_swap(id) {
    Some(s) => {
      let cmd = acquire_and_begin(s)
      if cmd == (0 : UInt64) {
        return 0
      }
      match peek_vk_cmd(cmd) {
        Some(c) => {
          begin_swapchain_pass(c, @types.LoadOp::Clear, None)
          cmd
        }
        None => 0
      }
    }
    None => {
      set_error("backend_swapchain_begin_frame: unknown swapchain id")
      (0 : UInt64)
    }
  }
}

pub fn backend_swapchain_begin_frame_commands(id : UInt64) -> UInt64 {
  match peek_native_swap(id) {
    Some(Wgpu(sc)) => return begin_wgpu_frame(sc)
    _ => ()
  }
  match peek_vk_swap(id) {
    Some(s) => acquire_and_begin(s)
    None => {
      set_error("backend_swapchain_begin_frame_commands: unknown swapchain id")
      (0 : UInt64)
    }
  }
}

pub fn backend_swapchain_end_frame(id : UInt64, cmd_id : UInt64) -> Int32 {
  match peek_native_swap(id) {
    Some(Wgpu(sc)) => return end_wgpu_frame(sc, cmd_id)
    _ => ()
  }
  match (peek_vk_swap(id), peek_vk_cmd(cmd_id)) {
    (Some(s), Some(c)) => submit_and_present(s, c)
    _ => {
      set_error("backend_swapchain_end_frame: unknown swapchain or command id")
      (-1 : Int32)
    }
  }
}

pub fn backend_command_buffer_begin_swapchain_pass(
  cmd_id : UInt64,
  _swap_id : UInt64,
  load_op : @types.LoadOp,
  clear_color : @types.ClearColor,
) -> Unit {
  match peek_vk_cmd(cmd_id) {
    Some(c) => begin_swapchain_pass(c, load_op, Some(clear_color))
    None => set_error("begin_swapchain_pass: unknown command id")
  }
}

pub fn backend_command_buffer_end_swapchain_pass(cmd_id : UInt64) -> Unit {
  match peek_vk_cmd(cmd_id) {
    Some(c) => end_swapchain_pass(c)
    None => set_error("end_swapchain_pass: unknown command id")
  }
}

pub fn backend_swapchain_destroy(id : UInt64) -> Unit {
  match peek_native_swap(id) {
    Some(Vk(s)) => swapchain_destroy(s, id)
    Some(Wgpu(s)) => {
      destroy_wgpu_swapchain(s)
      g_swaps.val[id.to_int() - 1] = None
    }
    None => set_error("backend_swapchain_destroy: unknown swapchain id")
  }
}

pub fn backend_swapchain_sync_size(id : UInt64) -> Int32 {
  match peek_native_swap(id) {
    Some(Wgpu(sc)) => return sync_wgpu_swapchain_size(sc)
    _ => ()
  }
  match peek_vk_swap(id) {
    Some(s) => swapchain_sync_size(s)
    None => {
      set_error("backend_swapchain_sync_size: unknown swapchain id")
      (-1 : Int32)
    }
  }
}

pub fn backend_swapchain_readback(id : UInt64) -> FixedArray[Byte] {
  match peek_native_swap(id) {
    Some(Wgpu(sc)) => return readback_wgpu_swapchain(sc)
    _ => ()
  }
  match peek_vk_swap(id) {
    Some(s) => swapchain_readback(s)
    None => {
      set_error("backend_swapchain_readback: unknown swapchain id")
      FixedArray::make(0, (0 : Byte))
    }
  }
}

pub fn backend_swapchain_width(id : UInt64) -> Int32 {
  match peek_native_swap(id) {
    Some(Vk(s)) => s.width
    Some(Wgpu(s)) => s.width
    None => (0 : Int32)
  }
}

pub fn backend_swapchain_height(id : UInt64) -> Int32 {
  match peek_native_swap(id) {
    Some(Vk(s)) => s.height
    Some(Wgpu(s)) => s.height
    None => (0 : Int32)
  }
}

pub fn backend_swapchain_framebuffer_size_a(id : UInt64) -> Int32 {
  backend_swapchain_width(id)
}

pub fn backend_swapchain_framebuffer_size_b(id : UInt64) -> Int32 {
  backend_swapchain_height(id)
}

pub fn backend_swapchain_color_format(id : UInt64) -> @types.TextureFormat {
  match peek_native_swap(id) {
    Some(Wgpu(s)) => s.format
    Some(Vk(s)) =>
      if s.format == @vk.VK_FORMAT_B8G8R8A8_UNORM ||
        s.format == @vk.VK_FORMAT_B8G8R8A8_SRGB {
        @types.TextureFormat::BGRA8
      } else {
        @types.TextureFormat::RGBA8
      }
    None => @types.TextureFormat::BGRA8
  }
}

pub fn backend_swapchain_depth_format(id : UInt64) -> @types.TextureFormat {
  match peek_native_swap(id) {
    Some(Vk(s)) => s.depth_format
    Some(Wgpu(s)) => s.depth_format
    None => @types.TextureFormat::Depth32F
  }
}

pub fn backend_swapchain_has_depth(id : UInt64) -> Bool {
  match peek_native_swap(id) {
    Some(Vk(s)) => s.has_depth
    Some(Wgpu(s)) => s.has_depth
    None => false
  }
}

pub fn backend_swapchain_window(id : UInt64) -> UInt64 {
  match peek_native_swap(id) {
    Some(Vk(s)) => s.window_id
    Some(Wgpu(s)) => s.window_id
    None => (0 : UInt64)
  }
}

pub fn backend_swapchain_content_scale(id : UInt64) -> Double {
  match peek_vk_swap(id) {
    Some(s) => s.win.content_scale()
    None => (1.0 : Double)
  }
}

pub fn backend_swapchain_should_close(id : UInt64) -> Bool {
  match peek_vk_swap(id) {
    Some(s) => s.win.should_close()
    None => true
  }
}

pub fn backend_swapchain_set_title(id : UInt64, title : String) -> Unit {
  match peek_vk_swap(id) {
    Some(s) => s.win.set_title(title)
    None => ()
  }
}

pub fn backend_swapchain_set_fullscreen(id : UInt64, on : Bool) -> Unit {
  match peek_vk_swap(id) {
    Some(s) => {
      s.win.set_fullscreen(on)
      s.fullscreen = on
    }
    None => ()
  }
}

pub fn backend_swapchain_is_fullscreen(id : UInt64) -> Bool {
  match peek_vk_swap(id) {
    Some(s) => s.fullscreen
    None => false
  }
}

pub fn backend_swapchain_mouse_pos_a(id : UInt64) -> Double {
  match peek_vk_swap(id) {
    Some(s) => s.win.mouse_pos().0
    None => (0.0 : Double)
  }
}

pub fn backend_swapchain_mouse_pos_b(id : UInt64) -> Double {
  match peek_vk_swap(id) {
    Some(s) => s.win.mouse_pos().1
    None => (0.0 : Double)
  }
}

pub fn backend_swapchain_is_mouse_down(
  id : UInt64,
  button : @tycho_plat.MouseButton,
) -> Bool {
  match peek_vk_swap(id) {
    Some(s) => s.win.is_mouse_down(button)
    None => false
  }
}

pub fn backend_swapchain_poll_events(id : UInt64) -> Array[@tycho_plat.Event] {
  match peek_vk_swap(id) {
    Some(s) => s.win.poll_events()
    None => []
  }
}

pub fn backend_swapchain_set_cursor_mode(
  id : UInt64,
  mode : @tycho_plat.CursorMode,
) -> Unit {
  match peek_vk_swap(id) {
    Some(s) => s.win.set_cursor_mode(mode)
    None => ()
  }
}

pub fn backend_swapchain_set_cursor_shape(
  id : UInt64,
  shape : @tycho_plat.CursorShape,
) -> Unit {
  match peek_vk_swap(id) {
    Some(s) => s.win.set_cursor_shape(shape)
    None => ()
  }
}

pub fn backend_swapchain_clipboard_text(id : UInt64) -> String {
  match peek_vk_swap(id) {
    Some(s) => s.win.clipboard_text()
    None => ""
  }
}

pub fn backend_swapchain_set_clipboard_text(id : UInt64, text : String) -> Unit {
  match peek_vk_swap(id) {
    Some(s) => s.win.set_clipboard_text(text)
    None => ()
  }
}

pub fn backend_swapchain_wait_events(timeout_ms : Int32) -> Unit {
  @tycho_plat.wait_events(timeout_ms)
}

pub fn backend_swapchain_time() -> Double {
  @win.time()
}
