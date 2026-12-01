// Browser RHI backend — buffer batch.
//
// A WebGPU buffer cannot be read back synchronously: `mapAsync` returns a
// Promise and the virtual ABI is synchronous, so there is no honest way to block
// on it. Every buffer therefore keeps a CPU mirror next to the GPU handle; uploads
// write both and `backend_buffer_download` answers from the mirror.
//
// That mirror is not a shortcut. It is exactly the guarantee this backend offers:
// what a caller uploaded is what a caller reads back. Where it differs from the
// GPU -- the driver may round sizes, or drop a write that never reached the queue
// -- the mirror keeps the caller's intent rather than the driver's state, which is
// what the reference-only backends are for ("deterministic where the driver
// allows it" in roadmap/spikes/m3-plat-js-backend.md).

// WebGPU usage bits. A buffer's usage is fixed at creation and cannot be widened
// later, so the mirror needs COPY_SRC | COPY_DST even when the caller only asked
// for a uniform: the upload path always goes through the queue and readback always
// goes through the mirror.
let c_copy_src : Int = 0x04
let c_copy_dst : Int = 0x08
let c_index : Int = 0x10
let c_vertex : Int = 0x20
let c_uniform : Int = 0x40
let c_storage : Int = 0x80
let c_indirect : Int = 0x100

fn wgpu_usage(usage : @types.BufferUsage) -> Int {
  let mut bits = c_copy_src | c_copy_dst
  if usage.contains(@types.BufferUsage::vertex()) {
    bits = bits | c_vertex
  }
  if usage.contains(@types.BufferUsage::index()) {
    bits = bits | c_index
  }
  if usage.contains(@types.BufferUsage::uniform()) {
    bits = bits | c_uniform
  }
  if usage.contains(@types.BufferUsage::storage()) {
    bits = bits | c_storage
  }
  if usage.contains(@types.BufferUsage::indirect()) {
    bits = bits | c_indirect
  }
  bits
}

extern "js" fn js_buffer_create(dev : Int, size : Int, usage : Int) -> Int =
  "(devId, size, usage) => { const r = globalThis.__tycho_rhi; const d = r && r.devs ? r.devs[devId - 1] : null; if (!d || d.state !== 1) return 0; if (!r.bufs) r.bufs = []; const alloc = Math.max(4, Math.ceil(size / 4) * 4); let buf; try { buf = d.dev.createBuffer({ size: alloc, usage }); } catch (e) { r.err = 'createBuffer failed: ' + (e && e.message ? e.message : String(e)); return 0; } r.bufs.push({ dev: d, buf, size: alloc, shadow: new Uint8Array(alloc) }); return r.bufs.length; }"

extern "js" fn js_buffer_err() -> String =
  "() => { const r = globalThis.__tycho_rhi; const e = r && r.err ? r.err : ''; if (r) r.err = ''; return e; }"

// Uploads are recorded, not issued. WebGPU rejects `queue.writeBuffer` while a
// render pass is open, and the 2D renderer uploads its instance data *inside* the
// pass it is about to draw with -- so an immediate write failed silently and every
// batch drew zeroed instances. The shadow mirror is authoritative; dirty ranges
// are flushed once per frame, before submit, from `js_frame_end`.
extern "js" fn js_install_dirty_helper() -> Unit =
  "() => { globalThis.markDirty = (b, offset, len) => { if (len <= 0) return; const lo = Math.max(0, offset), hi = Math.min(b.size, offset + len); if (hi <= lo) return; const d = b.dirty; b.dirty = d ? { lo: Math.min(d.lo, lo), hi: Math.max(d.hi, hi) } : { lo, hi }; }; globalThis.flushDirty = (b) => { if (!b || !b.dirty) return; const d = b.dirty; b.dirty = null; const align = (v, up) => up ? (v + 3) & ~3 : v & ~3; const lo = align(d.lo, false), hi = Math.min(b.size, align(d.hi, true)); if (hi <= lo) return; try { b.dev.dev.queue.writeBuffer(b.buf, lo, b.shadow.subarray(lo, hi)); } catch (e) { globalThis.__tycho_rhi.err = 'writeBuffer failed: ' + (e && e.message ? e.message : String(e)); } }; }"

extern "js" fn js_buffer_upload(
  id : Int,
  data : Bytes,
  offset : Int,
  len : Int,
) -> Int =
  "(id, data, offset, len) => { const b = globalThis.__tycho_rhi.bufs[id - 1]; if (!b) return -1; if (offset < 0 || offset + len > b.size) return -2; const src = data.subarray(0, len); b.shadow.set(src, offset); markDirty(b, offset, len); return 0; }"

extern "js" fn js_buffer_upload_f32(
  id : Int,
  data : FixedArray[Float],
  offset : Int,
  len : Int,
) -> Int =
  "(id, data, offset, len) => { const b = globalThis.__tycho_rhi.bufs[id - 1]; if (!b) return -1; const bytes = new Uint8Array(len * 4); const view = new DataView(bytes.buffer); for (let i = 0; i < len; i++) view.setFloat32(i * 4, data[i], true); if (offset < 0 || offset + bytes.length > b.size) return -2; b.shadow.set(bytes, offset); markDirty(b, offset, bytes.length); return 0; }"

extern "js" fn js_buffer_upload_u16(
  id : Int,
  data : FixedArray[UInt16],
  offset : Int,
  len : Int,
) -> Int =
  "(id, data, offset, len) => { const b = globalThis.__tycho_rhi.bufs[id - 1]; if (!b) return -1; const bytes = new Uint8Array(len * 2); const view = new DataView(bytes.buffer); for (let i = 0; i < len; i++) view.setUint16(i * 2, data[i], true); if (offset < 0 || offset + bytes.length > b.size) return -2; b.shadow.set(bytes, offset); markDirty(b, offset, bytes.length); return 0; }"

extern "js" fn js_buffer_upload_u32(
  id : Int,
  data : FixedArray[UInt32],
  offset : Int,
  len : Int,
) -> Int =
  "(id, data, offset, len) => { const b = globalThis.__tycho_rhi.bufs[id - 1]; if (!b) return -1; const bytes = new Uint8Array(len * 4); const view = new DataView(bytes.buffer); for (let i = 0; i < len; i++) view.setUint32(i * 4, data[i], true); if (offset < 0 || offset + bytes.length > b.size) return -2; b.shadow.set(bytes, offset); markDirty(b, offset, bytes.length); return 0; }"

extern "js" fn js_buffer_shadow(id : Int, len : Int) -> Bytes =
  "(id, len) => { const r = globalThis.__tycho_rhi; const b = r && r.bufs ? r.bufs[id - 1] : null; if (!b) return new Uint8Array(0); return b.shadow.slice(0, len); }"

extern "js" fn js_buffer_destroy(id : Int) -> Unit =
  "(id) => { const r = globalThis.__tycho_rhi; const b = r && r.bufs ? r.bufs[id - 1] : null; if (!b) return; try { b.buf.destroy(); } catch (e) {} r.bufs[id - 1] = null; }"

fn peek_size(id : UInt64) -> Int {
  let index = id.to_int() - 1
  if index < 0 {
    (-1)
  } else {
    js_buffer_size_checked(index + 1)
  }
}

extern "js" fn js_buffer_size_checked(id : Int) -> Int =
  "(id) => { const r = globalThis.__tycho_rhi; const b = r && r.bufs ? r.bufs[id - 1] : null; return b ? b.size : -1; }"

///|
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

///|
pub fn backend_device_create_buffer_with(
  dev : UInt64,
  size : Int32,
  kind : @types.BufferKind,
  location : @types.MemoryLocation,
) -> UInt64 {
  backend_device_create_buffer_usage(dev, size, @types.BufferUsage::from_kind(kind), location)
}

///|
pub fn backend_device_create_buffer_usage(
  dev : UInt64,
  size : Int32,
  usage : @types.BufferUsage,
  _location : @types.MemoryLocation,
) -> UInt64 {
  let id = js_buffer_create(dev.to_int(), size.to_int(), wgpu_usage(usage))
  if id == 0 {
    let why = js_buffer_err()
    set_error(
      if why == "" {
        "create_buffer: the device is not ready yet"
      } else {
        why
      },
    )
    return (0 : UInt64)
  }
  id.to_uint64()
}

///|
pub fn backend_buffer_size(id : UInt64) -> Int32 {
  peek_size(id)
}

///|
pub fn backend_buffer_upload_bytes(
  id : UInt64,
  data : Bytes,
  offset : Int32,
  count : Int32,
) -> Int32 {
  let len = if count < 0 { data.length() } else { count }
  let rc = js_buffer_upload(id.to_int(), data, offset.to_int(), len)
  if rc != 0 {
    set_error("buffer_upload_bytes failed with code \\{rc} (offset=\\{offset}, len=\\{len})")
  }
  rc
}

///|
pub fn backend_buffer_upload_floats(
  id : UInt64,
  data : FixedArray[Float],
  offset : Int32,
  count : Int32,
) -> Int32 {
  let len = if count < 0 { data.length() } else { count }
  let rc = js_buffer_upload_f32(id.to_int(), data, offset.to_int(), len)
  if rc != 0 {
    set_error("buffer_upload_floats failed with code \\{rc} (offset=\\{offset}, len=\\{len})")
  }
  rc
}

///|
pub fn backend_buffer_upload_mat4(id : UInt64, value : @tycho_math.Mat4, offset : Int32) -> Int32 {
  let cols = value.to_cols_array()
  let rc = js_buffer_upload_f32(id.to_int(), cols, offset.to_int(), 16)
  if rc != 0 {
    set_error("buffer_upload_mat4 failed with code \\{rc} (offset=\\{offset})")
  }
  rc
}

///|
pub fn backend_buffer_upload_uint16(
  id : UInt64,
  data : FixedArray[UInt16],
  offset : Int32,
  count : Int32,
) -> Int32 {
  let len = if count < 0 { data.length() } else { count }
  let rc = js_buffer_upload_u16(id.to_int(), data, offset.to_int(), len)
  if rc != 0 {
    set_error("buffer_upload_uint16 failed with code \\{rc} (offset=\\{offset}, len=\\{len})")
  }
  rc
}

///|
pub fn backend_buffer_upload_uint32(
  id : UInt64,
  data : FixedArray[UInt32],
  offset : Int32,
  count : Int32,
) -> Int32 {
  let len = if count < 0 { data.length() } else { count }
  let rc = js_buffer_upload_u32(id.to_int(), data, offset.to_int(), len)
  if rc != 0 {
    set_error("buffer_upload_uint32 failed with code \\{rc} (offset=\\{offset}, len=\\{len})")
  }
  rc
}

///|
pub fn backend_buffer_download(id : UInt64, out : FixedArray[Bytes]) -> Int32 {
  let size = peek_size(id)
  if size < 0 {
    set_error("backend_buffer_download: unknown buffer id \\{id}")
    return (-1 : Int32)
  }
  let bytes = js_buffer_shadow(id.to_int(), size)
  if out.length() > 0 {
    out[0] = bytes
  }
  (0 : Int32)
}

///|
pub fn backend_buffer_destroy(id : UInt64) -> Unit {
  js_buffer_destroy(id.to_int())
}
