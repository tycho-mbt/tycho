// Pure-data free-list interval allocator shared by Vulkan, DX12, and future
// Metal drivers.

priv struct FreeRegion {
  offset : UInt64
  size : UInt64
}

///|
pub struct RegionPool {
  priv free_list : Array[FreeRegion]
  priv mut alloc_count : Int
  priv mut used_size : UInt64
}

fn align_up_u64(value : UInt64, align : UInt64) -> UInt64 {
  if align <= (1 : UInt64) {
    return value
  }
  let rem = value % align
  if rem == (0 : UInt64) {
    value
  } else {
    value + (align - rem)
  }
}

///|
pub fn RegionPool::new(total_size : UInt64) -> RegionPool {
  let free_list : Array[FreeRegion] = []
  if total_size > (0 : UInt64) {
    free_list.push({ offset: (0 : UInt64), size: total_size })
  }
  { free_list, alloc_count: 0, used_size: (0 : UInt64) }
}

///|
pub fn RegionPool::try_alloc(
  self : RegionPool,
  size : UInt64,
  alignment : UInt64,
) -> UInt64? {
  if size == (0 : UInt64) {
    return None
  }
  let align = if alignment == (0 : UInt64) { (1 : UInt64) } else { alignment }
  for i = 0; i < self.free_list.length(); i = i + 1 {
    let region = self.free_list[i]
    let aligned = align_up_u64(region.offset, align)
    let pad = aligned - region.offset
    if region.size >= pad + size {
      let rest = region.size - (pad + size)
      let _ = self.free_list.remove(i)
      let mut insert_at = i
      if pad > (0 : UInt64) {
        self.free_list.insert(insert_at, { offset: region.offset, size: pad })
        insert_at = insert_at + 1
      }
      if rest > (0 : UInt64) {
        self.free_list.insert(insert_at, {
          offset: aligned + size,
          size: rest,
        })
      }
      self.alloc_count = self.alloc_count + 1
      self.used_size = self.used_size + size
      return Some(aligned)
    }
  }
  None
}

///|
pub fn RegionPool::free(
  self : RegionPool,
  offset : UInt64,
  size : UInt64,
) -> Unit {
  if size == (0 : UInt64) {
    return
  }
  let mut idx = 0
  while idx < self.free_list.length() && self.free_list[idx].offset < offset {
    idx = idx + 1
  }
  self.free_list.insert(idx, { offset, size })
  if idx + 1 < self.free_list.length() {
    let cur = self.free_list[idx]
    let nxt = self.free_list[idx + 1]
    if cur.offset + cur.size == nxt.offset {
      self.free_list[idx] = { offset: cur.offset, size: cur.size + nxt.size }
      let _ = self.free_list.remove(idx + 1)
    }
  }
  if idx > 0 {
    let prev = self.free_list[idx - 1]
    let cur = self.free_list[idx]
    if prev.offset + prev.size == cur.offset {
      self.free_list[idx - 1] = {
        offset: prev.offset,
        size: prev.size + cur.size,
      }
      let _ = self.free_list.remove(idx)
    }
  }
  if self.alloc_count > 0 {
    self.alloc_count = self.alloc_count - 1
  }
  if self.used_size >= size {
    self.used_size = self.used_size - size
  } else {
    self.used_size = (0 : UInt64)
  }
}

///|
pub fn RegionPool::active_allocs(self : RegionPool) -> Int {
  self.alloc_count
}

///|
pub fn RegionPool::used_bytes(self : RegionPool) -> UInt64 {
  self.used_size
}
