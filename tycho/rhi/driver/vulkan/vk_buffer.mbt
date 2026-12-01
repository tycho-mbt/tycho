// Vulkan buffers: sub-allocated, with host-visible writes and one-shot
// staging copies for GpuOnly. The kind enum, the table, the peek views and the
// ABI dispatch stay in `buffer.mbt`.

priv struct VkBufferState {
  d : VkDeviceState
  buffer : @vk.VkBuffer
  alloc : MemAlloc
  size : Int
}


fn vk_buffer_usage(
  usage : @types.BufferUsage,
  location : @types.MemoryLocation,
) -> UInt32 {
  let mut flags = (0 : UInt32)
  if usage.contains(@types.BufferUsage::vertex()) {
    flags = flags | @vk.VK_BUFFER_USAGE_VERTEX_BUFFER_BIT
  }
  if usage.contains(@types.BufferUsage::index()) {
    flags = flags | @vk.VK_BUFFER_USAGE_INDEX_BUFFER_BIT
  }
  if usage.contains(@types.BufferUsage::uniform()) {
    flags = flags | @vk.VK_BUFFER_USAGE_UNIFORM_BUFFER_BIT
  }
  if usage.contains(@types.BufferUsage::storage()) {
    flags = flags | @vk.VK_BUFFER_USAGE_STORAGE_BUFFER_BIT
  }
  if usage.contains(@types.BufferUsage::indirect()) {
    flags = flags | @vk.VK_BUFFER_USAGE_INDIRECT_BUFFER_BIT
  }
  if usage.contains(@types.BufferUsage::copy_src()) {
    flags = flags | @vk.VK_BUFFER_USAGE_TRANSFER_SRC_BIT
  }
  if usage.contains(@types.BufferUsage::copy_dst()) {
    flags = flags | @vk.VK_BUFFER_USAGE_TRANSFER_DST_BIT
  }
  if location == @types.MemoryLocation::GpuOnly {
    flags = flags | @vk.VK_BUFFER_USAGE_TRANSFER_DST_BIT |
      @vk.VK_BUFFER_USAGE_TRANSFER_SRC_BIT
  }
  flags
}

fn create_buffer_impl(
  d : VkDeviceState,
  size : Int,
  usage : @types.BufferUsage,
  location : @types.MemoryLocation,
) -> UInt64 {
  if size <= 0 {
    set_error("buffer size must be positive (got \{size})")
    return 0
  }
  let na = @vk.VkAllocationCallbacks::null()
  let flags = vk_buffer_usage(usage, location)
  if flags == (0 : UInt32) {
    set_error("buffer usage must request at least one role")
    return 0
  }
  let bci = @vk.VkBufferCreateInfo::new()
  bci.set_size(size.to_uint64())
  bci.set_usage(flags)
  bci.set_sharingMode(@vk.VK_SHARING_MODE_EXCLUSIVE)
  let buf_out = FixedArray::make(1, @vk.VkBuffer::null())
  let br = (d.dfn.vkCreateBuffer)(d.dev, bci, na, buf_out)
  bci.free()
  if br != 0 {
    set_error("vkCreateBuffer failed with code \{br}")
    return 0
  }
  let buffer = buf_out[0]
  let req = @vk.VkMemoryRequirements::new()
  (d.dfn.vkGetBufferMemoryRequirements)(d.dev, buffer, req)
  let host_visible = location != @types.MemoryLocation::GpuOnly
  let want = if host_visible {
    @vk.VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT |
    @vk.VK_MEMORY_PROPERTY_HOST_COHERENT_BIT
  } else {
    @vk.VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT
  }
  let alloc = match d.alloc.alloc(req, want, host_visible, false) {
    Some(a) => a
    None => {
      req.free()
      (d.dfn.vkDestroyBuffer)(d.dev, buffer, na)
      return 0
    }
  }
  req.free()
  let bind = (d.dfn.vkBindBufferMemory)(d.dev, buffer, alloc.memory, alloc.offset)
  if bind != 0 {
    set_error("vkBindBufferMemory failed with code \{bind}")
    d.alloc.free(alloc)
    (d.dfn.vkDestroyBuffer)(d.dev, buffer, na)
    return 0
  }
  store_buffer({ d, buffer, alloc, size })
}

// ---------------------------------------------------------------- transfers

fn one_time_begin(d : VkDeviceState) -> @vk.VkCommandBuffer? {
  let cbai = @vk.VkCommandBufferAllocateInfo::new()
  cbai.set_commandPool(d.pool)
  cbai.set_level(@vk.VK_COMMAND_BUFFER_LEVEL_PRIMARY)
  cbai.set_commandBufferCount((1 : UInt32))
  let out = FixedArray::make(1, @vk.VkCommandBuffer::null())
  let ar = (d.dfn.vkAllocateCommandBuffers)(d.dev, cbai, out)
  cbai.free()
  if ar != 0 {
    set_error("vkAllocateCommandBuffers failed with code \{ar}")
    return None
  }
  let cbi = @vk.VkCommandBufferBeginInfo::new()
  cbi.set_flags(@vk.VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT)
  let br = (d.dfn.vkBeginCommandBuffer)(out[0], cbi)
  cbi.free()
  if br != 0 {
    set_error("vkBeginCommandBuffer failed with code \{br}")
    return None
  }
  Some(out[0])
}

fn one_time_end(d : VkDeviceState, cmd : @vk.VkCommandBuffer) -> Unit {
  let er = (d.dfn.vkEndCommandBuffer)(cmd)
  if er != 0 {
    set_error("vkEndCommandBuffer failed with code \{er}")
  } else {
    let cmd_si = @vk.VkCommandBufferSubmitInfo::new()
    cmd_si.set_commandBuffer(cmd)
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
    } else {
      let _ = (d.dfn.vkQueueWaitIdle)(d.queue)
      mark_idle(d)
    }
  }
  (d.dfn.vkFreeCommandBuffers)(
    d.dev,
    d.pool,
    (1 : UInt32),
    FixedArray::make(1, cmd),
  )
}

fn copy_buffer(
  d : VkDeviceState,
  src : @vk.VkBuffer,
  dst : @vk.VkBuffer,
  size : Int,
  src_offset : UInt64,
  dst_offset : UInt64,
) -> Bool {
  match one_time_begin(d) {
    Some(cmd) => {
      let region = @vk.VkBufferCopy::new()
      region.set_srcOffset(src_offset)
      region.set_dstOffset(dst_offset)
      region.set_size(size.to_uint64())
      (d.dfn.vkCmdCopyBuffer)(cmd, src, dst, (1 : UInt32), region)
      region.free()
      one_time_end(d, cmd)
      true
    }
    None => false
  }
}

fn upload_ptr(id : UInt64, src_ptr : UInt64, byte_len : Int, offset : Int) -> Int32 {
  match peek_vk_buffer(id) {
    None => {
      set_error("buffer upload: unknown buffer id")
      (-1 : Int32)
    }
    Some(b) => {
      if offset < 0 || byte_len < 0 || offset + byte_len > b.size {
        set_error(
          "upload range [\{offset}, \{offset + byte_len}) exceeds buffer capacity \{b.size}",
        )
        return (-1 : Int32)
      }
      if byte_len == 0 {
        return 0
      }
      if b.alloc.mapped != (0 : UInt64) {
        @vk.memcpy_ptr(b.alloc.mapped + offset.to_uint64(), src_ptr, byte_len)
        (0 : Int32)
      } else {
        // GPU-only buffer: stage through a host-visible copy.
        let staging = create_buffer_impl(
          b.d,
          byte_len,
          @types.BufferUsage::copy_src(),
          @types.MemoryLocation::CpuToGpu,
        )
        if staging == (0 : UInt64) {
          return (-1 : Int32)
        }
        match peek_vk_buffer(staging) {
          Some(s) => {
            @vk.memcpy_ptr(s.alloc.mapped, src_ptr, byte_len)
            let ok = copy_buffer(
              b.d,
              s.buffer,
              b.buffer,
              byte_len,
              (0 : UInt64),
              offset.to_uint64(),
            )
            destroy_buffer(staging)
            if ok { 0 } else { (-1 : Int32) }
          }
          None => (-1 : Int32)
        }
      }
    }
  }
}

fn upload_bytes_impl(id : UInt64, data : Bytes, offset : Int, count : Int) -> Int32 {
  let n = if count < 0 { data.length() } else { count }
  upload_ptr(id, @vk.bytes_ptr(data), n, offset)
}

fn uint16_bytes(data : FixedArray[UInt16], count : Int) -> Bytes {
  Bytes::makei(count * 2, fn(i) {
    let value = data[i / 2].to_int()
    (((value >> ((i % 2) * 8)) & 0xFF) : Int).to_byte()
  })
}

fn destroy_buffer(id : UInt64) -> Unit {
  match remove_buffer(id) {
    Some(b) => {
      (b.d.dfn.vkDestroyBuffer)(
        b.d.dev,
        b.buffer,
        @vk.VkAllocationCallbacks::null(),
      )
      b.d.alloc.free(b.alloc)
    }
    None => set_error("buffer destroy: unknown buffer id")
  }
}

///|
/// User-facing destroy: defers the Vulkan handle + memory release while
/// submitted GPU work may still reference it. Internal staging buffers keep
/// using the immediate `destroy_buffer` because their copies are waited on.
fn destroy_buffer_deferred(id : UInt64) -> Unit {
  match remove_buffer(id) {
    Some(b) =>
      defer_or_run(b.d, fn() {
        (b.d.dfn.vkDestroyBuffer)(
          b.d.dev,
          b.buffer,
          @vk.VkAllocationCallbacks::null(),
        )
        b.d.alloc.free(b.alloc)
      })
    None => set_error("buffer destroy: unknown buffer id")
  }
}

fn read_buffer(b : VkBufferState) -> Bytes? {
  if b.size == 0 {
    return Some(b"")
  }
  if b.alloc.mapped != (0 : UInt64) {
    let out = FixedArray::make(b.size, (0 : Byte))
    @vk.memcpy_ptr(@vk.byte_ptr(out), b.alloc.mapped, b.size)
    return Some(Bytes::from_array(out[:]))
  }
  let staging = create_buffer_impl(
    b.d,
    b.size,
    @types.BufferUsage::copy_dst(),
    @types.MemoryLocation::GpuToCpu,
  )
  if staging == (0 : UInt64) {
    return None
  }
  match peek_vk_buffer(staging) {
    None => {
      destroy_buffer(staging)
      None
    }
    Some(s) => {
      if !copy_buffer(b.d, b.buffer, s.buffer, b.size, (0 : UInt64), (0 : UInt64)) {
        destroy_buffer(staging)
        return None
      }
      let out = FixedArray::make(b.size, (0 : Byte))
      @vk.memcpy_ptr(@vk.byte_ptr(out), s.alloc.mapped, b.size)
      destroy_buffer(staging)
      Some(Bytes::from_array(out[:]))
    }
  }
}

