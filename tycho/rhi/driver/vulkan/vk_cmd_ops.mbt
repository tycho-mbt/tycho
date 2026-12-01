// Vulkan 1.3 command recording, offscreen command buffers, synchronization, and fences.

fn vk_begin_commands(dev_id : UInt64) -> UInt64 {
  match peek_vulkan(dev_id) {
    None => {
      set_error("begin_commands: unknown device id")
      (0 : UInt64)
    }
    Some(d) => {
      let ai = @vk.VkCommandBufferAllocateInfo::new()
      ai.set_commandPool(d.pool)
      ai.set_level(@vk.VK_COMMAND_BUFFER_LEVEL_PRIMARY)
      ai.set_commandBufferCount((1 : UInt32))
      let out = FixedArray::make(1, @vk.VkCommandBuffer::null())
      let r = (d.dfn.vkAllocateCommandBuffers)(d.dev, ai, out)
      ai.free()
      if r != 0 {
        set_error("vkAllocateCommandBuffers failed with code \{r}")
        return (0 : UInt64)
      }
      let bi = @vk.VkCommandBufferBeginInfo::new()
      bi.set_flags(@vk.VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT)
      let br = (d.dfn.vkBeginCommandBuffer)(out[0], bi)
      bi.free()
      if br != 0 {
        set_error("vkBeginCommandBuffer failed with code \{br}")
        return (0 : UInt64)
      }
      store_cmd(
        {
          s: None,
          dev: d,
          cmd: out[0],
          frame: -1,
          image_index: -1,
          in_pass: false,
          image_initialized: false,
          bound: None,
          gen: {
            d.cmd_gen = d.cmd_gen + (1 : UInt64)
            d.cmd_gen
          },
          active_colors: [],
          active_depth: None,
          render_w: 0,
          render_h: 0,
        },
      )
    }
  }
}

fn vk_end_commands(dev_id : UInt64, cmd_id : UInt64) -> Int32 {
  let c = match peek_vk_cmd(cmd_id) {
    Some(c) => c
    None => {
      set_error("end_commands: unknown command id")
      return (-1 : Int32)
    }
  }
  let d = c.dev
  match peek_vulkan(dev_id) {
    Some(owner) =>
      if owner.dev.as_ptr() != d.dev.as_ptr() {
        set_error("end_commands: command buffer belongs to another device")
        return (-1 : Int32)
      }
    None => {
      set_error("end_commands: unknown device id")
      return (-1 : Int32)
    }
  }
  if c.in_pass {
    vk_end_render_pass(cmd_id)
    c.in_pass = false
  }
  let er = (d.dfn.vkEndCommandBuffer)(c.cmd)
  if er != 0 {
    set_error("vkEndCommandBuffer failed with code \{er}")
    return er
  }
  let cmd_si = @vk.VkCommandBufferSubmitInfo::new()
  cmd_si.set_commandBuffer(c.cmd)
  let submit = @vk.VkSubmitInfo2::new()
  submit.set_commandBufferInfoCount((1 : UInt32))
  submit.set_pCommandBufferInfos(cmd_si)
  let sr = (d.dfn.vkQueueSubmit2)(
    d.queue,
    (1 : UInt32),
    submit,
    @vk.VkFence::null(),
  )
  submit.free()
  cmd_si.free()
  if sr != 0 {
    set_error("vkQueueSubmit2 failed with code \{sr}")
    return sr
  }
  let _ = mark_submitted(d)
  let _ = (d.dfn.vkDeviceWaitIdle)(d.dev)
  mark_idle(d)
  let held = FixedArray::make(1, c.cmd)
  (d.dfn.vkFreeCommandBuffers)(d.dev, d.pool, (1 : UInt32), held)
  let _ = remove_cmd(cmd_id)
  (0 : Int32)
}

fn vk_submit_commands(
  dev_id : UInt64,
  cmd_id : UInt64,
  fence_id : UInt64,
) -> Int32 {
  match (peek_vulkan(dev_id), peek_vk_cmd(cmd_id), peek_fence(fence_id)) {
    (Some(d), Some(c), Some(f)) => {
      let ended = (d.dfn.vkEndCommandBuffer)(c.cmd)
      if ended != 0 {
        set_error("vkEndCommandBuffer failed with code \{ended}")
        return (-1 : Int32)
      }
      let cmd_info = @vk.VkCommandBufferSubmitInfo::new()
      cmd_info.set_commandBuffer(c.cmd)
      let submit = @vk.VkSubmitInfo2::new()
      submit.set_commandBufferInfoCount((1 : UInt32))
      submit.set_pCommandBufferInfos(cmd_info)
      let r = (d.dfn.vkQueueSubmit2)(d.queue, (1 : UInt32), submit, f.fence)
      submit.free()
      cmd_info.free()
      if r != 0 {
        set_error("vkQueueSubmit2 failed with code \{r}")
        return (-1 : Int32)
      }
      f.submit_gen = mark_submitted(d)
      (0 : Int32)
    }
    _ => {
      set_error("submit_commands: unknown device, command or fence id")
      (-1 : Int32)
    }
  }
}

fn vk_create_fence(dev_id : UInt64, signaled : Bool) -> UInt64 {
  match peek_vulkan(dev_id) {
    Some(d) => {
      let ci = @vk.VkFenceCreateInfo::new()
      if signaled {
        ci.set_flags(@vk.VK_FENCE_CREATE_SIGNALED_BIT)
      }
      let out = FixedArray::make(1, @vk.VkFence::null())
      let r = (d.dfn.vkCreateFence)(
        d.dev,
        ci,
        @vk.VkAllocationCallbacks::null(),
        out,
      )
      ci.free()
      if r != 0 {
        set_error("vkCreateFence failed with code \{r}")
        (0 : UInt64)
      } else {
        store_fence({ d, fence: out[0], submit_gen: (0 : UInt64) })
      }
    }
    None => {
      set_error("create_fence: unknown device id")
      (0 : UInt64)
    }
  }
}

fn vk_fence_wait(id : UInt64) -> Unit {
  match peek_fence(id) {
    Some(f) => {
      let fences = FixedArray::make(1, f.fence)
      let _ = (f.d.dfn.vkWaitForFences)(
        f.d.dev,
        (1 : UInt32),
        fences,
        (1 : UInt32),
        (0xFFFFFFFFFFFFFFFF : UInt64),
      )
      mark_completed(f.d, f.submit_gen)
    }
    None => set_error("fence_wait: unknown fence id")
  }
}

fn vk_fence_reset(id : UInt64) -> Unit {
  match peek_fence(id) {
    Some(f) => {
      let fences = FixedArray::make(1, f.fence)
      let _ = (f.d.dfn.vkResetFences)(f.d.dev, (1 : UInt32), fences)
    }
    None => set_error("fence_reset: unknown fence id")
  }
}

fn vk_fence_destroy(id : UInt64) -> Unit {
  match remove_fence(id) {
    Some(f) =>
      (f.d.dfn.vkDestroyFence)(
        f.d.dev,
        f.fence,
        @vk.VkAllocationCallbacks::null(),
      )
    None => set_error("fence_destroy: unknown fence id")
  }
}

fn vk_cmd_bind_pipeline(cmd_id : UInt64, pipe_id : UInt64) -> Unit {
  match (peek_vk_cmd(cmd_id), peek_vk_pipeline(pipe_id)) {
    (Some(c), Some(pipe)) => {
      let point = if pipe.compute {
        @vk.VK_PIPELINE_BIND_POINT_COMPUTE
      } else {
        @vk.VK_PIPELINE_BIND_POINT_GRAPHICS
      }
      (c.dev.dfn.vkCmdBindPipeline)(c.cmd, point, pipe.pipeline)
      c.bound = Some(pipe_id)
      match pipe.stencil_ref {
        Some(reference) =>
          (c.dev.dfn.vkCmdSetStencilReference)(
            c.cmd,
            @vk.VK_STENCIL_FACE_FRONT_AND_BACK,
            reference,
          )
        None => ()
      }
      flush_bindings(c)
    }
    _ => set_error("bind_pipeline: unknown command or pipeline id")
  }
}

fn vk_cmd_bind_vertex(
  cmd_id : UInt64,
  slot : Int32,
  buffer_id : UInt64,
  offset : Int32,
) -> Unit {
  match (peek_vk_cmd(cmd_id), peek_vk_buffer(buffer_id)) {
    (Some(c), Some(b)) => {
      let buffers = FixedArray::make(1, b.buffer)
      let offsets = FixedArray::make(1, offset.to_uint64())
      (c.dev.dfn.vkCmdBindVertexBuffers)(
        c.cmd,
        slot.reinterpret_as_uint(),
        (1 : UInt32),
        buffers,
        offsets,
      )
    }
    _ => set_error("bind_vertex: unknown command or buffer id")
  }
}

fn vk_cmd_bind_index(
  cmd_id : UInt64,
  buffer_id : UInt64,
  index_type : @types.IndexType,
  offset : Int32,
) -> Unit {
  match (peek_vk_cmd(cmd_id), peek_vk_buffer(buffer_id)) {
    (Some(c), Some(b)) => {
      let vk_type = match index_type {
        @types.IndexType::Uint16 => @vk.VK_INDEX_TYPE_UINT16
        @types.IndexType::Uint32 => @vk.VK_INDEX_TYPE_UINT32
      }
      (c.dev.dfn.vkCmdBindIndexBuffer)(
        c.cmd,
        b.buffer,
        offset.to_uint64(),
        vk_type,
      )
    }
    _ => set_error("bind_index: unknown command or buffer id")
  }
}

fn vk_cmd_set_viewport(
  cmd_id : UInt64,
  x : Float,
  y : Float,
  width : Float,
  height : Float,
) -> Unit {
  match peek_vk_cmd(cmd_id) {
    Some(c) => {
      let vp = @vk.VkViewport::new()
      vp.set_x(x)
      vp.set_y(y)
      vp.set_width(width)
      vp.set_height(height)
      vp.set_minDepth((0.0 : Float))
      vp.set_maxDepth((1.0 : Float))
      (c.dev.dfn.vkCmdSetViewport)(c.cmd, (0 : UInt32), (1 : UInt32), vp)
      vp.free()
    }
    None => set_error("set_viewport: unknown command id")
  }
}

fn vk_cmd_set_scissor(
  cmd_id : UInt64,
  x : Int32,
  y : Int32,
  width : Int32,
  height : Int32,
) -> Unit {
  match peek_vk_cmd(cmd_id) {
    Some(c) => {
      let (max_w, max_h) = render_extent(c)
      let (cx, cy, cw, ch) = clamp_scissor(x, y, width, height, max_w, max_h)
      let offset = @vk.VkOffset2D::new()
      offset.set_x(cx)
      offset.set_y(cy)
      let extent = @vk.VkExtent2D::new()
      extent.set_width(cw.reinterpret_as_uint())
      extent.set_height(ch.reinterpret_as_uint())
      let rect = @vk.VkRect2D::new()
      rect.set_offset(offset)
      rect.set_extent(extent)
      (c.dev.dfn.vkCmdSetScissor)(c.cmd, (0 : UInt32), (1 : UInt32), rect)
      offset.free()
      extent.free()
      rect.free()
    }
    None => set_error("set_scissor: unknown command id")
  }
}

fn vk_cmd_set_stencil_reference(cmd_id : UInt64, reference : Int32) -> Unit {
  match peek_vk_cmd(cmd_id) {
    Some(c) =>
      (c.dev.dfn.vkCmdSetStencilReference)(
        c.cmd,
        @vk.VK_STENCIL_FACE_FRONT_AND_BACK,
        reference.reinterpret_as_uint(),
      )
    None => set_error("set_stencil_reference: unknown command id")
  }
}

fn vk_cmd_draw(cmd_id : UInt64, vertices : Int32, instances : Int32) -> Unit {
  match peek_vk_cmd(cmd_id) {
    Some(c) =>
      (c.dev.dfn.vkCmdDraw)(
        c.cmd,
        vertices.reinterpret_as_uint(),
        instances.reinterpret_as_uint(),
        (0 : UInt32),
        (0 : UInt32),
      )
    None => set_error("draw: unknown command id")
  }
}

fn vk_cmd_draw_instanced(
  cmd_id : UInt64,
  vertices : Int32,
  instances : Int32,
  first_vertex : Int32,
  first_instance : Int32,
) -> Unit {
  match peek_vk_cmd(cmd_id) {
    Some(c) =>
      (c.dev.dfn.vkCmdDraw)(
        c.cmd,
        vertices.reinterpret_as_uint(),
        instances.reinterpret_as_uint(),
        first_vertex.reinterpret_as_uint(),
        first_instance.reinterpret_as_uint(),
      )
    None => set_error("draw_instanced: unknown command id")
  }
}

fn vk_cmd_draw_indexed_full(
  cmd_id : UInt64,
  indices : Int32,
  instances : Int32,
  first_index : Int32,
  vertex_offset : Int32,
  first_instance : Int32,
) -> Unit {
  match peek_vk_cmd(cmd_id) {
    Some(c) =>
      (c.dev.dfn.vkCmdDrawIndexed)(
        c.cmd,
        indices.reinterpret_as_uint(),
        instances.reinterpret_as_uint(),
        first_index.reinterpret_as_uint(),
        vertex_offset,
        first_instance.reinterpret_as_uint(),
      )
    None => set_error("draw_indexed_full: unknown command id")
  }
}

fn vk_cmd_draw_indirect(
  cmd_id : UInt64,
  buffer_id : UInt64,
  draw_count : Int32,
  offset : Int32,
  stride : Int32,
) -> Unit {
  let eff_stride = if stride <= 0 { (16 : Int32) } else { stride }
  match (peek_vk_cmd(cmd_id), peek_vk_buffer(buffer_id)) {
    (Some(c), Some(b)) =>
      (c.dev.dfn.vkCmdDrawIndirect)(
        c.cmd,
        b.buffer,
        offset.to_uint64(),
        draw_count.reinterpret_as_uint(),
        eff_stride.reinterpret_as_uint(),
      )
    _ => set_error("draw_indirect: unknown command or buffer id")
  }
}

fn vk_cmd_draw_indexed_indirect(
  cmd_id : UInt64,
  buffer_id : UInt64,
  draw_count : Int32,
  offset : Int32,
  stride : Int32,
) -> Unit {
  let eff_stride = if stride <= 0 { (20 : Int32) } else { stride }
  match (peek_vk_cmd(cmd_id), peek_vk_buffer(buffer_id)) {
    (Some(c), Some(b)) =>
      (c.dev.dfn.vkCmdDrawIndexedIndirect)(
        c.cmd,
        b.buffer,
        offset.to_uint64(),
        draw_count.reinterpret_as_uint(),
        eff_stride.reinterpret_as_uint(),
      )
    _ => set_error("draw_indexed_indirect: unknown command or buffer id")
  }
}

fn vk_cmd_draw_indirect_count(
  cmd_id : UInt64,
  buffer_id : UInt64,
  count_buffer_id : UInt64,
  max_draw_count : Int32,
  offset : Int32,
  count_offset : Int32,
  stride : Int32,
) -> Unit {
  let eff_stride = if stride <= 0 { (16 : Int32) } else { stride }
  match (
    peek_vk_cmd(cmd_id),
    peek_vk_buffer(buffer_id),
    peek_vk_buffer(count_buffer_id),
  ) {
    (Some(c), Some(b), Some(cb)) =>
      (c.dev.dfn.vkCmdDrawIndirectCount)(
        c.cmd,
        b.buffer,
        offset.to_uint64(),
        cb.buffer,
        count_offset.to_uint64(),
        max_draw_count.reinterpret_as_uint(),
        eff_stride.reinterpret_as_uint(),
      )
    _ => set_error("draw_indirect_count: unknown command or buffer id")
  }
}

fn vk_cmd_draw_indexed_indirect_count(
  cmd_id : UInt64,
  buffer_id : UInt64,
  count_buffer_id : UInt64,
  max_draw_count : Int32,
  offset : Int32,
  count_offset : Int32,
  stride : Int32,
) -> Unit {
  let eff_stride = if stride <= 0 { (20 : Int32) } else { stride }
  match (
    peek_vk_cmd(cmd_id),
    peek_vk_buffer(buffer_id),
    peek_vk_buffer(count_buffer_id),
  ) {
    (Some(c), Some(b), Some(cb)) =>
      (c.dev.dfn.vkCmdDrawIndexedIndirectCount)(
        c.cmd,
        b.buffer,
        offset.to_uint64(),
        cb.buffer,
        count_offset.to_uint64(),
        max_draw_count.reinterpret_as_uint(),
        eff_stride.reinterpret_as_uint(),
      )
    _ => set_error("draw_indexed_indirect_count: unknown command or buffer id")
  }
}

fn vk_cmd_dispatch(cmd_id : UInt64, x : Int32, y : Int32, z : Int32) -> Unit {
  match peek_vk_cmd(cmd_id) {
    Some(c) =>
      (c.dev.dfn.vkCmdDispatch)(
        c.cmd,
        x.reinterpret_as_uint(),
        y.reinterpret_as_uint(),
        z.reinterpret_as_uint(),
      )
    None => set_error("dispatch: unknown command id")
  }
}

fn vk_cmd_dispatch_indirect(
  cmd_id : UInt64,
  buffer_id : UInt64,
  offset : Int32,
) -> Unit {
  match (peek_vk_cmd(cmd_id), peek_vk_buffer(buffer_id)) {
    (Some(c), Some(b)) =>
      (c.dev.dfn.vkCmdDispatchIndirect)(c.cmd, b.buffer, offset.to_uint64())
    _ => set_error("dispatch_indirect: unknown command or buffer id")
  }
}

fn vk_cmd_copy_buffer(
  cmd_id : UInt64,
  src_id : UInt64,
  dst_id : UInt64,
  size : Int32,
) -> Unit {
  match (peek_vk_cmd(cmd_id), peek_vk_buffer(src_id), peek_vk_buffer(dst_id)) {
    (Some(c), Some(src), Some(dst)) => {
      let region = @vk.VkBufferCopy::new()
      region.set_size(size.to_uint64())
      (c.dev.dfn.vkCmdCopyBuffer)(
        c.cmd,
        src.buffer,
        dst.buffer,
        (1 : UInt32),
        region,
      )
      region.free()
    }
    _ => set_error("copy_buffer: unknown command or buffer id")
  }
}

fn vk_cmd_barrier(cmd_id : UInt64) -> Unit {
  match peek_vk_cmd(cmd_id) {
    Some(c) => {
      let barrier = @vk.VkMemoryBarrier2::new()
      barrier.set_srcStageMask(
        @vk.VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT |
        @vk.VK_PIPELINE_STAGE_2_COLOR_ATTACHMENT_OUTPUT_BIT,
      )
      barrier.set_srcAccessMask(
        @vk.VK_ACCESS_2_SHADER_WRITE_BIT |
        @vk.VK_ACCESS_2_COLOR_ATTACHMENT_WRITE_BIT,
      )
      barrier.set_dstStageMask(
        @vk.VK_PIPELINE_STAGE_2_ALL_TRANSFER_BIT |
        @vk.VK_PIPELINE_STAGE_2_DRAW_INDIRECT_BIT |
        @vk.VK_PIPELINE_STAGE_2_VERTEX_SHADER_BIT |
        @vk.VK_PIPELINE_STAGE_2_FRAGMENT_SHADER_BIT |
        @vk.VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT,
      )
      barrier.set_dstAccessMask(
        @vk.VK_ACCESS_2_TRANSFER_READ_BIT |
        @vk.VK_ACCESS_2_INDIRECT_COMMAND_READ_BIT |
        @vk.VK_ACCESS_2_SHADER_READ_BIT |
        @vk.VK_ACCESS_2_UNIFORM_READ_BIT,
      )
      let dep = @vk.VkDependencyInfo::new()
      dep.set_memoryBarrierCount((1 : UInt32))
      dep.set_pMemoryBarriers(barrier)
      (c.dev.dfn.vkCmdPipelineBarrier2)(c.cmd, dep)
      dep.free()
      barrier.free()
    }
    None => set_error("barrier: unknown command id")
  }
}

fn vk_cmd_transition_for_compute(cmd_id : UInt64, texture_id : UInt64) -> Unit {
  match (peek_vk_cmd(cmd_id), peek_vk_texture(texture_id)) {
    (Some(c), Some(t)) => {
      image_barrier_mips(
        c.dev,
        c.cmd,
        t.image,
        t.aspect,
        0,
        t.mip_levels,
        @vk.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT,
        @vk.VK_ACCESS_2_SHADER_READ_BIT,
        @vk.VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT,
        @vk.VK_ACCESS_2_SHADER_READ_BIT | @vk.VK_ACCESS_2_SHADER_WRITE_BIT,
        t.layout,
        @vk.VK_IMAGE_LAYOUT_GENERAL,
        t.layers,
      )
      t.layout = @vk.VK_IMAGE_LAYOUT_GENERAL
    }
    _ => set_error("transition_for_compute: unknown command or texture id")
  }
}

fn vk_cmd_transition_for_sampling(
  cmd_id : UInt64,
  texture_id : UInt64,
) -> Unit {
  match (peek_vk_cmd(cmd_id), peek_vk_texture(texture_id)) {
    (Some(c), Some(t)) => {
      image_barrier_mips(
        c.dev,
        c.cmd,
        t.image,
        t.aspect,
        0,
        t.mip_levels,
        @vk.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT,
        @vk.VK_ACCESS_2_MEMORY_WRITE_BIT,
        @vk.VK_PIPELINE_STAGE_2_FRAGMENT_SHADER_BIT |
        @vk.VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT,
        @vk.VK_ACCESS_2_SHADER_READ_BIT,
        t.layout,
        @vk.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
        t.layers,
      )
      t.layout = @vk.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL
    }
    _ => set_error("transition_for_sampling: unknown command or texture id")
  }
}
