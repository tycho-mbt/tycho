// Native backend — WebGPU device batch.
//
// wgpu-native (or Dawn) is loaded through `@wgpu`, which reports `available()`
// only when the shared library could be resolved. That is the load half of the
// availability model; the functional half is which batches this file implements
// so far — today only device creation and capabilities.
//
// Unlike Vulkan there is no sub-allocator here: wgpu owns its memory, so the
// allocator statistics ABI answers zero for a WebGPU device instead of
// pretending to track blocks.

priv struct WgpuDeviceState {
  device : @wgpu.Device
  caps : @types.DeviceCapabilities
}

fn wgpu_error_text(what : String, error : @wgpu.WgpuError) -> String {
  "\{what} failed: \{error}"
}

fn create_wgpu_device(desc : @types.DeviceDesc) -> WgpuDeviceState? {
  if !@wgpu.available() {
    set_error(
      "the WebGPU backend needs libwgpu_native or libwebgpu_dawn: \{@wgpu.last_error()}",
    )
    return None
  }
  let device = try {
    @wgpu.Device::create(desc.app_name, validation=desc.validation)
  } catch {
    e => {
      set_error(wgpu_error_text("creating the WebGPU device", e))
      return None
    }
  }
  let caps : @types.DeviceCapabilities = {
    device_name: device.adapter_name(),
    // The C ABI surface we bind does not expose the discrete/integrated split
    // yet; reporting discrete keeps the 3D heuristics off the low-end path.
    is_discrete: true,
    api_version: (0 : UInt32),
    driver_version: (0 : UInt32),
    max_image_dimension_2d: device.max_texture_dimension_2d(),
    max_framebuffer_samples: 1,
    max_sampler_anisotropy: (16.0 : Float),
    min_uniform_buffer_offset_alignment: device.min_uniform_buffer_offset_alignment(),
    supports_anisotropy: true,
    // Indirect draws and timestamps exist in WebGPU but this backend does not
    // wire them up, so the capabilities say false rather than promise them.
    supports_indirect_draw: false,
    supports_bindless: false,
    supports_mesh_shader: false,
    supports_ray_query: false,
  }
  Some({ device, caps })
}

fn destroy_wgpu_device(state : WgpuDeviceState) -> Unit {
  let _ = state.device.wait_idle()
  state.device.destroy()
}

///|
/// wgpu validates lazily and only aborts when the invalid object is used, so this
/// is the only way to see *why* a pipeline was rejected without dying.
fn wgpu_device_validation_errors(id : UInt64) -> Int32 {
  match peek_native(id) {
    Some(Wgpu(state)) => {
      let count = state.device.validation_errors()
      if count > 0 {
        set_error(@wgpu.last_error())
      }
      count
    }
    _ => (0 : Int32)
  }
}
