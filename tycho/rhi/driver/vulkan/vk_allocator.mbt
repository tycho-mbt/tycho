// GPU memory sub-allocator for the Vulkan backend.
//
// Port of `tycho/allocator.mbt` to the split backend: interval bookkeeping
// (`RegionPool`, pure data, no GPU) stays separate from the Vulkan memory
// blocks (`SubAllocator`). The only behavioural change is error reporting —
// the legacy version raised `RhiError`; the virtual ABI cannot raise, so the
// entry points return `None` and leave the reason in `last_error`.

priv struct FreeRegion {
  offset : UInt64
  size : UInt64
}

priv struct RegionPool {
  free_list : Array[FreeRegion]
  mut alloc_count : Int
  mut used_size : UInt64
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

fn RegionPool::new(total_size : UInt64) -> RegionPool {
  let free_list : Array[FreeRegion] = []
  if total_size > (0 : UInt64) {
    free_list.push({ offset: (0 : UInt64), size: total_size })
  }
  { free_list, alloc_count: 0, used_size: (0 : UInt64) }
}

fn RegionPool::try_alloc(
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

fn RegionPool::free(self : RegionPool, offset : UInt64, size : UInt64) -> Unit {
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
    let next = self.free_list[idx + 1]
    if cur.offset + cur.size == next.offset {
      self.free_list[idx] = { offset: cur.offset, size: cur.size + next.size }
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
  self.alloc_count = self.alloc_count - 1
  self.used_size = self.used_size - size
}

fn RegionPool::used_bytes(self : RegionPool) -> UInt64 {
  self.used_size
}

// 16 MiB GPU memory blocks, matching the legacy allocator.
const DEFAULT_BLOCK_SIZE : UInt64 = 16777216

priv struct MemBlock {
  memory : @vk.VkDeviceMemory
  mem_type : Int
  is_image : Bool
  pool : RegionPool
  mapped : UInt64
}

priv struct MemAlloc {
  block_idx : Int
  memory : @vk.VkDeviceMemory
  offset : UInt64
  size : UInt64
  mapped : UInt64
}

priv struct SubAllocator {
  dev : @vk.VkDevice
  dfn : @vk.DeviceFn
  ifn : @vk.InstanceFn
  phys : @vk.VkPhysicalDevice
  blocks : Array[MemBlock]
  mut active_allocs : Int
}

fn SubAllocator::new(
  dev : @vk.VkDevice,
  dfn : @vk.DeviceFn,
  ifn : @vk.InstanceFn,
  phys : @vk.VkPhysicalDevice,
) -> SubAllocator {
  { dev, dfn, ifn, phys, blocks: [], active_allocs: 0 }
}

fn find_memory_type(
  ifn : @vk.InstanceFn,
  phys : @vk.VkPhysicalDevice,
  type_bits : UInt32,
  flags : UInt32,
) -> Int? {
  let props = @vk.VkPhysicalDeviceMemoryProperties::new()
  (ifn.vkGetPhysicalDeviceMemoryProperties)(phys, props)
  let count = props.get_memoryTypeCount().reinterpret_as_int()
  // Among the types that satisfy the request, prefer the one backed by the
  // largest heap. On discrete GPUs the first host-visible type is often the
  // small device-local BAR aperture (a few hundred MiB); routing large
  // host-visible allocations there exhausts it long before system RAM does.
  let mut found : Int? = None
  let mut best_size : UInt64 = (0 : UInt64)
  for i = 0; i < count; i = i + 1 {
    if (type_bits & ((1 : UInt32) << i)) != (0 : UInt32) {
      if (props.get_memoryTypes_at(i).get_propertyFlags() & flags) == flags {
        let heap = props.get_memoryTypes_at(i).get_heapIndex().reinterpret_as_int()
        let size = props.get_memoryHeaps_at(heap).get_size()
        if found is None || size > best_size {
          found = Some(i)
          best_size = size
        }
      }
    }
  }
  props.free()
  found
}

fn SubAllocator::allocate_block(
  self : SubAllocator,
  mem_type : Int,
  block_size : UInt64,
  host_visible : Bool,
  is_image : Bool,
) -> Int? {
  let na = @vk.VkAllocationCallbacks::null()
  let mai = @vk.VkMemoryAllocateInfo::new()
  mai.set_allocationSize(block_size)
  mai.set_memoryTypeIndex(mem_type.reinterpret_as_uint())
  let mem_out = FixedArray::make(1, @vk.VkDeviceMemory::null())
  let r = (self.dfn.vkAllocateMemory)(self.dev, mai, na, mem_out)
  mai.free()
  if r != 0 {
    set_error("vkAllocateMemory failed with code \{r}")
    return None
  }
  let memory = mem_out[0]
  let mut mapped : UInt64 = (0 : UInt64)
  if host_visible {
    let ptr_out = FixedArray::make(1, (0 : UInt64))
    let mr = (self.dfn.vkMapMemory)(
      self.dev,
      memory,
      (0 : UInt64),
      block_size,
      (0 : UInt32),
      ptr_out,
    )
    if mr != 0 {
      (self.dfn.vkFreeMemory)(self.dev, memory, na)
      set_error("vkMapMemory failed with code \{mr}")
      return None
    }
    mapped = ptr_out[0]
  }
  let idx = self.blocks.length()
  self.blocks.push({
    memory,
    mem_type,
    is_image,
    pool: RegionPool::new(block_size),
    mapped,
  })
  Some(idx)
}

fn SubAllocator::alloc(
  self : SubAllocator,
  req : @vk.VkMemoryRequirements,
  flags : UInt32,
  host_visible : Bool,
  is_image : Bool,
) -> MemAlloc? {
  let type_bits = req.get_memoryTypeBits()
  let size = req.get_size()
  let align = req.get_alignment()
  let mem_type = match find_memory_type(self.ifn, self.phys, type_bits, flags) {
    Some(idx) => idx
    None => {
      set_error(
        "no compatible Vulkan memory type (bits=\{type_bits}, flags=\{flags})",
      )
      return None
    }
  }
  for i = 0; i < self.blocks.length(); i = i + 1 {
    let block = self.blocks[i]
    if block.mem_type == mem_type &&
      block.is_image == is_image &&
      (!host_visible || block.mapped != (0 : UInt64)) {
      match block.pool.try_alloc(size, align) {
        Some(offset) => {
          self.active_allocs = self.active_allocs + 1
          let ptr = if block.mapped != (0 : UInt64) {
            block.mapped + offset
          } else {
            (0 : UInt64)
          }
          return Some({
            block_idx: i,
            memory: block.memory,
            offset,
            size,
            mapped: ptr,
          })
        }
        None => ()
      }
    }
  }
  let block_size = if size > DEFAULT_BLOCK_SIZE { size } else { DEFAULT_BLOCK_SIZE }
  let new_idx = match self.allocate_block(mem_type, block_size, host_visible, is_image) {
    Some(idx) => idx
    None => return None
  }
  let block = self.blocks[new_idx]
  match block.pool.try_alloc(size, align) {
    Some(offset) => {
      self.active_allocs = self.active_allocs + 1
      let ptr = if block.mapped != (0 : UInt64) {
        block.mapped + offset
      } else {
        (0 : UInt64)
      }
      Some({
        block_idx: new_idx,
        memory: block.memory,
        offset,
        size,
        mapped: ptr,
      })
    }
    None => {
      set_error("fresh block failed sub-allocation (size=\{size}, align=\{align})")
      None
    }
  }
}

fn SubAllocator::free(self : SubAllocator, alloc : MemAlloc) -> Unit {
  if alloc.block_idx >= 0 && alloc.block_idx < self.blocks.length() {
    self.blocks[alloc.block_idx].pool.free(alloc.offset, alloc.size)
    self.active_allocs = self.active_allocs - 1
  }
}

fn SubAllocator::stats(self : SubAllocator) -> (Int, Int) {
  (self.blocks.length(), self.active_allocs)
}

fn SubAllocator::used_bytes(self : SubAllocator) -> UInt64 {
  let mut sum : UInt64 = (0 : UInt64)
  for block in self.blocks {
    sum = sum + block.pool.used_bytes()
  }
  sum
}

fn SubAllocator::destroy(self : SubAllocator) -> Unit {
  let na = @vk.VkAllocationCallbacks::null()
  for block in self.blocks {
    if block.mapped != (0 : UInt64) {
      (self.dfn.vkUnmapMemory)(self.dev, block.memory)
    }
    (self.dfn.vkFreeMemory)(self.dev, block.memory, na)
  }
  self.blocks.clear()
  self.active_allocs = 0
}
