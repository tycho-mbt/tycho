// Vulkan backend — pipeline batch.
//
// Graphics and compute pipelines, descriptor set layouts + per-frame pools, the
// pipeline cache and the swapchain convenience entry points. Dynamic rendering
// is used throughout (the device requires Vulkan 1.3), so pipelines carry their
// attachment formats through `VkPipelineRenderingCreateInfo` rather than a
// render-pass object.
//
// Deliberately out of scope:
//   * mesh pipelines: the device does not enable `VK_EXT_mesh_shader`, so the
//     entry point reports the gap instead of building a pipeline that cannot
//     draw (the mesh batch enables the feature first);
//   * bindless heaps: `PipelineDesc::bindless_heap` is rejected until the
//     bindless batch lands, instead of silently dropping the extra set;
//   * descriptor binding itself, which belongs to the commands batch.

const SETS_PER_FRAME : Int = 16

fn store_pipeline(state : VkPipelineState) -> UInt64 {
  g_pipelines.val.push(Some(NativePipeline::Vk(state)))
  g_pipelines.val.length().to_uint64()
}

fn store_wgpu_pipeline(state : WgpuPipelineState) -> UInt64 {
  g_pipelines.val.push(Some(NativePipeline::Wgpu(state)))
  g_pipelines.val.length().to_uint64()
}

fn peek_native_pipeline(id : UInt64) -> NativePipeline? {
  let index = id.to_int() - 1
  if index < 0 || index >= g_pipelines.val.length() {
    None
  } else {
    g_pipelines.val[index]
  }
}

fn peek_vk_pipeline(id : UInt64) -> VkPipelineState? {
  match peek_native_pipeline(id) {
    Some(Vk(state)) => Some(state)
    Some(Wgpu(_)) => {
      set_error(
        "pipeline \{id} belongs to a webgpu device: this entry point is Vulkan-only so far",
      )
      None
    }
    None => None
  }
}

// ---------------------------------------------------------------- ABI

pub fn backend_device_create_graphics_pipeline(
  dev : UInt64,
  desc : @types.PipelineDesc,
) -> UInt64 {
  match peek_native(dev) {
    Some(Vulkan(d)) => create_graphics_pipeline(d, desc, @vk.VK_FORMAT_R8G8B8A8_UNORM)
    Some(Wgpu(state)) => create_wgpu_pipeline(state, desc)
    None => {
      set_error("create_graphics_pipeline: unknown device id")
      (0 : UInt64)
    }
  }
}

pub fn backend_device_create_mesh_pipeline(
  dev : UInt64,
  _desc : @types.MeshPipelineDesc,
) -> UInt64 {
  match peek_vulkan(dev) {
    Some(d) =>
      if !d.caps.supports_mesh_shader {
        set_error(
          "mesh pipelines need VK_EXT_mesh_shader, which this device does not enable yet",
        )
        (0 : UInt64)
      } else {
        set_error("mesh pipeline creation is not implemented yet")
        (0 : UInt64)
      }
    None => {
      set_error("create_mesh_pipeline: unknown device id")
      (0 : UInt64)
    }
  }
}

pub fn backend_device_create_compute_pipeline(
  dev : UInt64,
  spv : FixedArray[UInt32],
  uniform_slots : Int32,
  storage_slots : Int32,
  storage_image_slots : Int32,
  accel_slots : Int32,
  push_constant_size : Int32,
) -> UInt64 {
  match peek_native(dev) {
    Some(Wgpu(_)) => {
      // The legacy backend had no compute path either; saying so beats returning
      // a zero handle that fails later during bind.
      set_error("compute pipelines are not implemented on the WebGPU backend yet")
      (0 : UInt64)
    }
    Some(Vulkan(d)) => {
      // The ABI carries slot counts, so bindings are contiguous from zero:
      // uniforms, then storage buffers, then storage images, then accel structs.
      let u_bindings = resolve_slot_bindings(uniform_slots, [], 0)
      let s_bindings = resolve_slot_bindings(
        storage_slots,
        [],
        uniform_slots,
      )
      let si_bindings = resolve_slot_bindings(
        storage_image_slots,
        [],
        uniform_slots + storage_slots,
      )
      let a_bindings = resolve_slot_bindings(
        accel_slots,
        [],
        uniform_slots + storage_slots + storage_image_slots,
      )
      create_compute_pipeline(
        d,
        spv,
        u_bindings,
        FixedArray::make(0, 0),
        s_bindings,
        si_bindings,
        a_bindings,
        push_constant_size,
      )
    }
    None => {
      set_error("create_compute_pipeline: unknown device id")
      (0 : UInt64)
    }
  }
}

pub fn backend_device_create_compute_pipeline_auto(
  dev : UInt64,
  spv : FixedArray[UInt32],
) -> UInt64 {
  backend_device_create_compute_pipeline(dev, spv, 0, 0, 0, 0, 0)
}

pub fn backend_pipeline_destroy(id : UInt64) -> Unit {
  match peek_native_pipeline(id) {
    Some(Vk(state)) => destroy_pipeline(state, id)
    Some(Wgpu(state)) => {
      destroy_wgpu_pipeline(state)
      g_pipelines.val[id.to_int() - 1] = None
    }
    None => set_error("pipeline destroy: unknown pipeline id")
  }
}

pub fn backend_device_pipeline_cache_data(dev : UInt64) -> Bytes {
  match peek_vulkan(dev) {
    None => b""
    Some(d) => {
      if d.pipeline_cache.as_ptr() == (0 : UInt64) {
        return b""
      }
      let size = FixedArray::make(1, (0 : UInt64))
      let r0 = (d.dfn.vkGetPipelineCacheData)(
        d.dev,
        d.pipeline_cache,
        size,
        (0 : UInt64),
      )
      if r0 != 0 || size[0] == (0 : UInt64) {
        return b""
      }
      let out = FixedArray::make(size[0].to_int(), (0 : Byte))
      let r1 = (d.dfn.vkGetPipelineCacheData)(
        d.dev,
        d.pipeline_cache,
        size,
        @vk.byte_ptr(out),
      )
      if r1 != 0 {
        return b""
      }
      Bytes::from_array(out[:])
    }
  }
}

pub fn backend_swapchain_create_pipeline_desc(
  id : UInt64,
  desc : @types.PipelineDesc,
) -> UInt64 {
  match peek_vk_swap(id) {
    Some(s) => create_graphics_pipeline(s.d, desc, s.format)
    None => {
      set_error("swapchain create_pipeline_desc: unknown swapchain id")
      (0 : UInt64)
    }
  }
}

pub fn backend_swapchain_create_pipeline(
  id : UInt64,
  vert : FixedArray[UInt32],
  frag : FixedArray[UInt32],
  uniform_slots : Int32,
) -> UInt64 {
  match peek_vk_swap(id) {
    Some(s) => create_graphics_pipeline(
      s.d,
      @types.PipelineDesc::new(vert, frag, uniform_slots~),
      s.format,
    )
    None => {
      set_error("swapchain create_pipeline: unknown swapchain id")
      (0 : UInt64)
    }
  }
}

pub fn backend_swapchain_create_mesh_pipeline(
  id : UInt64,
  _desc : @types.MeshPipelineDesc,
) -> UInt64 {
  match peek_vk_swap(id) {
    Some(_) => {
      set_error("mesh pipelines are not implemented yet")
      (0 : UInt64)
    }
    None => {
      set_error("swapchain create_mesh_pipeline: unknown swapchain id")
      (0 : UInt64)
    }
  }
}
