// Native backend — device batch.
//
// This is the first real implementation of the virtual backend ABI: instance
// creation, physical-device selection, device + queue creation and capabilities.
// Everything else in this package still aborts (see `impl.mbt`), and the
// sub-allocator / command pool / pipeline cache arrive with the resource batch.
//
// Only Vulkan is ported. `NativeDevice` exists so the DX12 and WebGPU batches
// have one place to land: the kind is chosen once at device creation and every
// entry point dispatches on it.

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
}

// A device id owns exactly one backend for its lifetime: the kind is fixed when
// the device is created, so every resource entry point can resolve it from the
// owning device instead of taking a kind argument.
priv enum NativeDevice {
  Vulkan(VkDeviceState)
  Wgpu(WgpuDeviceState)
}

fn NativeDevice::kind(self : NativeDevice) -> @types.BackendKind {
  match self {
    Vulkan(_) => @types.BackendKind::Vulkan
    Wgpu(_) => @types.BackendKind::WebGpu
  }
}

// id = index + 1; slot 0 is never handed out so `0` stays the failure value the
// virtual ABI relies on.
let g_devices : Ref[Array[NativeDevice?]] = Ref([])
let g_last_error : Ref[String] = Ref("")

fn set_error(msg : String) -> Unit {
  g_last_error.val = msg
}

///|
pub fn backend_last_error() -> String {
  g_last_error.val
}

fn store_device(state : VkDeviceState) -> UInt64 {
  g_devices.val.push(Some(NativeDevice::Vulkan(state)))
  g_devices.val.length().to_uint64()
}

fn store_wgpu_device(state : WgpuDeviceState) -> UInt64 {
  g_devices.val.push(Some(NativeDevice::Wgpu(state)))
  g_devices.val.length().to_uint64()
}

fn peek_native(id : UInt64) -> NativeDevice? {
  let index = id.to_int() - 1
  if index < 0 || index >= g_devices.val.length() {
    None
  } else {
    g_devices.val[index]
  }
}

// Vulkan-only view of a device id. Every entry point that still only speaks
// Vulkan goes through this, so a WebGPU device reaching one of them reports the
// kind mismatch instead of looking like a bad handle.
fn peek_vulkan(id : UInt64) -> VkDeviceState? {
  match peek_native(id) {
    Some(Vulkan(state)) => Some(state)
    Some(other) => {
      set_error(
        "device \{id} is a \{backend_name(other.kind())} device: this entry point is Vulkan-only so far",
      )
      None
    }
    None => None
  }
}

fn empty_caps() -> @types.DeviceCapabilities {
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
  let na = @vk.VkAllocationCallbacks::null()
  let app = @vk.VkApplicationInfo::new()
  app.set_pApplicationName(@vk.cstr(desc.app_name))
  app.set_apiVersion((4206592 : UInt32)) // VK_MAKE_API_VERSION(0, 1, 3, 0)

  let ext_arr : Array[String] = []
  let push_ext = fn(e : String) {
    if !ext_arr.contains(e) {
      ext_arr.push(e)
    }
  }
  // TODO(M2): replace with `tycho_plat` capability resolution once the platform
  // layer exposes the loader's instance extension list.
  if !desc.headless {
    let se = @win.surface_extensions()
    for i = 0; i < se.length(); i = i + 1 {
      push_ext(se[i])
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

  // Vulkan 1.3 dynamic rendering + synchronization2 are required by the RHI.
  let f13q = @vk.VkPhysicalDeviceVulkan13Features::new()
  let f12q = @vk.VkPhysicalDeviceVulkan12Features::new()
  f12q.set_pNext(f13q.as_ptr())
  let f2 = @vk.VkPhysicalDeviceFeatures2::new()
  f2.set_pNext(f12q.as_ptr())
  (ifn.vkGetPhysicalDeviceFeatures2)(chosen_phys, f2)
  let core_feat = f2.get_features()
  let has_dyn = f13q.get_dynamicRendering()
  let has_sync2 = f13q.get_synchronization2()
  let supports_anisotropy = core_feat.get_samplerAnisotropy() != (0 : UInt32)
  let has_draw_indirect_count = f12q.get_drawIndirectCount() != (0 : UInt32)
  let supports_indirect_draw = core_feat.get_multiDrawIndirect() !=
    (0 : UInt32) &&
    has_draw_indirect_count
  f2.free()
  f12q.free()
  f13q.free()
  if has_dyn == (0 : UInt32) || has_sync2 == (0 : UInt32) {
    if use_debug {
      @vk.destroy_debug_messenger(inst, ifn, messenger)
    }
    (ifn.vkDestroyInstance)(inst, na)
    set_error("Physical device lacks Vulkan 1.3 dynamicRendering or synchronization2")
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
    // Enabled with the resource batch: bindless / mesh / ray query feature
    // chains are validated and requested there.
    supports_bindless: false,
    supports_mesh_shader: false,
    supports_ray_query: false,
  }

  let priority = FixedArray::make(1, (1.0 : Float))
  let qci = @vk.VkDeviceQueueCreateInfo::new()
  qci.set_queueFamilyIndex(chosen_qf)
  qci.set_queueCount((1 : UInt32))
  qci.set_pQueuePriorities(priority)
  let f13 = @vk.VkPhysicalDeviceVulkan13Features::new()
  f13.set_dynamicRendering((1 : UInt32))
  f13.set_synchronization2((1 : UInt32))
  let f12 = @vk.VkPhysicalDeviceVulkan12Features::new()
  if has_draw_indirect_count {
    f12.set_drawIndirectCount((1 : UInt32))
  }
  f12.set_pNext(f13.as_ptr())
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
  let dci = @vk.VkDeviceCreateInfo::new()
  dci.set_pNext(f12.as_ptr())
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

///|
pub fn backend_device_new(app_name : String, validation : Bool) -> UInt64 {
  backend_device_new_desc(
    @types.DeviceDesc::new(app_name, validation~, backend=@types.BackendKind::Vulkan),
  )
}

///|
pub fn backend_device_new_desc(desc : @types.DeviceDesc) -> UInt64 {
  // The kind is honoured, never substituted: a request that asks for DX12 or
  // WebGPU must not quietly receive a Vulkan device. Vulkan and WebGPU have a
  // device batch; DX12 still answers with an explicit error.
  match desc.backend {
    @types.BackendKind::Vulkan =>
      match create_device(desc) {
        Some(state) => store_device(state)
        None => (0 : UInt64)
      }
    @types.BackendKind::WebGpu =>
      match create_wgpu_device(desc) {
        Some(state) => store_wgpu_device(state)
        None => (0 : UInt64)
      }
    other => {
      set_error(
        "native backend cannot serve a \{backend_name(other)} device: DX12 is not ported yet",
      )
      (0 : UInt64)
    }
  }
}

fn backend_name(kind : @types.BackendKind) -> String {
  match kind {
    @types.BackendKind::Vulkan => "vulkan"
    @types.BackendKind::Dx12 => "dx12"
    @types.BackendKind::WebGpu => "webgpu"
  }
}

///|
pub fn backend_device_destroy(id : UInt64) -> Unit {
  match peek_native(id) {
    Some(Wgpu(state)) => {
      destroy_wgpu_device(state)
      g_devices.val[id.to_int() - 1] = None
    }
    Some(Vulkan(d)) => {
      let na = @vk.VkAllocationCallbacks::null()
      let _ = (d.dfn.vkDeviceWaitIdle)(d.dev)
      d.alloc.destroy()
      if d.pipeline_cache.as_ptr() != (0 : UInt64) {
        (d.dfn.vkDestroyPipelineCache)(d.dev, d.pipeline_cache, na)
      }
      (d.dfn.vkDestroyCommandPool)(d.dev, d.pool, na)
      (d.dfn.vkDestroyDevice)(d.dev, na)
      if d.messenger.as_ptr() != (0 : UInt64) {
        @vk.destroy_debug_messenger(d.inst, d.ifn, d.messenger)
      }
      (d.ifn.vkDestroyInstance)(d.inst, na)
      g_devices.val[id.to_int() - 1] = None
    }
    None => set_error("backend_device_destroy: unknown device id")
  }
}

///|
pub fn backend_device_backend(id : UInt64) -> @types.BackendKind {
  match peek_native(id) {
    Some(device) => device.kind()
    None => @types.BackendKind::Vulkan
  }
}

///|
pub fn backend_device_capabilities(id : UInt64) -> @types.DeviceCapabilities {
  match peek_native(id) {
    Some(Vulkan(d)) => d.caps
    Some(Wgpu(state)) => state.caps
    None => empty_caps()
  }
}

///|
pub fn backend_device_allocator_stats_a(id : UInt64) -> Int32 {
  // wgpu owns its memory, so there are no blocks to report; answering zero is
  // the honest value and must not be reported as a bad handle.
  match peek_native(id) {
    Some(Vulkan(d)) => {
      let (blocks, _) = d.alloc.stats()
      blocks
    }
    Some(Wgpu(_)) => (0 : Int32)
    None => (0 : Int32)
  }
}

///|
pub fn backend_device_allocator_stats_b(id : UInt64) -> Int32 {
  match peek_native(id) {
    Some(Vulkan(d)) => {
      let (_, active) = d.alloc.stats()
      active
    }
    Some(Wgpu(_)) => (0 : Int32)
    None => (0 : Int32)
  }
}

///|
pub fn backend_device_allocator_used_bytes(id : UInt64) -> UInt64 {
  match peek_native(id) {
    Some(Vulkan(d)) => d.alloc.used_bytes()
    Some(Wgpu(_)) => (0 : UInt64)
    None => (0 : UInt64)
  }
}
