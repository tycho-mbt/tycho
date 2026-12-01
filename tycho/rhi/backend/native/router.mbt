// Native target driver registry.
//
// Registers every native `RhiDriver` implementation into the shared
// `DriverRouter`. Each driver is isolated in its own package and receives
// a distinct 16-bit tag slot in packed 64-bit resource handles, enabling O(1)
// dispatch and compile-time isolation between Vulkan, DX12, WebGPU-native,
// and planned Metal (macOS/iOS) / Android (Vulkan ANativeWindow).

let g_router : @driver.DriverRouter = @driver.DriverRouter::new(
  [
    @vk_drv.VulkanDriver::new(),
    @dx12_drv.Dx12Driver::new(),
    @wgpu_drv.WgpuNativeDriver::new(),
    @metal_drv.MetalDriver::new(),
  ],
  allow_default_fallback=false,
)
