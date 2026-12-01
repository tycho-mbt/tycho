// Planned Apple Metal RHI driver (macOS & iOS).
//
// Architecture seam reserved for the native Metal backend:
//   * Shader language: `@types.ShaderLanguage::Msl`
//   * Desktop surface: `CAMetalLayer*` from Cocoa (`ExternalSurfaceKind::MetalLayer` or `@win`)
//   * Mobile (iOS) surface: host-owned UIKit `CAMetalLayer*` via `SwapchainDesc.external_surface`
//   * Binding module (planned): `laplaceliu/tycho_metal` (MTLDevice, MTLCommandQueue,
//     MTLRenderPipelineState, CAMetalDrawable, MTLHeap)
//
// Until `laplaceliu/tycho_metal` lands, requesting `BackendKind::Metal` fails
// explicitly with a descriptive message rather than silently falling back to
// Vulkan/MoltenVK.

///|
pub struct MetalDriver {
  priv mut err : String
}

///|
pub fn MetalDriver::new() -> MetalDriver {
  { err: "" }
}

///|
pub impl @driver.RhiDriver for MetalDriver with kind(_self) {
  @types.BackendKind::Metal
}

///|
pub impl @driver.RhiDriver for MetalDriver with name(_self) {
  "metal"
}

///|
pub impl @driver.RhiDriver for MetalDriver with last_error(self) {
  self.err
}

///|
pub impl @driver.RhiDriver for MetalDriver with set_error(self, msg) {
  self.err = msg
}

///|
pub impl @driver.RhiDriver for MetalDriver with device_new_desc(self, _desc) {
  self.err = "native Metal driver is planned (macOS/iOS seam reserved); use Vulkan (MoltenVK) or WebGPU for now"
  (0 : UInt64)
}

///|
pub impl @driver.RhiDriver for MetalDriver with device_destroy(_self, _id) {
  ()
}

///|
pub impl @driver.RhiDriver for MetalDriver with device_capabilities(_self, _id) {
  @driver.empty_capabilities()
}
