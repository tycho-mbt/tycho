// Vulkan 1.3 extras: TimestampPool, BindlessHeap, and auto-reflected compute pipelines.

priv struct VkTimestampPoolState {
  device : VkDeviceState
  pool : @vk.VkQueryPool
  count : Int
}

priv struct VkBindlessHeapState {
  device : VkDeviceState
  set_layout : @vk.VkDescriptorSetLayout
  pool : @vk.VkDescriptorPool
  set : @vk.VkDescriptorSet
  capacity : Int
  mut next_idx : Int
  free_indices : Array[Int]
}

// ---- Timestamps ----

fn vk_create_timestamp_pool(d : VkDeviceState, count : Int) -> UInt64 {
  if count <= 0 {
    set_error("TimestampPool count must be positive")
    return (0 : UInt64)
  }
  if !d.supports_timestamps {
    return g_timestamps.insert({ device: d, pool: @vk.VkQueryPool::null(), count })
  }
  let qpci = @vk.VkQueryPoolCreateInfo::new()
  qpci.set_queryType(@vk.VK_QUERY_TYPE_TIMESTAMP)
  qpci.set_queryCount(count.reinterpret_as_uint())
  let out = FixedArray::make(1, @vk.VkQueryPool::null())
  let r = (d.dfn.vkCreateQueryPool)(
    d.dev,
    qpci,
    @vk.VkAllocationCallbacks::null(),
    out,
  )
  qpci.free()
  if r != 0 {
    set_error("vkCreateQueryPool failed with code \{r}")
    return (0 : UInt64)
  }
  g_timestamps.insert({ device: d, pool: out[0], count })
}

fn vk_timestamp_pool_resolve(tp : VkTimestampPoolState) -> FixedArray[Double]? {
  let d = tp.device
  let _ = (d.dfn.vkQueueWaitIdle)(d.queue)
  if !d.supports_timestamps || tp.pool.as_ptr() == (0 : UInt64) {
    return Some(FixedArray::make(tp.count, 0.0))
  }
  let raw = FixedArray::make(tp.count, (0 : UInt64))
  let r = (d.dfn.vkGetQueryPoolResults)(
    d.dev,
    tp.pool,
    (0 : UInt32),
    tp.count.reinterpret_as_uint(),
    (tp.count * 8).to_uint64(),
    @vk.uint64_ptr(raw),
    (8 : UInt64),
    @vk.VK_QUERY_RESULT_64_BIT | @vk.VK_QUERY_RESULT_WAIT_BIT,
  )
  if r != 0 {
    set_error("vkGetQueryPoolResults failed with code \{r}")
    return None
  }
  let period = d.timestamp_period_ns.to_double()
  Some(FixedArray::makei(tp.count, fn(i) { raw[i].to_double() * period }))
}

fn vk_destroy_timestamp_pool(id : UInt64) -> Unit {
  match g_timestamps.remove(id) {
    Some(tp) =>
      if tp.pool.as_ptr() != (0 : UInt64) {
        let _ = (tp.device.dfn.vkDeviceWaitIdle)(tp.device.dev)
        (tp.device.dfn.vkDestroyQueryPool)(
          tp.device.dev,
          tp.pool,
          @vk.VkAllocationCallbacks::null(),
        )
      }
    None => ()
  }
}

fn vk_cmd_reset_timestamps(cmd_id : UInt64, pool_id : UInt64) -> Unit {
  match (peek_vk_cmd(cmd_id), g_timestamps.get(pool_id)) {
    (Some(c), Some(tp)) =>
      if tp.device.supports_timestamps && tp.pool.as_ptr() != (0 : UInt64) {
        (c.dev.dfn.vkCmdResetQueryPool)(
          c.cmd,
          tp.pool,
          (0 : UInt32),
          tp.count.reinterpret_as_uint(),
        )
      }
    _ => ()
  }
}

fn vk_cmd_write_timestamp(
  cmd_id : UInt64,
  pool_id : UInt64,
  index : Int,
  at_start : Bool,
) -> Unit {
  match (peek_vk_cmd(cmd_id), g_timestamps.get(pool_id)) {
    (Some(c), Some(tp)) =>
      if tp.device.supports_timestamps &&
        tp.pool.as_ptr() != (0 : UInt64) &&
        index >= 0 &&
        index < tp.count {
        let stage = if at_start {
          @vk.VK_PIPELINE_STAGE_2_TOP_OF_PIPE_BIT
        } else {
          @vk.VK_PIPELINE_STAGE_2_BOTTOM_OF_PIPE_BIT
        }
        (c.dev.dfn.vkCmdWriteTimestamp2)(
          c.cmd,
          stage,
          tp.pool,
          index.reinterpret_as_uint(),
        )
      }
    _ => ()
  }
}

// ---- Bindless Heap ----

fn vk_create_bindless_heap(d : VkDeviceState, capacity : Int) -> UInt64 {
  if !d.caps.supports_bindless {
    set_error("Physical device does not support bindless descriptors")
    return (0 : UInt64)
  }
  if capacity <= 0 {
    set_error("BindlessHeap capacity must be positive")
    return (0 : UInt64)
  }
  let na = @vk.VkAllocationCallbacks::null()
  let binding = @vk.VkDescriptorSetLayoutBinding::new()
  binding.set_binding((0 : UInt32))
  binding.set_descriptorType(@vk.VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER)
  binding.set_descriptorCount(capacity.reinterpret_as_uint())
  binding.set_stageFlags(
    @vk.VK_SHADER_STAGE_VERTEX_BIT |
    @vk.VK_SHADER_STAGE_FRAGMENT_BIT |
    @vk.VK_SHADER_STAGE_COMPUTE_BIT,
  )
  let bflags = FixedArray::make(
    1,
    @vk.VK_DESCRIPTOR_BINDING_PARTIALLY_BOUND_BIT |
    @vk.VK_DESCRIPTOR_BINDING_UPDATE_AFTER_BIND_BIT,
  )
  let bfci = @vk.VkDescriptorSetLayoutBindingFlagsCreateInfo::new()
  bfci.set_bindingCount((1 : UInt32))
  bfci.set_pBindingFlags(bflags)
  let dslci = @vk.VkDescriptorSetLayoutCreateInfo::new()
  dslci.set_pNext(bfci.as_ptr())
  dslci.set_flags(
    @vk.VK_DESCRIPTOR_SET_LAYOUT_CREATE_UPDATE_AFTER_BIND_POOL_BIT,
  )
  dslci.set_bindingCount((1 : UInt32))
  dslci.set_pBindings(binding)
  let dsl_out = FixedArray::make(1, @vk.VkDescriptorSetLayout::null())
  let lr = (d.dfn.vkCreateDescriptorSetLayout)(d.dev, dslci, na, dsl_out)
  binding.free()
  bfci.free()
  dslci.free()
  if lr != 0 {
    set_error("Bindless vkCreateDescriptorSetLayout failed with code \{lr}")
    return (0 : UInt64)
  }
  let set_layout = dsl_out[0]

  let psize = @vk.VkDescriptorPoolSize::new()
  psize.set_type(@vk.VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER)
  psize.set_descriptorCount(capacity.reinterpret_as_uint())
  let dpci = @vk.VkDescriptorPoolCreateInfo::new()
  dpci.set_flags(@vk.VK_DESCRIPTOR_POOL_CREATE_UPDATE_AFTER_BIND_BIT)
  dpci.set_maxSets((1 : UInt32))
  dpci.set_poolSizeCount((1 : UInt32))
  dpci.set_pPoolSizes(psize)
  let pool_out = FixedArray::make(1, @vk.VkDescriptorPool::null())
  let pr = (d.dfn.vkCreateDescriptorPool)(d.dev, dpci, na, pool_out)
  psize.free()
  dpci.free()
  if pr != 0 {
    (d.dfn.vkDestroyDescriptorSetLayout)(d.dev, set_layout, na)
    set_error("Bindless vkCreateDescriptorPool failed with code \{pr}")
    return (0 : UInt64)
  }
  let pool = pool_out[0]

  let layouts = FixedArray::make(1, set_layout)
  let dsai = @vk.VkDescriptorSetAllocateInfo::new()
  dsai.set_descriptorPool(pool)
  dsai.set_descriptorSetCount((1 : UInt32))
  dsai.set_pSetLayouts(layouts)
  let sets = FixedArray::make(1, @vk.VkDescriptorSet::null())
  let ar = (d.dfn.vkAllocateDescriptorSets)(d.dev, dsai, sets)
  dsai.free()
  if ar != 0 {
    (d.dfn.vkDestroyDescriptorPool)(d.dev, pool, na)
    (d.dfn.vkDestroyDescriptorSetLayout)(d.dev, set_layout, na)
    set_error("Bindless vkAllocateDescriptorSets failed with code \{ar}")
    return (0 : UInt64)
  }
  g_bindless.insert(
    {
      device: d,
      set_layout,
      pool,
      set: sets[0],
      capacity,
      next_idx: 0,
      free_indices: [],
    },
  )
}

fn vk_bindless_register(
  heap_id : UInt64,
  tex_id : UInt64,
  samp_id : UInt64,
  out_idx : FixedArray[Int32],
) -> Int32 {
  match (
    g_bindless.get(heap_id),
    peek_vk_texture(tex_id),
    peek_vk_sampler(samp_id),
  ) {
    (Some(h), Some(tex), Some(samp)) => {
      let idx = match h.free_indices.pop() {
        Some(i) => i
        None =>
          if h.next_idx < h.capacity {
            let i = h.next_idx
            h.next_idx = h.next_idx + 1
            i
          } else {
            set_error("BindlessHeap capacity (\{h.capacity}) exhausted")
            return (-1 : Int32)
          }
      }
      let info = @vk.VkDescriptorImageInfo::new()
      info.set_sampler(samp.sampler)
      info.set_imageView(tex.view)
      info.set_imageLayout(@vk.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL)
      let write = @vk.VkWriteDescriptorSet::new()
      write.set_dstSet(h.set)
      write.set_dstBinding((0 : UInt32))
      write.set_dstArrayElement(idx.reinterpret_as_uint())
      write.set_descriptorCount((1 : UInt32))
      write.set_descriptorType(@vk.VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER)
      write.set_pImageInfo(info)
      (h.device.dfn.vkUpdateDescriptorSets)(
        h.device.dev,
        (1 : UInt32),
        write,
        (0 : UInt32),
        @vk.VkCopyDescriptorSet::null(),
      )
      info.free()
      write.free()
      if out_idx.length() > 0 {
        out_idx[0] = idx
      }
      (0 : Int32)
    }
    _ => {
      set_error("bindless register_texture: unknown heap, texture or sampler id")
      (-1 : Int32)
    }
  }
}

fn vk_bindless_unregister(heap_id : UInt64, idx : Int) -> Unit {
  match g_bindless.get(heap_id) {
    Some(h) => if idx >= 0 && idx < h.next_idx { h.free_indices.push(idx) }
    None => ()
  }
}

fn vk_destroy_bindless_heap(id : UInt64) -> Unit {
  match g_bindless.remove(id) {
    Some(h) => {
      let na = @vk.VkAllocationCallbacks::null()
      let _ = (h.device.dfn.vkDeviceWaitIdle)(h.device.dev)
      (h.device.dfn.vkDestroyDescriptorPool)(h.device.dev, h.pool, na)
      (h.device.dfn.vkDestroyDescriptorSetLayout)(h.device.dev, h.set_layout, na)
    }
    None => ()
  }
}

fn vk_cmd_bind_bindless_heap(
  cmd_id : UInt64,
  pipe_id : UInt64,
  heap_id : UInt64,
  set_index : Int,
) -> Unit {
  match (
    peek_vk_cmd(cmd_id),
    peek_vk_pipeline(pipe_id),
    g_bindless.get(heap_id),
  ) {
    (Some(c), Some(pipe), Some(h)) => {
      let point = if pipe.compute {
        @vk.VK_PIPELINE_BIND_POINT_COMPUTE
      } else {
        @vk.VK_PIPELINE_BIND_POINT_GRAPHICS
      }
      let eff_set = if set_index <= 0 { 1 } else { set_index }
      let sets = FixedArray::make(1, h.set)
      let empty_dyn : FixedArray[UInt32] = FixedArray::make(0, (0 : UInt32))
      (c.dev.dfn.vkCmdBindDescriptorSets)(
        c.cmd,
        point,
        pipe.layout,
        eff_set.reinterpret_as_uint(),
        (1 : UInt32),
        sets,
        (0 : UInt32),
        empty_dyn,
      )
    }
    _ =>
      set_error("bind_bindless_heap: unknown command, pipeline or bindless heap id")
  }
}

// ---- SPIR-V Auto-Reflected Compute Pipeline ----

fn vk_create_compute_pipeline_auto(
  d : VkDeviceState,
  spv : FixedArray[UInt32],
) -> UInt64 {
  let info = @reflect.reflect_spirv(spv)
  let u_list : Array[Int] = []
  let t_list : Array[Int] = []
  let s_list : Array[Int] = []
  let si_list : Array[Int] = []
  let a_list : Array[Int] = []
  for b in info.bindings {
    if b.set != 0 {
      continue
    }
    match b.kind {
      @reflect.ReflectedDescriptorKind::UniformBuffer => u_list.push(b.binding)
      @reflect.ReflectedDescriptorKind::CombinedImageSampler =>
        t_list.push(b.binding)
      @reflect.ReflectedDescriptorKind::StorageBuffer => s_list.push(b.binding)
      @reflect.ReflectedDescriptorKind::StorageImage => si_list.push(b.binding)
      @reflect.ReflectedDescriptorKind::AccelerationStructure =>
        a_list.push(b.binding)
      _ => ()
    }
  }
  u_list.sort()
  t_list.sort()
  s_list.sort()
  si_list.sort()
  a_list.sort()
  let u_bindings = FixedArray::makei(u_list.length(), fn(i) { u_list[i] })
  let t_bindings = FixedArray::makei(t_list.length(), fn(i) { t_list[i] })
  let s_bindings = FixedArray::makei(s_list.length(), fn(i) { s_list[i] })
  let si_bindings = FixedArray::makei(si_list.length(), fn(i) { si_list[i] })
  let a_bindings = FixedArray::makei(a_list.length(), fn(i) { a_list[i] })
  create_compute_pipeline(
    d,
    spv,
    u_bindings,
    t_bindings,
    s_bindings,
    si_bindings,
    a_bindings,
    info.push_constant_size,
  )
}
