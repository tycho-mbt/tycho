// Vulkan backend — buffer / allocator batch.
//
// Buffers are carved out of `SubAllocator` blocks (see `allocator.mbt`) instead
// of one `vkAllocateMemory` per buffer, so the allocator statistics the RHI
// exposes are real. Host-visible locations (`CpuToGpu`, `GpuToCpu`) are mapped
// once per block and written through the mapped pointer; `GpuOnly` goes through
// a one-shot staging copy on the device's shared command pool.

priv struct VkBufferState {
  d : VkDeviceState
  buffer : @vk.VkBuffer
  alloc : MemAlloc
  size : Int
}

// Buffers are owned by the device that created them, so the table carries the
// kind exactly like the device and swapchain tables do.
priv enum NativeBuffer {
  Vk(VkBufferState)
  Wgpu(WgpuBufferState)
}

let g_buffers : Ref[Array[NativeBuffer?]] = Ref([])

fn store_buffer(state : VkBufferState) -> UInt64 {
  g_buffers.val.push(Some(NativeBuffer::Vk(state)))
  g_buffers.val.length().to_uint64()
}

fn store_wgpu_buffer(state : WgpuBufferState) -> UInt64 {
  g_buffers.val.push(Some(NativeBuffer::Wgpu(state)))
  g_buffers.val.length().to_uint64()
}

fn peek_native_buffer(id : UInt64) -> NativeBuffer? {
  let index = id.to_int() - 1
  if index < 0 || index >= g_buffers.val.length() {
    None
  } else {
    g_buffers.val[index]
  }
}

fn peek_vk_buffer(id : UInt64) -> VkBufferState? {
  match peek_native_buffer(id) {
    Some(Vk(state)) => Some(state)
    Some(Wgpu(_)) => {
      set_error(
        "buffer \{id} belongs to a webgpu device: this entry point is Vulkan-only so far",
      )
      None
    }
    None => None
  }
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
  match peek_native_buffer(id) {
    Some(Vk(b)) => destroy_vk_buffer(b, id)
    Some(Wgpu(b)) => {
      destroy_wgpu_buffer(b)
      g_buffers.val[id.to_int() - 1] = None
    }
    None => set_error("buffer destroy: unknown buffer id")
  }
}

fn destroy_vk_buffer(b : VkBufferState, id : UInt64) -> Unit {
  (b.d.dfn.vkDestroyBuffer)(b.d.dev, b.buffer, @vk.VkAllocationCallbacks::null())
  b.d.alloc.free(b.alloc)
  g_buffers.val[id.to_int() - 1] = None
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

// ---------------------------------------------------------------- ABI

pub fn backend_device_create_buffer(
  dev : UInt64,
  size : Int32,
  kind : @types.BufferKind,
) -> UInt64 {
  backend_device_create_buffer_usage(
    dev,
    size,
    @types.BufferUsage::from_kind(kind),
    @types.MemoryLocation::CpuToGpu,
  )
}

pub fn backend_device_create_buffer_with(
  dev : UInt64,
  size : Int32,
  kind : @types.BufferKind,
  location : @types.MemoryLocation,
) -> UInt64 {
  backend_device_create_buffer_usage(
    dev,
    size,
    @types.BufferUsage::from_kind(kind),
    location,
  )
}

pub fn backend_device_create_buffer_usage(
  dev : UInt64,
  size : Int32,
  usage : @types.BufferUsage,
  location : @types.MemoryLocation,
) -> UInt64 {
  match peek_native(dev) {
    Some(Vulkan(d)) => create_buffer_impl(d, size, usage, location)
    Some(Wgpu(state)) => create_wgpu_buffer(state, size, usage)
    None => {
      set_error("backend_device_create_buffer: unknown device id")
      (0 : UInt64)
    }
  }
}

pub fn backend_buffer_size(id : UInt64) -> Int32 {
  match peek_native_buffer(id) {
    Some(Vk(b)) => b.size
    Some(Wgpu(b)) => b.size
    None => (0 : Int32)
  }
}

pub fn backend_buffer_upload_bytes(
  id : UInt64,
  data : Bytes,
  offset : Int32,
  count : Int32,
) -> Int32 {
  match peek_native_buffer(id) {
    Some(Wgpu(b)) => upload_wgpu_bytes(b, data, offset, count)
    _ => upload_bytes_impl(id, data, offset, count)
  }
}

pub fn backend_buffer_upload_floats(
  id : UInt64,
  data : FixedArray[Float],
  offset : Int32,
  count : Int32,
) -> Int32 {
  let n = if count < 0 { data.length() } else { count }
  match peek_native_buffer(id) {
    Some(Wgpu(b)) => upload_wgpu_floats(b, data, offset, n)
    _ => upload_ptr(id, @vk.float_ptr(data), n * 4, offset)
  }
}

pub fn backend_buffer_upload_uint32(
  id : UInt64,
  data : FixedArray[UInt32],
  offset : Int32,
  count : Int32,
) -> Int32 {
  let n = if count < 0 { data.length() } else { count }
  match peek_native_buffer(id) {
    Some(Wgpu(b)) => upload_wgpu_bytes(b, wgpu_pack_uint32(data, n), offset, n * 4)
    _ => upload_ptr(id, @vk.uint32_ptr(data), n * 4, offset)
  }
}

pub fn backend_buffer_upload_uint16(
  id : UInt64,
  data : FixedArray[UInt16],
  offset : Int32,
  count : Int32,
) -> Int32 {
  let n = if count < 0 { data.length() } else { count }
  match peek_native_buffer(id) {
    Some(Wgpu(b)) => upload_wgpu_bytes(b, wgpu_pack_uint16(data, n), offset, n * 2)
    _ => {
      let packed = uint16_bytes(data, n)
      upload_bytes_impl(id, packed, offset, n * 2)
    }
  }
}

pub fn backend_buffer_upload_mat4(id : UInt64, value : @tycho_math.Mat4, offset : Int32) -> Int32 {
  match peek_native_buffer(id) {
    Some(Wgpu(b)) => upload_wgpu_bytes(b, wgpu_pack_mat4(value), offset, 64)
    _ => {
      let cols = value.to_cols_array()
      upload_ptr(id, @vk.float_ptr(cols), 64, offset)
    }
  }
}

pub fn backend_buffer_download(id : UInt64, out : FixedArray[Bytes]) -> Int32 {
  match peek_native_buffer(id) {
    Some(Wgpu(_)) => {
      // The bound wgpu ABI has no buffer readback; the legacy backend answered
      // the same way rather than handing back an empty buffer.
      set_error("buffer readback is not implemented on the WebGPU backend yet")
      return (-1 : Int32)
    }
    _ => ()
  }
  match peek_vk_buffer(id) {
    Some(b) =>
      match read_buffer(b) {
        Some(bytes) => {
          if out.length() > 0 {
            out[0] = bytes
          }
          (0 : Int32)
        }
        None => (-1 : Int32)
      }
    None => {
      set_error("backend_buffer_download: unknown buffer id")
      (-1 : Int32)
    }
  }
}

pub fn backend_buffer_destroy(id : UInt64) -> Unit {
  destroy_buffer(id)
}
