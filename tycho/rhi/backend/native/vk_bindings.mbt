// Vulkan backend — commands batch, descriptor-binding half.
//
// Bindings are recorded on the pipeline (slot -> buffer/texture) and flushed
// before the next draw or dispatch: one descriptor set is written per recorded
// frame and rebound while nothing changed, which mirrors the legacy backend
// without its per-slot change detection on the command side.
//
// Acceleration structures and bindless heaps are still reported as missing;
// they belong to the ray-query and bindless batches.

fn write_buffer_descriptor(
  d : VkDeviceState,
  set : @vk.VkDescriptorSet,
  binding : Int,
  kind : UInt32,
  buffer_id : UInt64,
  offset : Int,
  size : Int,
) -> Unit {
  match peek_vk_buffer(buffer_id) {
    Some(b) => {
      let info = @vk.VkDescriptorBufferInfo::new()
      info.set_buffer(b.buffer)
      info.set_offset(offset.to_uint64())
      info.set_range(size.to_uint64())
      let write = @vk.VkWriteDescriptorSet::new()
      write.set_dstSet(set)
      write.set_dstBinding(binding.reinterpret_as_uint())
      write.set_descriptorCount((1 : UInt32))
      write.set_descriptorType(kind)
      write.set_pBufferInfo(info)
      (d.dfn.vkUpdateDescriptorSets)(
        d.dev,
        (1 : UInt32),
        write,
        (0 : UInt32),
        @vk.VkCopyDescriptorSet::null(),
      )
      write.free()
      info.free()
    }
    None => set_error("descriptor write: unknown buffer id")
  }
}

fn write_image_descriptor(
  d : VkDeviceState,
  set : @vk.VkDescriptorSet,
  binding : Int,
  kind : UInt32,
  texture_id : UInt64,
  sampler_id : UInt64,
  layout : UInt32,
) -> Unit {
  match peek_vk_texture(texture_id) {
    Some(t) => {
      let info = @vk.VkDescriptorImageInfo::new()
      if sampler_id != (0 : UInt64) {
        match peek_vk_sampler(sampler_id) {
          Some(s) => info.set_sampler(s.sampler)
          None => set_error("descriptor write: unknown sampler id")
        }
      }
      // A sampled view names one aspect; the combined depth-stencil view is for
      // attachments only (see `sample_view`).
      info.set_imageView(
        match t.sample_view {
          Some(v) => v
          None => t.view
        },
      )
      info.set_imageLayout(layout)
      let write = @vk.VkWriteDescriptorSet::new()
      write.set_dstSet(set)
      write.set_dstBinding(binding.reinterpret_as_uint())
      write.set_descriptorCount((1 : UInt32))
      write.set_descriptorType(kind)
      write.set_pImageInfo(info)
      (d.dfn.vkUpdateDescriptorSets)(
        d.dev,
        (1 : UInt32),
        write,
        (0 : UInt32),
        @vk.VkCopyDescriptorSet::null(),
      )
      write.free()
      info.free()
    }
    None => set_error("descriptor write: unknown texture id")
  }
}

///|
// Frame slot for the per-frame binding state.
//
// `frame = -1` means the command buffer is not part of a swapchain frame loop
// (`begin_commands()` -- offscreen and staging work). `-1 % 2` is `-1` in
// MoonBit, and indexing the per-frame arrays with it panicked the moment a real
// caller (`tycho_2d`'s offscreen render) bound a pipeline. Such command buffers
// have no frame to be distinct from, so they share slot 0.
fn frame_slot(c : VkCmdState) -> Int {
  if c.frame < 0 {
    0
  } else {
    c.frame % MAX_FRAMES
  }
}

fn flush_bindings(c : VkCmdState) -> Unit {
  let pipe_id = match c.bound {
    Some(id) => id
    None => return
  }
  let pipe = match peek_vk_pipeline(pipe_id) {
    Some(p) => p
    None => return
  }
  let total = pipe.uniform_slots +
    pipe.texture_slots +
    pipe.storage_slots +
    pipe.storage_image_slots +
    pipe.accel_slots
  if total == 0 {
    return
  }
  let d = c.dev
  let f = frame_slot(c)
  if pipe.last_gen[f] != c.gen {
    pipe.last_gen[f] = c.gen
    pipe.set_cursor[f] = 0
    pipe.slot_dirty[f] = true
  }
  let dset = if pipe.slot_dirty[f] || pipe.set_cursor[f] == 0 {
    let cursor = pipe.set_cursor[f]
    if cursor >= pipe.frame_sets[f].length() {
      match alloc_pool_chunk(
        d,
        pipe.set_layout,
        pipe.uniform_slots,
        pipe.texture_slots,
        pipe.storage_slots,
        pipe.storage_image_slots,
        pipe.accel_slots,
        SETS_PER_FRAME,
      ) {
        Some((pool, sets)) => {
          pipe.pools.push(pool)
          for s in sets {
            pipe.frame_sets[f].push(s)
          }
        }
        None => return
      }
    }
    let set_handle = pipe.frame_sets[f][cursor]
    pipe.set_cursor[f] = cursor + 1
    pipe.slot_dirty[f] = false
    for i = 0; i < pipe.uniform_slots; i = i + 1 {
      match pipe.cur_uniforms[i] {
        Some((buffer_id, offset, size)) =>
          write_buffer_descriptor(
            d,
            set_handle,
            pipe.uniform_bindings[i],
            @vk.VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER,
            buffer_id,
            offset,
            size,
          )
        None => ()
      }
    }
    for i = 0; i < pipe.texture_slots; i = i + 1 {
      match pipe.cur_textures[i] {
        Some((texture_id, sampler_id)) =>
          write_image_descriptor(
            d,
            set_handle,
            pipe.texture_bindings[i],
            @vk.VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER,
            texture_id,
            sampler_id,
            @vk.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
          )
        None => ()
      }
    }
    for i = 0; i < pipe.storage_slots; i = i + 1 {
      match pipe.cur_storage[i] {
        Some((buffer_id, offset, size)) =>
          write_buffer_descriptor(
            d,
            set_handle,
            pipe.storage_bindings[i],
            @vk.VK_DESCRIPTOR_TYPE_STORAGE_BUFFER,
            buffer_id,
            offset,
            size,
          )
        None => ()
      }
    }
    for i = 0; i < pipe.storage_image_slots; i = i + 1 {
      match pipe.cur_storage_images[i] {
        Some(texture_id) =>
          write_image_descriptor(
            d,
            set_handle,
            pipe.storage_image_bindings[i],
            @vk.VK_DESCRIPTOR_TYPE_STORAGE_IMAGE,
            texture_id,
            (0 : UInt64),
            @vk.VK_IMAGE_LAYOUT_GENERAL,
          )
        None => ()
      }
    }
    set_handle
  } else {
    pipe.frame_sets[f][pipe.set_cursor[f] - 1]
  }
  let point = if pipe.compute {
    @vk.VK_PIPELINE_BIND_POINT_COMPUTE
  } else {
    @vk.VK_PIPELINE_BIND_POINT_GRAPHICS
  }
  (d.dfn.vkCmdBindDescriptorSets)(
    c.cmd,
    point,
    pipe.layout,
    (0 : UInt32),
    (1 : UInt32),
    FixedArray::make(1, dset),
    (0 : UInt32),
    FixedArray::make(0, (0 : UInt32)),
  )
}

fn mark_dirty(cmd_id : UInt64, pipe_id : UInt64) -> (VkCmdState, VkPipelineState)? {
  match (peek_vk_cmd(cmd_id), peek_vk_pipeline(pipe_id)) {
    (Some(c), Some(p)) => {
      p.slot_dirty[frame_slot(c)] = true
      c.bound = Some(pipe_id)
      Some((c, p))
    }
    _ => {
      set_error("bind: unknown command or pipeline id")
      None
    }
  }
}

// ---------------------------------------------------------------- ABI

pub fn backend_command_buffer_bind_uniform(
  cmd_id : UInt64,
  pipe_id : UInt64,
  slot : Int32,
  buffer_id : UInt64,
  offset : Int32,
  size : Int32,
) -> Unit {
  match mark_dirty(cmd_id, pipe_id) {
    Some((c, pipe)) =>
      if slot >= 0 && slot < pipe.uniform_slots {
        pipe.cur_uniforms[slot] = Some((buffer_id, offset, size))
        flush_bindings(c)
      } else {
        set_error("bind_uniform: slot \{slot} out of range")
      }
    None => ()
  }
}

pub fn backend_command_buffer_bind_storage(
  cmd_id : UInt64,
  pipe_id : UInt64,
  slot : Int32,
  buffer_id : UInt64,
  offset : Int32,
  size : Int32,
) -> Unit {
  match mark_dirty(cmd_id, pipe_id) {
    Some((c, pipe)) =>
      if slot >= 0 && slot < pipe.storage_slots {
        pipe.cur_storage[slot] = Some((buffer_id, offset, size))
        flush_bindings(c)
      } else {
        set_error("bind_storage: slot \{slot} out of range")
      }
    None => ()
  }
}

pub fn backend_command_buffer_bind_texture(
  cmd_id : UInt64,
  pipe_id : UInt64,
  slot : Int32,
  texture_id : UInt64,
  sampler_id : UInt64,
) -> Unit {
  match mark_dirty(cmd_id, pipe_id) {
    Some((c, pipe)) =>
      if slot >= 0 && slot < pipe.texture_slots {
        pipe.cur_textures[slot] = Some((texture_id, sampler_id))
        flush_bindings(c)
      } else {
        set_error("bind_texture: slot \{slot} out of range")
      }
    None => ()
  }
}

pub fn backend_command_buffer_bind_storage_image(
  cmd_id : UInt64,
  pipe_id : UInt64,
  slot : Int32,
  texture_id : UInt64,
) -> Unit {
  match mark_dirty(cmd_id, pipe_id) {
    Some((c, pipe)) =>
      if slot >= 0 && slot < pipe.storage_image_slots {
        pipe.cur_storage_images[slot] = Some(texture_id)
        flush_bindings(c)
      } else {
        set_error("bind_storage_image: slot \{slot} out of range")
      }
    None => ()
  }
}

pub fn backend_command_buffer_bind_accel_struct(
  _cmd_id : UInt64,
  _pipe_id : UInt64,
  _slot : Int32,
  _accel_id : UInt64,
) -> Unit {
  set_error("acceleration structures need the ray-query batch (not ported yet)")
}

pub fn backend_command_buffer_bind_bindless_heap(
  _cmd_id : UInt64,
  _pipe_id : UInt64,
  _heap_id : UInt64,
  _slot : Int32,
) -> Unit {
  set_error("bindless heaps need the bindless batch (not ported yet)")
}
