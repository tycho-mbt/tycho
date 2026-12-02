// Vulkan device creation: instance, physical-device selection, device +
// queue, command pool, pipeline cache and capabilities. The kind enum, the
// device table and the ABI dispatch stay in `device.mbt`.

priv struct VkDeviceState {
  inst : @vk.VkInstance
  ifn : @vk.InstanceFn
  phys : @vk.VkPhysicalDevice
  dev : @vk.VkDevice
  dfn : @vk.DeviceFn
  queue : @vk.VkQueue
  queue_family : UInt32
  messenger : @vk.VkDebugUtilsMessengerEXT
  caps : @types.DeviceCapabilities
  headless : Bool
  pool : @vk.VkCommandPool
  pipeline_cache : @vk.VkPipelineCache
  alloc : SubAllocator
  timestamp_period_ns : Float
  supports_timestamps : Bool
  // Deferred deletion: every queue submission bumps `submitted_gen`; whenever
  // a fence / idle wait proves work up to some generation finished,
  // `completed_gen` advances and queued destructors at or below it run.
  // Resources destroyed while `submitted_gen > completed_gen` stay alive (and
  // keep their allocator bytes) until then, so the GPU never sees a freed handle.
  mut submitted_gen : UInt64
  mut completed_gen : UInt64
  // Monotonic id handed to each offscreen command buffer so the per-pipeline
  // descriptor cache treats successive offscreen renders as distinct frames
  // (otherwise slot 0's set cursor would grow without bound).
  mut cmd_gen : UInt64
  deferred : Array[(UInt64, () -> Unit)]
  depth_stencil_vk_format : UInt32
}

///|
fn mark_submitted(d : VkDeviceState) -> UInt64 {
  d.submitted_gen = d.submitted_gen + (1 : UInt64)
  d.submitted_gen
}

///|
fn mark_completed(d : VkDeviceState, gen : UInt64) -> Unit {
  if gen > d.completed_gen {
    d.completed_gen = gen
  }
  if d.deferred.is_empty() {
    return
  }
  let keep : Array[(UInt64, () -> Unit)] = []
  let run : Array[() -> Unit] = []
  for entry in d.deferred {
    if entry.0 <= d.completed_gen {
      run.push(entry.1)
    } else {
      keep.push(entry)
    }
  }
  d.deferred.clear()
  for entry in keep {
    d.deferred.push(entry)
  }
  for f in run {
    f()
  }
}

///|
fn mark_idle(d : VkDeviceState) -> Unit {
  mark_completed(d, d.submitted_gen)
}

///|
fn defer_or_run(d : VkDeviceState, f : () -> Unit) -> Unit {
  if d.submitted_gen > d.completed_gen {
    d.deferred.push((d.submitted_gen, f))
  } else {
    f()
  }
}

fn max_samples_from_mask(mask : UInt32) -> Int {
  if (mask & (8 : UInt32)) != (0 : UInt32) {
    8
  } else if (mask & (4 : UInt32)) != (0 : UInt32) {
    4
  } else if (mask & (2 : UInt32)) != (0 : UInt32) {
    2
  } else {
    1
  }
}

fn has_instance_extension(name : String) -> Bool {
  let cnt = FixedArray::make(1, (0 : UInt32))
  let _ = @vk.vkEnumerateInstanceExtensionProperties(
    (0 : UInt64),
    cnt,
    @vk.VkExtensionProperties::null(),
  )
  let n = cnt[0].reinterpret_as_int()
  if n <= 0 {
    return false
  }
  let props = @vk.VkExtensionProperties::array(n)
  let _ = @vk.vkEnumerateInstanceExtensionProperties((0 : UInt64), cnt, props)
  let mut found = false
  for i = 0; i < n; i = i + 1 {
    if props.get_extensionName_string_at(i) == name {
      found = true
      break
    }
  }
  props.free()
  found
}

fn has_instance_layer(name : String) -> Bool {
  let cnt = FixedArray::make(1, (0 : UInt32))
  let _ = @vk.vkEnumerateInstanceLayerProperties(
    cnt,
    @vk.VkLayerProperties::null(),
  )
  let n = cnt[0].reinterpret_as_int()
  if n <= 0 {
    return false
  }
  let props = @vk.VkLayerProperties::array(n)
  let _ = @vk.vkEnumerateInstanceLayerProperties(cnt, props)
  let mut found = false
  for i = 0; i < n; i = i + 1 {
    if props.get_layerName_string_at(i) == name {
      found = true
      break
    }
  }
  props.free()
  found
}

fn create_device(desc : @types.DeviceDesc) -> VkDeviceState? {
  // Messages from instance creation onwards belong to this device's lifetime.
  g_vk_validation_errors.val = (0 : Int32)
  let na = @vk.VkAllocationCallbacks::null()
  let app = @vk.VkApplicationInfo::new()
  app.set_pApplicationName(@vk.cstr(desc.app_name))
  // Request Vulkan 1.3, but clamp to what the loader actually supports so a
  // 1.1/1.2 loader does not reject the instance with VK_ERROR_INCOMPATIBLE_DRIVER.
  // On such devices dynamicRendering + synchronization2 are enabled through
  // VK_KHR_dynamic_rendering / VK_KHR_synchronization2 below (M3 fallback).
  let mut req_api = (4206592 : UInt32) // VK_MAKE_API_VERSION(0, 1, 3, 0)
  let ver_out = FixedArray::make(1, (0 : UInt32))
  // Only clamp to a genuine 1.1/1.2 loader; if the query fails or reports 1.0,
  // keep requesting 1.3 (a 1.0 instance could not expose the 1.3 entry points).
  if @vk.vkEnumerateInstanceVersion(ver_out) == 0 &&
    ver_out[0] >= (4198400 : UInt32) &&
    ver_out[0] < req_api {
    req_api = ver_out[0]
  }
  app.set_apiVersion(req_api)

  let ext_arr : Array[String] = []
  let push_ext = fn(e : String) {
    if !ext_arr.contains(e) {
      ext_arr.push(e)
    }
  }
  // Surface extensions are intersected with what the loader actually reports:
  // asking for one the driver does not export makes vkCreateInstance fail
  // (matters on Android, where VK_KHR_android_surface is the only WSI path).
  if !desc.headless {
    let se = @win.surface_extensions()
    for i = 0; i < se.length(); i = i + 1 {
      if has_instance_extension(se[i]) {
        push_ext(se[i])
      }
    }
  }
  if has_instance_extension("VK_KHR_portability_enumeration") {
    push_ext("VK_KHR_portability_enumeration")
  }
  let use_debug = desc.validation && has_instance_extension("VK_EXT_debug_utils")
  if use_debug {
    push_ext("VK_EXT_debug_utils")
  }
  let exts = FixedArray::makei(ext_arr.length(), fn(i) { ext_arr[i] })
  let ici = @vk.VkInstanceCreateInfo::new()
  ici.set_pApplicationInfo(app)
  ici.set_enabledExtensionCount(exts.length().reinterpret_as_uint())
  if exts.length() > 0 {
    ici.set_ppEnabledExtensionNames(@vk.cstr_array(exts))
  }
  if desc.validation && has_instance_layer("VK_LAYER_KHRONOS_validation") {
    ici.set_enabledLayerCount((1 : UInt32))
    ici.set_ppEnabledLayerNames(@vk.cstr_array(["VK_LAYER_KHRONOS_validation"]))
  }
  if ext_arr.contains("VK_KHR_portability_enumeration") {
    ici.set_flags(@vk.VK_INSTANCE_CREATE_ENUMERATE_PORTABILITY_BIT_KHR)
  }
  let inst_out = FixedArray::make(1, @vk.VkInstance::null())
  let ir = @vk.vkCreateInstance(ici, na, inst_out)
  ici.free()
  app.free()
  if ir != 0 {
    let hint = if ir == @vk.VK_ERROR_INCOMPATIBLE_DRIVER.reinterpret_as_int() {
      " (VK_ERROR_INCOMPATIBLE_DRIVER: the Vulkan loader/driver is older than 1.3)"
    } else {
      ""
    }
    set_error("vkCreateInstance failed with code \{ir}\{hint}")
    return None
  }
  let inst = inst_out[0]
  let ifn = @vk.InstanceFn::load(inst)
  let messenger = if use_debug {
    @vk.create_debug_messenger(
      inst,
      ifn,
      @vk.VK_DEBUG_UTILS_MESSAGE_SEVERITY_WARNING_BIT_EXT |
      @vk.VK_DEBUG_UTILS_MESSAGE_SEVERITY_ERROR_BIT_EXT,
      @vk.VK_DEBUG_UTILS_MESSAGE_TYPE_GENERAL_BIT_EXT |
      @vk.VK_DEBUG_UTILS_MESSAGE_TYPE_VALIDATION_BIT_EXT |
      @vk.VK_DEBUG_UTILS_MESSAGE_TYPE_PERFORMANCE_BIT_EXT,
      (sev, _ty, data, _ud) => {
        let msg = @vk.read_cstr(data.get_pMessage())
        if (sev & @vk.VK_DEBUG_UTILS_MESSAGE_SEVERITY_ERROR_BIT_EXT) !=
          (0 : UInt32) {
          // Printed for a human, counted for the assertion. Warnings are still
          // printed only: they cover advisories (unused attachments, suboptimal
          // paths) that are not this project's to fix on every driver.
          g_vk_validation_errors.val = g_vk_validation_errors.val + (1 : Int32)
          println("[tycho_rhi/vk] VALIDATION: \{msg}")
        }
        (0 : UInt32)
      },
    )
  } else {
    @vk.VkDebugUtilsMessengerEXT::null()
  }

  let pc = FixedArray::make(1, (16 : UInt32))
  let pdevs = FixedArray::make(16, @vk.VkPhysicalDevice::null())
  let _ = (ifn.vkEnumeratePhysicalDevices)(inst, pc, pdevs)
  let pcount = pc[0].reinterpret_as_int()
  if pcount <= 0 {
    if use_debug {
      @vk.destroy_debug_messenger(inst, ifn, messenger)
    }
    (ifn.vkDestroyInstance)(inst, na)
    set_error("No Vulkan physical devices found")
    return None
  }

  let mut chosen_phys = pdevs[0]
  let mut chosen_qf : UInt32 = (0 : UInt32)
  let mut found_device = false
  let mut is_discrete = false
  let mut device_name = ""
  let mut api_version : UInt32 = (0 : UInt32)
  let mut driver_version : UInt32 = (0 : UInt32)
  let mut max_dim_2d = 0
  let mut max_samples = 1
  let mut max_aniso : Float = (1.0 : Float)
  let mut min_ubo_align = 256
  let mut timestamp_period_ns : Float = (1.0 : Float)
  let mut supports_timestamps = false
  for pi = 0; pi < pcount; pi = pi + 1 {
    let pd = pdevs[pi]
    let pprops = @vk.VkPhysicalDeviceProperties::new()
    (ifn.vkGetPhysicalDeviceProperties)(pd, pprops)
    let discrete = pprops.get_deviceType() ==
      @vk.VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU
    let limits = pprops.get_limits()
    let dname = pprops.get_deviceName_string()
    let api_v = pprops.get_apiVersion()
    let drv_v = pprops.get_driverVersion()
    let dim_2d = limits.get_maxImageDimension2D().reinterpret_as_int()
    let msaa = max_samples_from_mask(limits.get_framebufferColorSampleCounts())
    let aniso = limits.get_maxSamplerAnisotropy()
    let ubo_align = limits.get_minUniformBufferOffsetAlignment().to_int()
    let ts_period = limits.get_timestampPeriod()
    pprops.free()
    let qfc = FixedArray::make(1, (0 : UInt32))
    (ifn.vkGetPhysicalDeviceQueueFamilyProperties)(
      pd,
      qfc,
      @vk.VkQueueFamilyProperties::null(),
    )
    let qn = qfc[0].reinterpret_as_int()
    if qn <= 0 {
      continue
    }
    let qprops = @vk.VkQueueFamilyProperties::array(qn)
    (ifn.vkGetPhysicalDeviceQueueFamilyProperties)(pd, qfc, qprops)
    for qi = 0; qi < qn; qi = qi + 1 {
      let flags = qprops.get_queueFlags_at(qi)
      if (flags & (@vk.VK_QUEUE_GRAPHICS_BIT | @vk.VK_QUEUE_COMPUTE_BIT)) ==
        (@vk.VK_QUEUE_GRAPHICS_BIT | @vk.VK_QUEUE_COMPUTE_BIT) {
        if !found_device || (!is_discrete && discrete) {
          chosen_phys = pd
          chosen_qf = qi.reinterpret_as_uint()
          found_device = true
          is_discrete = discrete
          device_name = dname
          api_version = api_v
          driver_version = drv_v
          max_dim_2d = dim_2d
          max_samples = msaa
          max_aniso = aniso
          min_ubo_align = if ubo_align > 0 { ubo_align } else { 256 }
          timestamp_period_ns = ts_period
          supports_timestamps = qprops.get_timestampValidBits_at(qi) !=
            (0 : UInt32) &&
            ts_period > (0.0 : Float)
        }
        break
      }
    }
    qprops.free()
  }
  if !found_device {
    if use_debug {
      @vk.destroy_debug_messenger(inst, ifn, messenger)
    }
    (ifn.vkDestroyInstance)(inst, na)
    set_error("No physical device with a GRAPHICS|COMPUTE queue family")
    return None
  }

  // dynamicRendering + synchronization2 are required by the RHI. On a 1.3
  // device they are core (Vulkan13Features); on 1.1/1.2 they come from the
  // VK_KHR_dynamic_rendering / VK_KHR_synchronization2 extensions, whose feature
  // structs we also chain so the same query reports them. Unsupported structs
  // are left zeroed by the driver, so chaining all of them is safe.
  let below_13 = api_version < (4206592 : UInt32)
  let below_12 = api_version < (4202496 : UInt32)
  let f13q = @vk.VkPhysicalDeviceVulkan13Features::new()
  let f12q = @vk.VkPhysicalDeviceVulkan12Features::new()
  let drq = @vk.VkPhysicalDeviceDynamicRenderingFeatures::new()
  let s2q = @vk.VkPhysicalDeviceSynchronization2Features::new()
  f12q.set_pNext(f13q.as_ptr())
  f13q.set_pNext(drq.as_ptr())
  drq.set_pNext(s2q.as_ptr())
  let f2 = @vk.VkPhysicalDeviceFeatures2::new()
  f2.set_pNext(f12q.as_ptr())
  (ifn.vkGetPhysicalDeviceFeatures2)(chosen_phys, f2)
  let core_feat = f2.get_features()
  let has_dyn = if f13q.get_dynamicRendering() != (0 : UInt32) {
    (1 : UInt32)
  } else {
    drq.get_dynamicRendering()
  }
  let has_sync2 = if f13q.get_synchronization2() != (0 : UInt32) {
    (1 : UInt32)
  } else {
    s2q.get_synchronization2()
  }
  let supports_anisotropy = core_feat.get_samplerAnisotropy() != (0 : UInt32)
  // 1.2-only features (indirect count, descriptor indexing) are unavailable on
  // a 1.1 device; gate them on the device API version.
  let has_draw_indirect_count = !below_12 &&
    f12q.get_drawIndirectCount() != (0 : UInt32)
  let supports_indirect_draw = core_feat.get_multiDrawIndirect() !=
    (0 : UInt32) &&
    has_draw_indirect_count
  let mut bindless_limits_ok = false
  if !below_12 {
    let p12 = @vk.VkPhysicalDeviceVulkan12Properties::new()
    let p2 = @vk.VkPhysicalDeviceProperties2::new()
    p2.set_pNext(p12.as_ptr())
    (ifn.vkGetPhysicalDeviceProperties2)(chosen_phys, p2)
    let min_bindless : UInt32 = (256 : UInt32)
    bindless_limits_ok = p12.get_maxPerStageDescriptorUpdateAfterBindSamplers() >=
      min_bindless &&
      p12.get_maxPerStageDescriptorUpdateAfterBindSampledImages() >=
      min_bindless &&
      p12.get_maxDescriptorSetUpdateAfterBindSamplers() >= min_bindless &&
      p12.get_maxDescriptorSetUpdateAfterBindSampledImages() >= min_bindless
    p2.free()
    p12.free()
  }
  let supports_bindless = !below_12 &&
    bindless_limits_ok &&
    f12q.get_descriptorIndexing() != (0 : UInt32) &&
    f12q.get_shaderSampledImageArrayNonUniformIndexing() != (0 : UInt32) &&
    f12q.get_descriptorBindingPartiallyBound() != (0 : UInt32) &&
    f12q.get_descriptorBindingSampledImageUpdateAfterBind() != (0 : UInt32) &&
    f12q.get_runtimeDescriptorArray() != (0 : UInt32)
  f2.free()
  f12q.free()
  f13q.free()
  drq.free()
  s2q.free()
  let d24_props = @vk.VkFormatProperties::new()
  (ifn.vkGetPhysicalDeviceFormatProperties)(
    chosen_phys,
    @vk.VK_FORMAT_D24_UNORM_S8_UINT,
    d24_props,
  )
  let depth_stencil_vk_format = if (
      d24_props.get_optimalTilingFeatures() &
      @vk.VK_FORMAT_FEATURE_DEPTH_STENCIL_ATTACHMENT_BIT
    ) != (0 : UInt32) {
    @vk.VK_FORMAT_D24_UNORM_S8_UINT
  } else {
    @vk.VK_FORMAT_D32_SFLOAT_S8_UINT
  }
  d24_props.free()
  if has_dyn == (0 : UInt32) || has_sync2 == (0 : UInt32) {
    if use_debug {
      @vk.destroy_debug_messenger(inst, ifn, messenger)
    }
    (ifn.vkDestroyInstance)(inst, na)
    set_error(
      "Physical device lacks dynamicRendering or synchronization2 (Vulkan 1.3 core or VK_KHR_dynamic_rendering + VK_KHR_synchronization2)",
    )
    return None
  }

  let caps : @types.DeviceCapabilities = {
    device_name,
    is_discrete,
    api_version,
    driver_version,
    max_image_dimension_2d: max_dim_2d,
    max_framebuffer_samples: max_samples,
    max_sampler_anisotropy: max_aniso,
    min_uniform_buffer_offset_alignment: min_ubo_align,
    supports_anisotropy,
    supports_indirect_draw,
    supports_bindless,
    supports_mesh_shader: false,
    supports_ray_query: false,
  }

  let priority = FixedArray::make(1, (1.0 : Float))
  let qci = @vk.VkDeviceQueueCreateInfo::new()
  qci.set_queueFamilyIndex(chosen_qf)
  qci.set_queueCount((1 : UInt32))
  qci.set_pQueuePriorities(priority)
  // Enable dynamicRendering + synchronization2 either as 1.3 core features or,
  // on a 1.1/1.2 device, through the promoted KHR extensions. The pNext chain
  // head (`feat_head`) only includes structs valid for the device API version.
  let f13 = @vk.VkPhysicalDeviceVulkan13Features::new()
  let f12 = @vk.VkPhysicalDeviceVulkan12Features::new()
  let dynf = @vk.VkPhysicalDeviceDynamicRenderingFeatures::new()
  let s2 = @vk.VkPhysicalDeviceSynchronization2Features::new()
  if has_draw_indirect_count {
    f12.set_drawIndirectCount((1 : UInt32))
  }
  if supports_bindless {
    f12.set_descriptorIndexing((1 : UInt32))
    f12.set_shaderSampledImageArrayNonUniformIndexing((1 : UInt32))
    f12.set_descriptorBindingPartiallyBound((1 : UInt32))
    f12.set_descriptorBindingSampledImageUpdateAfterBind((1 : UInt32))
    f12.set_runtimeDescriptorArray((1 : UInt32))
  }
  let mut feat_head : UInt64 = (0 : UInt64)
  if below_13 {
    dynf.set_dynamicRendering((1 : UInt32))
    s2.set_synchronization2((1 : UInt32))
    dynf.set_pNext(s2.as_ptr())
    if below_12 {
      feat_head = dynf.as_ptr()
    } else {
      f12.set_pNext(dynf.as_ptr())
      feat_head = f12.as_ptr()
    }
  } else {
    f13.set_dynamicRendering((1 : UInt32))
    f13.set_synchronization2((1 : UInt32))
    f12.set_pNext(f13.as_ptr())
    feat_head = f12.as_ptr()
  }
  let enabled_feats = @vk.VkPhysicalDeviceFeatures::new()
  if supports_anisotropy {
    enabled_feats.set_samplerAnisotropy((1 : UInt32))
  }
  if core_feat.get_multiDrawIndirect() != (0 : UInt32) {
    enabled_feats.set_multiDrawIndirect((1 : UInt32))
  }
  let dev_exts : Array[String] = []
  if has_device_extension(ifn, chosen_phys, "VK_KHR_portability_subset") {
    dev_exts.push("VK_KHR_portability_subset")
  }
  if !desc.headless {
    dev_exts.push("VK_KHR_swapchain")
  }
  if below_13 {
    dev_exts.push("VK_KHR_dynamic_rendering")
    dev_exts.push("VK_KHR_synchronization2")
  }
  let dci = @vk.VkDeviceCreateInfo::new()
  dci.set_pNext(feat_head)
  dci.set_queueCreateInfoCount((1 : UInt32))
  dci.set_pQueueCreateInfos(qci)
  dci.set_pEnabledFeatures(enabled_feats)
  if dev_exts.length() > 0 {
    let dext_arr = FixedArray::makei(dev_exts.length(), fn(i) { dev_exts[i] })
    dci.set_enabledExtensionCount(dext_arr.length().reinterpret_as_uint())
    dci.set_ppEnabledExtensionNames(@vk.cstr_array(dext_arr))
  }
  let dev_out = FixedArray::make(1, @vk.VkDevice::null())
  let dr = (ifn.vkCreateDevice)(chosen_phys, dci, na, dev_out)
  dci.free()
  enabled_feats.free()
  f12.free()
  f13.free()
  dynf.free()
  s2.free()
  qci.free()
  if dr != 0 {
    if use_debug {
      @vk.destroy_debug_messenger(inst, ifn, messenger)
    }
    (ifn.vkDestroyInstance)(inst, na)
    set_error("vkCreateDevice failed with code \{dr}")
    return None
  }
  let dev = dev_out[0]
  let dfn = @vk.DeviceFn::load(dev)
  let queue_out = FixedArray::make(1, @vk.VkQueue::null())
  (dfn.vkGetDeviceQueue)(dev, chosen_qf, (0 : UInt32), queue_out)
  // Shared pool for one-shot transfers (buffer staging) and the swapchain batch.
  let cpci = @vk.VkCommandPoolCreateInfo::new()
  cpci.set_queueFamilyIndex(chosen_qf)
  cpci.set_flags(@vk.VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT)
  let pool_out = FixedArray::make(1, @vk.VkCommandPool::null())
  let pr = (dfn.vkCreateCommandPool)(dev, cpci, na, pool_out)
  cpci.free()
  if pr != 0 {
    (dfn.vkDestroyDevice)(dev, na)
    if use_debug {
      @vk.destroy_debug_messenger(inst, ifn, messenger)
    }
    (ifn.vkDestroyInstance)(inst, na)
    set_error("vkCreateCommandPool failed with code \{pr}")
    return None
  }
  // Pipeline cache: reuse the serialized blob when the caller provides one and
  // fall back to an empty cache (or none) rather than failing device creation.
  let cache_ci = @vk.VkPipelineCacheCreateInfo::new()
  if desc.pipeline_cache.length() > 0 {
    cache_ci.set_initialDataSize(desc.pipeline_cache.length().to_uint64())
    cache_ci.set_pInitialData(@vk.bytes_ptr(desc.pipeline_cache))
  }
  let cache_out = FixedArray::make(1, @vk.VkPipelineCache::null())
  let cr = (dfn.vkCreatePipelineCache)(dev, cache_ci, na, cache_out)
  cache_ci.free()
  let pipeline_cache = if cr == 0 {
    cache_out[0]
  } else {
    @vk.VkPipelineCache::null()
  }
  Some(
    {
      inst,
      ifn,
      phys: chosen_phys,
      dev,
      dfn,
      queue: queue_out[0],
      queue_family: chosen_qf,
      messenger,
      caps,
      headless: desc.headless,
      pool: pool_out[0],
      pipeline_cache,
      alloc: SubAllocator::new(dev, dfn, ifn, chosen_phys),
      timestamp_period_ns,
      supports_timestamps,
      submitted_gen: (0 : UInt64),
      completed_gen: (0 : UInt64),
      cmd_gen: (0 : UInt64),
      deferred: [],
      depth_stencil_vk_format,
    },
  )
}

fn has_device_extension(
  ifn : @vk.InstanceFn,
  phys : @vk.VkPhysicalDevice,
  name : String,
) -> Bool {
  let cnt = FixedArray::make(1, (0 : UInt32))
  let _ = (ifn.vkEnumerateDeviceExtensionProperties)(
    phys,
    (0 : UInt64),
    cnt,
    @vk.VkExtensionProperties::null(),
  )
  let n = cnt[0].reinterpret_as_int()
  if n <= 0 {
    return false
  }
  let props = @vk.VkExtensionProperties::array(n)
  let _ = (ifn.vkEnumerateDeviceExtensionProperties)(
    phys,
    (0 : UInt64),
    cnt,
    props,
  )
  let mut found = false
  for i = 0; i < n; i = i + 1 {
    if props.get_extensionName_string_at(i) == name {
      found = true
      break
    }
  }
  props.free()
  found
}

