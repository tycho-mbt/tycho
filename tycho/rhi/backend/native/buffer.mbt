// Vulkan backend — buffer / allocator batch.
//
// Buffers are carved out of `SubAllocator` blocks (see `allocator.mbt`) instead
// of one `vkAllocateMemory` per buffer, so the allocator statistics the RHI
// exposes are real. Host-visible locations (`CpuToGpu`, `GpuToCpu`) are mapped
// once per block and written through the mapped pointer; `GpuOnly` goes through
// a one-shot staging copy on the device's shared command pool.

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
