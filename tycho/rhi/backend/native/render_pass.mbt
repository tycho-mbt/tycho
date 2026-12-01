// Vulkan backend — offscreen render pass and blit (commands batch, final piece).
//
// Dynamic rendering again: `begin_render_pass` transitions every attachment from
// its tracked layout, opens a rendering scope sized by the first attachment and
// records the cleared/loaded attachments; `end_render_pass` closes the scope and
// moves the attachments to `SHADER_READ_ONLY_OPTIMAL` so the result can be
// sampled or blitted right away.
//
// `blit_texture` / `blit_to_swapchain` cover the "render offscreen, then present"
// path and unlock `Swapchain::present_texture`.

fn vk_store_op(op : @types.StoreOp) -> UInt32 {
  match op {
    @types.StoreOp::Store => @vk.VK_ATTACHMENT_STORE_OP_STORE
    @types.StoreOp::DontCare => @vk.VK_ATTACHMENT_STORE_OP_DONT_CARE
  }
}

pub fn backend_command_buffer_begin_render_pass(
  cmd_id : UInt64,
  colors : Array[@types.RenderTargetDesc],
  depth : @types.DepthTargetDesc,
) -> Int32 {
  match peek_native_cmd(cmd_id) {
    Some(Wgpu(c)) => {
      if colors.length() != 1 {
        set_error("the WebGPU backend binds exactly one colour target so far")
        return (-1 : Int32)
      }
      let color = colors[0]
      let target = match peek_native_texture(color.texture) {
        Some(Wgpu(t)) => t.tex
        _ => {
          set_error("begin_render_pass: a non-WebGPU texture in a WebGPU pass")
          return (-1 : Int32)
        }
      }
      let resolve : @wgpu.Texture? = match color.resolve_texture {
        Some(id) =>
          match peek_native_texture(id) {
            Some(Wgpu(t)) => Some(t.tex)
            _ => None
          }
        None => None
      }
      // A null handle is how the core spells "this pass has no depth attachment".
      let depth : (@wgpu.Texture, @types.LoadOp, Float)? = if depth.texture == (0 : UInt64) {
        None
      } else {
        match peek_native_texture(depth.texture) {
          Some(Wgpu(t)) => Some((t.tex, depth.load_op, depth.clear_depth))
          _ => None
        }
      }
      wgpu_begin_pass_on(c, target, color.load_op, color.clear_color, depth, resolve)
      return (0 : Int32)
    }
    _ => ()
  }
  let c = match peek_vk_cmd(cmd_id) {
    Some(c) => c
    None => {
      set_error("begin_render_pass: unknown command id")
      return (-1 : Int32)
    }
  }
  let has_depth = depth.texture != (0 : UInt64)
  if colors.length() == 0 && !has_depth {
    set_error("begin_render_pass needs at least one color or depth target")
    return (-1 : Int32)
  }
  let d = c.dev
  let mut width = 1
  let mut height = 1
  for target in colors {
    match peek_vk_texture(target.texture) {
      Some(t) => {
        width = t.width
        height = t.height
        image_barrier_mips(
          d,
          c.cmd,
          t.image,
          @vk.VK_IMAGE_ASPECT_COLOR_BIT,
          0,
          t.mip_levels,
          @vk.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT,
          @vk.VK_ACCESS_2_SHADER_READ_BIT |
          @vk.VK_ACCESS_2_COLOR_ATTACHMENT_WRITE_BIT,
          @vk.VK_PIPELINE_STAGE_2_COLOR_ATTACHMENT_OUTPUT_BIT,
          @vk.VK_ACCESS_2_COLOR_ATTACHMENT_WRITE_BIT |
          @vk.VK_ACCESS_2_COLOR_ATTACHMENT_READ_BIT,
          t.layout,
          @vk.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL,
          t.layers,
        )
        t.layout = @vk.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL
        match target.resolve_texture {
          Some(resolve_id) =>
            match peek_vk_texture(resolve_id) {
              Some(r) => {
                image_barrier_mips(
                  d,
                  c.cmd,
                  r.image,
                  @vk.VK_IMAGE_ASPECT_COLOR_BIT,
                  0,
                  r.mip_levels,
                  @vk.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT,
                  @vk.VK_ACCESS_2_SHADER_READ_BIT |
                  @vk.VK_ACCESS_2_COLOR_ATTACHMENT_WRITE_BIT,
                  @vk.VK_PIPELINE_STAGE_2_COLOR_ATTACHMENT_OUTPUT_BIT,
                  @vk.VK_ACCESS_2_COLOR_ATTACHMENT_WRITE_BIT,
                  r.layout,
                  @vk.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL,
                  r.layers,
                )
                r.layout = @vk.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL
              }
              None => set_error("begin_render_pass: unknown resolve texture")
            }
          None => ()
        }
      }
      None => set_error("begin_render_pass: unknown colour target")
    }
  }
  let mut depth_texture : VkTextureState? = None
  if has_depth {
    match peek_vk_texture(depth.texture) {
      Some(t) => {
        if colors.length() == 0 {
          width = t.width
          height = t.height
        }
        image_barrier_mips(
          d,
          c.cmd,
          t.image,
          t.aspect,
          0,
          t.mip_levels,
          @vk.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT,
          @vk.VK_ACCESS_2_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT |
          @vk.VK_ACCESS_2_SHADER_READ_BIT,
          @vk.VK_PIPELINE_STAGE_2_EARLY_FRAGMENT_TESTS_BIT |
          @vk.VK_PIPELINE_STAGE_2_LATE_FRAGMENT_TESTS_BIT,
          @vk.VK_ACCESS_2_DEPTH_STENCIL_ATTACHMENT_READ_BIT |
          @vk.VK_ACCESS_2_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT,
          t.layout,
          @vk.VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL,
          t.layers,
        )
        t.layout = @vk.VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL
        depth_texture = Some(t)
      }
      None => set_error("begin_render_pass: unknown depth target")
    }
  }

  let attachments = @vk.VkRenderingAttachmentInfo::array(colors.length())
  let clear_value = @vk.VkClearValue::new()
  for i = 0; i < colors.length(); i = i + 1 {
    let target = colors[i]
    clear_value.set_color_rgba(
      target.clear_color.r,
      target.clear_color.g,
      target.clear_color.b,
      target.clear_color.a,
    )
    match peek_vk_texture(target.texture) {
      Some(t) => {
        attachments.set_imageView_at(i, t.view)
        attachments.set_imageLayout_at(i, @vk.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL)
        attachments.set_loadOp_at(i, vk_load_op(target.load_op))
        attachments.set_storeOp_at(i, vk_store_op(target.store_op))
        attachments.set_clearValue_at(i, clear_value)
        match target.resolve_texture {
          Some(resolve_id) =>
            match peek_vk_texture(resolve_id) {
              Some(r) => {
                attachments.set_resolveMode_at(i, @vk.VK_RESOLVE_MODE_AVERAGE_BIT)
                attachments.set_resolveImageView_at(i, r.view)
                attachments.set_resolveImageLayout_at(
                  i,
                  @vk.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL,
                )
              }
              None => ()
            }
          None => ()
        }
      }
      None => ()
    }
  }
  let extent = @vk.VkExtent2D::new()
  extent.set_width(width.reinterpret_as_uint())
  extent.set_height(height.reinterpret_as_uint())
  let area = @vk.VkRect2D::new()
  area.set_extent(extent)
  let rendering = @vk.VkRenderingInfo::new()
  rendering.set_renderArea(area)
  rendering.set_layerCount((1 : UInt32))
  rendering.set_colorAttachmentCount(colors.length().reinterpret_as_uint())
  if colors.length() > 0 {
    rendering.set_pColorAttachments(attachments)
  }
  let depth_attachment = @vk.VkRenderingAttachmentInfo::new()
  let stencil_attachment = @vk.VkRenderingAttachmentInfo::new()
  match depth_texture {
    Some(t) => {
      clear_value.set_depth_stencil(
        depth.clear_depth,
        depth.clear_stencil.reinterpret_as_uint(),
      )
      depth_attachment.set_imageView(t.view)
      depth_attachment.set_imageLayout(
        @vk.VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL,
      )
      depth_attachment.set_loadOp(vk_load_op(depth.load_op))
      depth_attachment.set_storeOp(vk_store_op(depth.store_op))
      depth_attachment.set_clearValue(clear_value)
      rendering.set_pDepthAttachment(depth_attachment)
      if t.format == @types.TextureFormat::Depth24Stencil8 {
        stencil_attachment.set_imageView(t.view)
        stencil_attachment.set_imageLayout(
          @vk.VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL,
        )
        stencil_attachment.set_loadOp(vk_load_op(depth.stencil_load_op))
        stencil_attachment.set_storeOp(vk_store_op(depth.stencil_store_op))
        stencil_attachment.set_clearValue(clear_value)
        rendering.set_pStencilAttachment(stencil_attachment)
      }
    }
    None => ()
  }
  (d.dfn.vkCmdBeginRendering)(c.cmd, rendering)
  extent.free()
  area.free()
  clear_value.free()
  attachments.free()
  depth_attachment.free()
  stencil_attachment.free()
  rendering.free()
  set_viewport_scissor(d, c.cmd, width, height)
  c.active_colors = colors
  c.active_depth = if has_depth { Some(depth) } else { None }
  c.render_w = width
  c.render_h = height
  (0 : Int32)
}

pub fn backend_command_buffer_end_render_pass(cmd_id : UInt64) -> Unit {
  match peek_native_cmd(cmd_id) {
    Some(Wgpu(c)) => {
      wgpu_end_pass(c)
      return
    }
    _ => ()
  }
  let c = match peek_vk_cmd(cmd_id) {
    Some(c) => c
    None => {
      set_error("end_render_pass: unknown command id")
      return
    }
  }
  let d = c.dev
  (d.dfn.vkCmdEndRendering)(c.cmd)
  for target in c.active_colors {
    match peek_vk_texture(target.texture) {
      Some(t) => {
        if t.samples == @types.SampleCount::X1 {
          image_barrier_mips(
            d,
            c.cmd,
            t.image,
            @vk.VK_IMAGE_ASPECT_COLOR_BIT,
            0,
            t.mip_levels,
            @vk.VK_PIPELINE_STAGE_2_COLOR_ATTACHMENT_OUTPUT_BIT,
            @vk.VK_ACCESS_2_COLOR_ATTACHMENT_WRITE_BIT,
            @vk.VK_PIPELINE_STAGE_2_FRAGMENT_SHADER_BIT |
            @vk.VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT |
            @vk.VK_PIPELINE_STAGE_2_ALL_TRANSFER_BIT,
            @vk.VK_ACCESS_2_SHADER_READ_BIT | @vk.VK_ACCESS_2_TRANSFER_READ_BIT,
            @vk.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL,
            @vk.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
            t.layers,
          )
          t.layout = @vk.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL
        }
      }
      None => ()
    }
  }
  // A resolved MSAA pass leaves its resolve target behind in COLOR_ATTACHMENT
  // layout. `begin_render_pass` moved it there (it is a rendering attachment in
  // its own right), but the loop above deliberately skips anything with
  // samples > 1, and the resolve target is precisely the image the next pass
  // samples. `3d/hello` renders HDR into an MSAA attachment, resolves it, then
  // tonemaps from it -- without this barrier the sample read a store-time layout
  // the driver had never been told about, which Vulkan only rejects at draw time.
  for target in c.active_colors {
    match target.resolve_texture {
      Some(resolve_id) =>
        match peek_vk_texture(resolve_id) {
          Some(r) => {
            image_barrier_mips(
              d,
              c.cmd,
              r.image,
              @vk.VK_IMAGE_ASPECT_COLOR_BIT,
              0,
              r.mip_levels,
              @vk.VK_PIPELINE_STAGE_2_COLOR_ATTACHMENT_OUTPUT_BIT,
              @vk.VK_ACCESS_2_COLOR_ATTACHMENT_WRITE_BIT,
              @vk.VK_PIPELINE_STAGE_2_FRAGMENT_SHADER_BIT |
              @vk.VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT |
              @vk.VK_PIPELINE_STAGE_2_ALL_TRANSFER_BIT,
              @vk.VK_ACCESS_2_SHADER_READ_BIT | @vk.VK_ACCESS_2_TRANSFER_READ_BIT,
              r.layout,
              @vk.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
              r.layers,
            )
            r.layout = @vk.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL
          }
          None => ()
        }
      None => ()
    }
  }
  match c.active_depth {
    Some(depth) =>
      if depth.store_op == @types.StoreOp::Store {
        match peek_vk_texture(depth.texture) {
          Some(t) => {
            image_barrier_mips(
              d,
              c.cmd,
              t.image,
              t.aspect,
              0,
              t.mip_levels,
              @vk.VK_PIPELINE_STAGE_2_EARLY_FRAGMENT_TESTS_BIT |
              @vk.VK_PIPELINE_STAGE_2_LATE_FRAGMENT_TESTS_BIT,
              @vk.VK_ACCESS_2_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT,
              @vk.VK_PIPELINE_STAGE_2_FRAGMENT_SHADER_BIT |
              @vk.VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT,
              @vk.VK_ACCESS_2_SHADER_READ_BIT,
              @vk.VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL,
              @vk.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
              t.layers,
            )
            t.layout = @vk.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL
          }
          None => ()
        }
      }
    None => ()
  }
  c.active_colors = []
  c.active_depth = None
  // The pass is over: nothing sizes itself from it until the next begin.
  c.render_w = 0
  c.render_h = 0
}

fn blit_images(
  c : VkCmdState,
  src : VkTextureState,
  dst_image : @vk.VkImage,
  dst_width : Int,
  dst_height : Int,
  dst_aspect : UInt32,
  dst_layout_before : UInt32,
  filter : @types.Filter,
) -> Unit {
  let d = c.dev
  image_barrier_mips(
    d,
    c.cmd,
    src.image,
    src.aspect,
    0,
    src.mip_levels,
    @vk.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT,
    @vk.VK_ACCESS_2_MEMORY_WRITE_BIT,
    @vk.VK_PIPELINE_STAGE_2_ALL_TRANSFER_BIT,
    @vk.VK_ACCESS_2_TRANSFER_READ_BIT,
    src.layout,
    @vk.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
    src.layers,
  )
  image_barrier_mips(
    d,
    c.cmd,
    dst_image,
    dst_aspect,
    0,
    1,
    @vk.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT,
    @vk.VK_ACCESS_2_SHADER_READ_BIT | @vk.VK_ACCESS_2_COLOR_ATTACHMENT_WRITE_BIT,
    @vk.VK_PIPELINE_STAGE_2_ALL_TRANSFER_BIT,
    @vk.VK_ACCESS_2_TRANSFER_WRITE_BIT,
    dst_layout_before,
    @vk.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
    1,
  )
  let src_sub = @vk.VkImageSubresourceLayers::new()
  src_sub.set_aspectMask(src.aspect)
  src_sub.set_layerCount((1 : UInt32))
  let dst_sub = @vk.VkImageSubresourceLayers::new()
  dst_sub.set_aspectMask(dst_aspect)
  dst_sub.set_layerCount((1 : UInt32))
  let blit = @vk.VkImageBlit::new()
  blit.set_srcSubresource(src_sub)
  blit.set_dstSubresource(dst_sub)
  blit.set_srcOffsets(blit_offsets(src.width, src.height))
  blit.set_dstOffsets(blit_offsets(dst_width, dst_height))
  (d.dfn.vkCmdBlitImage)(
    c.cmd,
    src.image,
    @vk.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
    dst_image,
    @vk.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
    (1 : UInt32),
    blit,
    match filter {
      @types.Filter::Nearest => @vk.VK_FILTER_NEAREST
      @types.Filter::Linear => @vk.VK_FILTER_LINEAR
    },
  )
  src_sub.free()
  dst_sub.free()
  blit.free()
  let src_restore = if src.layout == @vk.VK_IMAGE_LAYOUT_UNDEFINED {
    @vk.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL
  } else {
    src.layout
  }
  image_barrier_mips(
    d,
    c.cmd,
    src.image,
    src.aspect,
    0,
    src.mip_levels,
    @vk.VK_PIPELINE_STAGE_2_ALL_TRANSFER_BIT,
    @vk.VK_ACCESS_2_TRANSFER_READ_BIT,
    @vk.VK_PIPELINE_STAGE_2_FRAGMENT_SHADER_BIT |
    @vk.VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT,
    @vk.VK_ACCESS_2_SHADER_READ_BIT,
    @vk.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
    src_restore,
    src.layers,
  )
  src.layout = src_restore
}

pub fn backend_command_buffer_blit_texture(
  cmd_id : UInt64,
  src_id : UInt64,
  dst_id : UInt64,
  filter : @types.Filter,
) -> Unit {
  match (peek_vk_cmd(cmd_id), peek_vk_texture(src_id), peek_vk_texture(dst_id)) {
    (Some(c), Some(src), Some(dst)) => {
      blit_images(
        c,
        src,
        dst.image,
        dst.width,
        dst.height,
        dst.aspect,
        dst.layout,
        filter,
      )
      let d = c.dev
      image_barrier_mips(
        d,
        c.cmd,
        dst.image,
        dst.aspect,
        0,
        dst.mip_levels,
        @vk.VK_PIPELINE_STAGE_2_ALL_TRANSFER_BIT,
        @vk.VK_ACCESS_2_TRANSFER_WRITE_BIT,
        @vk.VK_PIPELINE_STAGE_2_FRAGMENT_SHADER_BIT |
        @vk.VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT,
        @vk.VK_ACCESS_2_SHADER_READ_BIT,
        @vk.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
        @vk.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
        dst.layers,
      )
      dst.layout = @vk.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL
    }
    _ => set_error("blit_texture: unknown command or texture id")
  }
}

pub fn backend_command_buffer_blit_to_swapchain(
  cmd_id : UInt64,
  src_id : UInt64,
  swap_id : UInt64,
) -> Unit {
  match (peek_vk_cmd(cmd_id), peek_vk_texture(src_id), peek_vk_swap(swap_id)) {
    (Some(c), Some(src), Some(s)) => {
      let d = c.dev
      let dst_image = s.images[s.image_index]
      blit_images(
        c,
        src,
        dst_image,
        s.width,
        s.height,
        @vk.VK_IMAGE_ASPECT_COLOR_BIT,
        @vk.VK_IMAGE_LAYOUT_UNDEFINED,
        @types.Filter::Linear,
      )
      image_barrier_mips(
        d,
        c.cmd,
        dst_image,
        @vk.VK_IMAGE_ASPECT_COLOR_BIT,
        0,
        1,
        @vk.VK_PIPELINE_STAGE_2_ALL_TRANSFER_BIT,
        @vk.VK_ACCESS_2_TRANSFER_WRITE_BIT,
        @vk.VK_PIPELINE_STAGE_2_COLOR_ATTACHMENT_OUTPUT_BIT,
        @vk.VK_ACCESS_2_COLOR_ATTACHMENT_WRITE_BIT,
        @vk.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
        @vk.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL,
        1,
      )
      c.image_initialized = true
    }
    _ => set_error("blit_to_swapchain: unknown command, texture or swapchain id")
  }
}

pub fn backend_swapchain_present_texture(swap_id : UInt64, texture_id : UInt64) -> Int32 {
  let cmd_id = backend_swapchain_begin_frame_commands(swap_id)
  if cmd_id == (0 : UInt64) {
    set_error("present_texture: could not begin a frame")
    return (-1 : Int32)
  }
  backend_command_buffer_blit_to_swapchain(cmd_id, texture_id, swap_id)
  backend_swapchain_end_frame(swap_id, cmd_id)
}
