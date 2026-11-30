// Native backend — WebGPU buffer batch.
//
// wgpu owns buffer memory, so there is no allocator here and every upload goes
// through `Buffer::write` rather than a mapped pointer. `Buffer::download` has no
// counterpart in the bound wgpu ABI (the legacy backend answered
// BackendUnsupported for it too), so readback stays a Vulkan-only capability and
// the entry point says so instead of returning an empty buffer.

priv struct WgpuBufferState {
  buffer : @wgpu.Buffer
  size : Int
}

fn wgpu_buffer_usage(usage : @types.BufferUsage) -> @wgpu.BufferUsage {
  let mut out = @wgpu.BufferUsage::none()
  if usage.contains(@types.BufferUsage::vertex()) {
    out = out.combine(@wgpu.BufferUsage::vertex())
  }
  if usage.contains(@types.BufferUsage::index()) {
    out = out.combine(@wgpu.BufferUsage::index())
  }
  if usage.contains(@types.BufferUsage::uniform()) {
    out = out.combine(@wgpu.BufferUsage::uniform())
  }
  if usage.contains(@types.BufferUsage::storage()) {
    out = out.combine(@wgpu.BufferUsage::storage())
  }
  if usage.contains(@types.BufferUsage::indirect()) {
    out = out.combine(@wgpu.BufferUsage::indirect())
  }
  if usage.contains(@types.BufferUsage::copy_src()) {
    out = out.combine(@wgpu.BufferUsage::copy_src())
  }
  if usage.contains(@types.BufferUsage::copy_dst()) {
    out = out.combine(@wgpu.BufferUsage::copy_dst())
  }
  out
}

fn create_wgpu_buffer(
  state : WgpuDeviceState,
  size : Int,
  usage : @types.BufferUsage,
) -> UInt64 {
  let buffer = try {
    state.device.create_buffer(size, usage=wgpu_buffer_usage(usage))
  } catch {
    e => {
      set_error(wgpu_error_text("creating the WebGPU buffer", e))
      return (0 : UInt64)
    }
  }
  store_wgpu_buffer({ buffer, size })
}

fn upload_wgpu_bytes(
  state : WgpuBufferState,
  data : Bytes,
  offset : Int,
  count : Int,
) -> Int32 {
  let n = if count < 0 { data.length() } else { count }
  if n < 0 || n > data.length() {
    set_error("a buffer upload of \{n} bytes exceeds the \{data.length()}-byte payload")
    return (-1 : Int32)
  }
  if offset < 0 || offset + n > state.size {
    set_error("the buffer upload exceeds the buffer size")
    return (-1 : Int32)
  }
  // Bytes has no zero-copy view, so a partial upload is copied out first.
  let payload = if n == data.length() {
    data
  } else {
    Bytes::makei(n, fn(i) { data[i] })
  }
  try {
    state.buffer.write(payload, offset=offset)
  } catch {
    e => {
      set_error(wgpu_error_text("uploading into the WebGPU buffer", e))
      return (-1 : Int32)
    }
  }
  (0 : Int32)
}

fn upload_wgpu_floats(
  state : WgpuBufferState,
  data : FixedArray[Float],
  offset : Int,
  count : Int,
) -> Int32 {
  let n = if count < 0 { data.length() } else { count }
  if n < 0 || n > data.length() {
    set_error("a float upload of \{n} elements exceeds the \{data.length()}-element payload")
    return (-1 : Int32)
  }
  if offset < 0 || offset + n * 4 > state.size {
    set_error("the float upload exceeds the buffer size")
    return (-1 : Int32)
  }
  let payload = if n == data.length() {
    data
  } else {
    FixedArray::makei(n, fn(i) { data[i] })
  }
  try {
    state.buffer.write_floats(payload, offset=offset)
  } catch {
    e => {
      set_error(wgpu_error_text("uploading floats into the WebGPU buffer", e))
      return (-1 : Int32)
    }
  }
  (0 : Int32)
}

fn destroy_wgpu_buffer(state : WgpuBufferState) -> Unit {
  state.buffer.destroy()
}

// wgpu writes take Bytes, so the typed uploads pack little-endian first. The
// Vulkan path can point straight at the array; this one cannot.

fn wgpu_pack_uint16(data : FixedArray[UInt16], n : Int) -> Bytes {
  Bytes::makei(n * 2, fn(i) {
    let element = data[i / 2]
    if i % 2 == 0 { (element & 0xFF).to_byte() } else { (element >> 8).to_byte() }
  })
}

fn wgpu_pack_uint32(data : FixedArray[UInt32], n : Int) -> Bytes {
  Bytes::makei(n * 4, fn(i) {
    let element = data[i / 4]
    (element >> ((i % 4) * 8)).to_byte()
  })
}

fn wgpu_pack_mat4(value : @tycho_math.Mat4) -> Bytes {
  let cols = value.to_cols_array()
  Bytes::makei(64, fn(i) {
    let f = cols[i / 4]
    let bits = f.reinterpret_as_uint()
    (bits >> ((i % 4) * 8)).to_byte()
  })
}
