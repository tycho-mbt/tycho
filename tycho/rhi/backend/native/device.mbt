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
