// JS target driver registry.
//
// Registers the browser WebGPU driver with default fallback enabled so
// target-agnostic scenes calling `DeviceDesc::new("app")` work seamlessly
// without branching on the compilation target.

let g_router : @driver.DriverRouter = @driver.DriverRouter::new(
  [@wgpu_js.WgpuJsDriver::new()],
  allow_default_fallback=true,
)
