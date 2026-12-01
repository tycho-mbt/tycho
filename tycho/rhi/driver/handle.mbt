// Tagged handle encoding and reusable 1-based slot table.
//
// Every resource handle crossing the virtual RHI ABI packs a 16-bit 1-based
// driver slot in bits [48..63] and a 48-bit driver-local id in bits [0..47].
// `0` always means null / invalid / creation failure.
//
// Because `DriverRouter` unpacks the handle before calling any `RhiDriver`,
// drivers only ever see small 1-based local ids (`1, 2, 3, ...`) and cross-
// driver handle misuse (e.g. passing a DX12 buffer to a Vulkan command buffer)
// is rejected in one place with zero per-driver boilerplate.

const LOCAL_MASK : UInt64 = (0x0000FFFFFFFFFFFF : UInt64)

///|
/// Pack a 1-based driver slot and a non-zero driver-local id into a global ABI
/// handle. Returns `0` if `local_id == 0` or `driver_slot <= 0`.
pub fn pack_handle(driver_slot : Int, local_id : UInt64) -> UInt64 {
  if driver_slot <= 0 || local_id == (0 : UInt64) {
    return (0 : UInt64)
  }
  ((driver_slot.to_uint64() & (0xFFFF : UInt64)) << 48) |
  (local_id & LOCAL_MASK)
}

///|
/// Extract the 1-based driver slot from a tagged handle (`0` for null handles).
pub fn handle_slot(handle : UInt64) -> Int {
  ((handle >> 48) & (0xFFFF : UInt64)).to_int()
}

///|
/// Extract the 48-bit driver-local id from a tagged handle.
pub fn handle_local(handle : UInt64) -> UInt64 {
  handle & LOCAL_MASK
}

///|
/// 1-based handle table with free-list slot recycling.
///
/// Replaces the ad-hoc append-only `Array[T?]` tables that leaked slot indices
/// forever across resource create/destroy cycles.
pub struct SlotTable[T] {
  priv items : Array[T?]
  priv free : Array[Int]
  priv mut count : Int
}

///|
pub fn[T] SlotTable::new() -> SlotTable[T] {
  { items: [], free: [], count: 0 }
}

///|
/// Store `value` and return its non-zero 1-based handle id.
pub fn[T] SlotTable::insert(self : SlotTable[T], value : T) -> UInt64 {
  self.count = self.count + 1
  match self.free.pop() {
    Some(idx) => {
      self.items[idx] = Some(value)
      (idx + 1).to_uint64()
    }
    None => {
      self.items.push(Some(value))
      self.items.length().to_uint64()
    }
  }
}

///|
/// Look up the entry for a 1-based handle id.
pub fn[T] SlotTable::get(self : SlotTable[T], id : UInt64) -> T? {
  let idx = id.to_int() - 1
  if idx < 0 || idx >= self.items.length() {
    None
  } else {
    self.items[idx]
  }
}

///|
/// Remove and return the entry for a 1-based handle id, recycling its slot.
pub fn[T] SlotTable::remove(self : SlotTable[T], id : UInt64) -> T? {
  let idx = id.to_int() - 1
  if idx < 0 || idx >= self.items.length() {
    return None
  }
  match self.items[idx] {
    Some(val) => {
      self.items[idx] = None
      self.free.push(idx)
      self.count = self.count - 1
      Some(val)
    }
    None => None
  }
}

///|
/// Number of currently live entries in the table.
pub fn[T] SlotTable::active_count(self : SlotTable[T]) -> Int {
  self.count
}

///|
/// Visit every live entry in the table.
pub fn[T] SlotTable::for_each(self : SlotTable[T], f : (T) -> Unit) -> Unit {
  for item in self.items {
    match item {
      Some(val) => f(val)
      None => ()
    }
  }
}

///|
/// Shared empty capabilities struct for uninitialized or missing devices.
pub fn empty_capabilities() -> @types.DeviceCapabilities {
  {
    device_name: "",
    is_discrete: false,
    api_version: (0 : UInt32),
    driver_version: (0 : UInt32),
    max_image_dimension_2d: 0,
    max_framebuffer_samples: 1,
    max_sampler_anisotropy: (1.0 : Float),
    min_uniform_buffer_offset_alignment: 256,
    supports_anisotropy: false,
    supports_indirect_draw: false,
    supports_bindless: false,
    supports_mesh_shader: false,
    supports_ray_query: false,
  }
}

///|
/// Resolve per-slot shader binding numbers: uses `explicit` when it supplies
/// at least `slots` entries, otherwise assigns contiguous bindings starting at
/// `fallback_base`.
pub fn resolve_slot_bindings(
  slots : Int,
  explicit : Array[Int],
  fallback_base : Int,
) -> FixedArray[Int] {
  let out = FixedArray::make(slots, 0)
  for i = 0; i < slots; i = i + 1 {
    if i < explicit.length() {
      out[i] = explicit[i]
    } else {
      out[i] = fallback_base + i
    }
  }
  out
}
