// End-to-end probe for the split RHI: core -> virtual backend -> Vulkan.
//
// Creates a headless Vulkan device through `@rhi` (which only knows the virtual
// ABI), prints its capabilities and destroys it. Hosts without a Vulkan 1.3
// driver print SKIP instead of failing, matching the repo convention.

fn main {
  let desc = @types.DeviceDesc::new("tycho-rhi-smoke", headless=true)
  try {
    let dev = @rhi.Device::new_desc(desc)
    let caps = dev.capabilities()
    println(
      "device: \{caps.device_name} api=\{caps.api_version} discrete=\{caps.is_discrete}",
    )
    println(
      "limits: max2d=\{caps.max_image_dimension_2d} samples=\{caps.max_framebuffer_samples} ubo_align=\{caps.min_uniform_buffer_offset_alignment}",
    )
    println(
      "features: aniso=\{caps.supports_anisotropy} indirect=\{caps.supports_indirect_draw}",
    )
    dev.destroy()
    println("device destroyed")
  } catch {
    _ => println("SKIP: no Vulkan 1.3 device on this host")
  }
  println("backend last error: \"\{@rhi.last_backend_error()}\"")
}
