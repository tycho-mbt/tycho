// Vulkan backend — commands batch, recording half.
//
// Implements the command-buffer entry points that do not touch descriptor sets:
// pipeline/vertex/index binding, viewport/scissor, push constants, draws,
// dispatches, barriers, buffer copies, texture transitions, explicit queue
// submit and fences. Together with the swapchain batch this is enough to draw
// into a presented image.
//
// Descriptor bindings (`bind_uniform` / `bind_texture` / `bind_storage` /
// `bind_storage_image` / `bind_accel_struct` / `bind_bindless_heap`) and the
// offscreen `render_pass` wrappers stay with the second half of this batch.

priv struct VkFenceState {
  d : VkDeviceState
  fence : @vk.VkFence
}

let g_fences : Ref[Array[VkFenceState?]] = Ref([])

fn store_fence(state : VkFenceState) -> UInt64 {
  g_fences.val.push(Some(state))
  g_fences.val.length().to_uint64()
}

fn peek_fence(id : UInt64) -> VkFenceState? {
  let index = id.to_int() - 1
  if index < 0 || index >= g_fences.val.length() {
    None
  } else {
    g_fences.val[index]
  }
}

// ---------------------------------------------------------------- state

fn render_extent(c : VkCmdState) -> (Int, Int) {
  (c.render_w, c.render_h)
}

fn clamp_scissor(
  x : Int,
  y : Int,
  w : Int,
  h : Int,
  max_w : Int,
  max_h : Int,
) -> (Int, Int, Int, Int) {
  if w <= 0 || h <= 0 {
    let cx = if max_w > 0 && x > max_w {
      max_w
    } else if x < 0 {
      0
    } else {
      x
    }
    let cy = if max_h > 0 && y > max_h {
      max_h
    } else if y < 0 {
      0
    } else {
      y
    }
    return (cx, cy, 0, 0)
  }
  let x0 = if x < 0 { 0 } else { x }
  let y0 = if y < 0 { 0 } else { y }
  let x1_raw = if x > 0 && w > 0x7FFFFFFF - x { 0x7FFFFFFF } else { x + w }
  let y1_raw = if y > 0 && h > 0x7FFFFFFF - y { 0x7FFFFFFF } else { y + h }
  let x1 = if max_w > 0 && x1_raw > max_w { max_w } else { x1_raw }
  let y1 = if max_h > 0 && y1_raw > max_h { max_h } else { y1_raw }
  let cx = if max_w > 0 && x0 > max_w { max_w } else { x0 }
  let cy = if max_h > 0 && y0 > max_h { max_h } else { y0 }
  let cw = if x1 > cx { x1 - cx } else { 0 }
  let ch = if y1 > cy { y1 - cy } else { 0 }
  (cx, cy, cw, ch)
}

// ---------------------------------------------------------------- recording

pub fn backend_command_buffer_bind_pipeline(cmd_id : UInt64, pipe_id : UInt64) -> Unit {
  match peek_native_cmd(cmd_id) {
    Some(Wgpu(c)) => {
      wgpu_bind_pipeline(c, pipe_id)
      return
    }
    _ => ()
  }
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

pub fn backend_command_buffer_bind_vertex(
  cmd_id : UInt64,
  slot : Int32,
  buffer_id : UInt64,
  offset : Int32,
) -> Unit {
  match peek_native_cmd(cmd_id) {
    Some(Wgpu(c)) => {
      wgpu_bind_vertex(c, slot, buffer_id, offset)
      return
    }
    _ => ()
  }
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

pub fn backend_command_buffer_bind_index(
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

pub fn backend_command_buffer_set_viewport(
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

pub fn backend_command_buffer_set_scissor(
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

pub fn backend_command_buffer_set_stencil_reference(
  cmd_id : UInt64,
  reference : Int32,
) -> Unit {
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

fn push_constants(
  cmd_id : UInt64,
  pipe_id : UInt64,
  ptr : UInt64,
  bytes : Int,
  offset : Int32,
) -> Unit {
  match (peek_vk_cmd(cmd_id), peek_vk_pipeline(pipe_id)) {
    (Some(c), Some(pipe)) =>
      (c.dev.dfn.vkCmdPushConstants)(
        c.cmd,
        pipe.layout,
        pipe.stage_flags,
        offset.reinterpret_as_uint(),
        bytes.reinterpret_as_uint(),
        ptr,
      )
    _ => set_error("push_constants: unknown command or pipeline id")
  }
}

pub fn backend_command_buffer_push_constants_bytes(
  cmd_id : UInt64,
  pipe_id : UInt64,
  data : Bytes,
  offset : Int32,
) -> Unit {
  push_constants(cmd_id, pipe_id, @vk.bytes_ptr(data), data.length(), offset)
}

pub fn backend_command_buffer_push_constants_floats(
  cmd_id : UInt64,
  pipe_id : UInt64,
  data : FixedArray[Float],
  offset : Int32,
) -> Unit {
  push_constants(cmd_id, pipe_id, @vk.float_ptr(data), data.length() * 4, offset)
}

pub fn backend_command_buffer_push_constants_mat4(
  cmd_id : UInt64,
  pipe_id : UInt64,
  value : @tycho_math.Mat4,
  offset : Int32,
) -> Unit {
  let columns = value.to_cols_array()
  push_constants(cmd_id, pipe_id, @vk.float_ptr(columns), 64, offset)
}

pub fn backend_command_buffer_draw(cmd_id : UInt64, vertices : Int32, instances : Int32) -> Unit {
  match peek_native_cmd(cmd_id) {
    Some(Wgpu(c)) => {
      wgpu_draw(c, vertices, instances)
      return
    }
    _ => ()
  }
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

pub fn backend_command_buffer_draw_instanced(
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

pub fn backend_command_buffer_draw_indexed(cmd_id : UInt64, indices : Int32, instances : Int32) -> Unit {
  backend_command_buffer_draw_indexed_full(cmd_id, indices, instances, 0, 0, 0)
}

pub fn backend_command_buffer_draw_indexed_full(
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

pub fn backend_command_buffer_draw_indirect(
  cmd_id : UInt64,
  buffer_id : UInt64,
  draw_count : Int32,
  offset : Int32,
  stride : Int32,
) -> Unit {
  match (peek_vk_cmd(cmd_id), peek_vk_buffer(buffer_id)) {
    (Some(c), Some(b)) =>
      (c.dev.dfn.vkCmdDrawIndirect)(
        c.cmd,
        b.buffer,
        offset.to_uint64(),
        draw_count.reinterpret_as_uint(),
        stride.reinterpret_as_uint(),
      )
    _ => set_error("draw_indirect: unknown command or buffer id")
  }
}

pub fn backend_command_buffer_draw_indexed_indirect(
  cmd_id : UInt64,
  buffer_id : UInt64,
  draw_count : Int32,
  offset : Int32,
  stride : Int32,
) -> Unit {
  match (peek_vk_cmd(cmd_id), peek_vk_buffer(buffer_id)) {
    (Some(c), Some(b)) =>
      (c.dev.dfn.vkCmdDrawIndexedIndirect)(
        c.cmd,
        b.buffer,
        offset.to_uint64(),
        draw_count.reinterpret_as_uint(),
        stride.reinterpret_as_uint(),
      )
    _ => set_error("draw_indexed_indirect: unknown command or buffer id")
  }
}

pub fn backend_command_buffer_draw_indirect_count(
  cmd_id : UInt64,
  buffer_id : UInt64,
  count_buffer_id : UInt64,
  max_draw_count : Int32,
  offset : Int32,
  count_offset : Int32,
  stride : Int32,
) -> Unit {
  match (peek_vk_cmd(cmd_id), peek_vk_buffer(buffer_id), peek_vk_buffer(count_buffer_id)) {
    (Some(c), Some(b), Some(cb)) =>
      (c.dev.dfn.vkCmdDrawIndirectCount)(
        c.cmd,
        b.buffer,
        offset.to_uint64(),
        cb.buffer,
        count_offset.to_uint64(),
        max_draw_count.reinterpret_as_uint(),
        stride.reinterpret_as_uint(),
      )
    _ => set_error("draw_indirect_count: unknown command or buffer id")
  }
}

pub fn backend_command_buffer_draw_indexed_indirect_count(
  cmd_id : UInt64,
  buffer_id : UInt64,
  count_buffer_id : UInt64,
  max_draw_count : Int32,
  offset : Int32,
  count_offset : Int32,
  stride : Int32,
) -> Unit {
  match (peek_vk_cmd(cmd_id), peek_vk_buffer(buffer_id), peek_vk_buffer(count_buffer_id)) {
    (Some(c), Some(b), Some(cb)) =>
      (c.dev.dfn.vkCmdDrawIndexedIndirectCount)(
        c.cmd,
        b.buffer,
        offset.to_uint64(),
        cb.buffer,
        count_offset.to_uint64(),
        max_draw_count.reinterpret_as_uint(),
        stride.reinterpret_as_uint(),
      )
    _ => set_error("draw_indexed_indirect_count: unknown command or buffer id")
  }
}

pub fn backend_command_buffer_dispatch(cmd_id : UInt64, x : Int32, y : Int32, z : Int32) -> Unit {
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

pub fn backend_command_buffer_dispatch_indirect(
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

pub fn backend_command_buffer_copy_buffer(
  cmd_id : UInt64,
  src_id : UInt64,
  dst_id : UInt64,
  size : Int32,
) -> Unit {
  match (peek_vk_cmd(cmd_id), peek_vk_buffer(src_id), peek_vk_buffer(dst_id)) {
    (Some(c), Some(src), Some(dst)) => {
      let region = @vk.VkBufferCopy::new()
      region.set_size(size.to_uint64())
      (c.dev.dfn.vkCmdCopyBuffer)(c.cmd, src.buffer, dst.buffer, (1 : UInt32), region)
      region.free()
    }
    _ => set_error("copy_buffer: unknown command or buffer id")
  }
}

pub fn backend_command_buffer_barrier(cmd_id : UInt64) -> Unit {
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

pub fn backend_command_buffer_transition_for_compute(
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

pub fn backend_command_buffer_transition_for_sampling(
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

pub fn backend_command_buffer_first_error(cmd_id : UInt64) -> String? {
  match peek_vk_cmd(cmd_id) {
    Some(_) => None
    None => Some("unknown command id")
  }
}

pub fn backend_command_buffer_frame_slot(cmd_id : UInt64) -> Int32 {
  match peek_vk_cmd(cmd_id) {
    Some(c) => c.frame
    None => (-1 : Int32)
  }
}

// ---------------------------------------------------------------- queue

pub fn backend_device_create_fence(dev : UInt64, signaled : Bool) -> UInt64 {
  match peek_vulkan(dev) {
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
        store_fence({ d, fence: out[0] })
      }
    }
    None => {
      set_error("create_fence: unknown device id")
      (0 : UInt64)
    }
  }
}

pub fn backend_device_submit_commands(
  dev : UInt64,
  cmd_id : UInt64,
  fence_id : UInt64,
) -> Int32 {
  match (peek_vulkan(dev), peek_vk_cmd(cmd_id), peek_fence(fence_id)) {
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
      (0 : Int32)
    }
    _ => {
      set_error("submit_commands: unknown device, command or fence id")
      (-1 : Int32)
    }
  }
}

pub fn backend_fence_wait(id : UInt64) -> Unit {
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
    }
    None => set_error("fence_wait: unknown fence id")
  }
}

pub fn backend_fence_reset(id : UInt64) -> Unit {
  match peek_fence(id) {
    Some(f) => {
      let fences = FixedArray::make(1, f.fence)
      let _ = (f.d.dfn.vkResetFences)(f.d.dev, (1 : UInt32), fences)
    }
    None => set_error("fence_reset: unknown fence id")
  }
}

pub fn backend_fence_destroy(id : UInt64) -> Unit {
  match peek_fence(id) {
    Some(f) => {
      (f.d.dfn.vkDestroyFence)(
        f.d.dev,
        f.fence,
        @vk.VkAllocationCallbacks::null(),
      )
      g_fences.val[id.to_int() - 1] = None
    }
    None => set_error("fence_destroy: unknown fence id")
  }
}
