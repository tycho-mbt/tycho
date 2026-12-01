// Browser RHI backend — device and swapchain batches.
//
// WebGPU creates devices asynchronously (`requestAdapter` / `requestDevice` both
// return Promises) while the virtual ABI is synchronous, so a handle is handed
// out immediately and the device starts its life *pending*:
//
//   backend_device_new_desc -> id, with the request kicked off in JS
//   backend_device_capabilities / create_swapchain while pending -> empty / 0
//                                 without setting an error, so a caller can tell
//                                 "not ready yet" from "failed"
//
// A caller loops on `capabilities().device_name` being non-empty. The alternative
// -- blocking the main thread on `Atomics.wait` -- deadlocks a browser tab and
// was rejected in roadmap/spikes/m3-plat-js-backend.md.

let g_last_error : Ref[String] = Ref("")

fn set_error(msg : String) -> Unit {
  g_last_error.val = msg
}

extern "js" fn js_sticky_error() -> String =
  "() => { const r = globalThis.__tycho_rhi; const e = r && r.err ? r.err : ''; if (r) r.err = ''; return e; }"

///|
pub fn backend_last_error() -> String {
  // Some failures are only known to JS: WebGPU validates pipelines and shaders on
  // its own schedule, so the error arrives through an error scope rather than a
  // return code. Reporting it here keeps one channel for "why did that fail".
  let own = g_last_error.val
  if own != "" {
    return own
  }
  js_sticky_error()
}

extern "js" fn js_gpu_available() -> Bool =
  "() => (typeof navigator !== 'undefined' && !!navigator.gpu)"

extern "js" fn js_device_begin(app : String) -> Int =
  "(app) => { const g = globalThis; if (!g.__tycho_rhi) { g.__tycho_rhi = { devs: [], scs: [] }; } if (typeof navigator === 'undefined' || !navigator.gpu) return 0; const d = { app, state: 0, dev: null, name: '', max2d: 0, align: 0 }; g.__tycho_rhi.devs.push(d); const i = g.__tycho_rhi.devs.length - 1; navigator.gpu.requestAdapter().then((a) => { if (!a) { d.state = 2; return null; } return a.requestDevice().then((dev) => { d.dev = dev; d.state = 1; d.max2d = 2048; d.align = 256; d.verrs = 0; try { dev.addEventListener('uncapturederror', (ev) => { d.verrs = (d.verrs || 0) + 1; const m = ev && ev.error && ev.error.message ? ev.error.message : String(ev && ev.error); const r1 = globalThis.__tycho_rhi; if (r1 && !r1.err) r1.err = 'WebGPU: ' + m; try { console.error('[tycho_rhi/wgpu] VALIDATION: ' + m); } catch (e2) {} }); } catch (e) {} dev.limits && (d.max2d = dev.limits.maxTextureDimension2D || 2048); d.name = (a.info && a.info.device) ? (a.info.device + ' ' + (a.info.description || '')).trim() : 'webgpu-adapter'; }); }).catch(() => { d.state = 2; }); return i + 1; }"

// The validation signal, the same way the Vulkan backend gets it from the
// layer's debug messenger. WebGPU reports device errors as `uncapturederror`
// events instead of throwing, so without a listener a rejected run looked
// clean: `validation_errors()` was a literal 0 while the browser was quietly
// invalidating command buffers.
extern "js" fn js_validation_errors(id : Int) -> Int =
  "(id) => { const r = globalThis.__tycho_rhi; const d = r && r.devs ? r.devs[id - 1] : null; return d && d.verrs ? d.verrs : 0; }"

extern "js" fn js_device_state(id : Int) -> Int =
  "(id) => { const d = globalThis.__tycho_rhi.devs[id - 1]; return d ? d.state : 2; }"

extern "js" fn js_device_name(id : Int) -> String =
  "(id) => { const d = globalThis.__tycho_rhi.devs[id - 1]; return d ? d.name : ''; }"

extern "js" fn js_device_max2d(id : Int) -> Int =
  "(id) => { const d = globalThis.__tycho_rhi.devs[id - 1]; return d ? d.max2d : 0; }"

extern "js" fn js_device_align(id : Int) -> Int =
  "(id) => { const d = globalThis.__tycho_rhi.devs[id - 1]; return d ? d.align : 0; }"

extern "js" fn js_device_destroy(id : Int) -> Unit =
  "(id) => { const d = globalThis.__tycho_rhi.devs[id - 1]; if (!d) return; if (d.dev && d.dev.destroy) d.dev.destroy(); d.state = 2; }"

extern "js" fn js_swapchain_create(dev : Int, title : String, w : Int, h : Int) -> Int =
  "(dev, title, w, h) => { const g = globalThis; if (typeof document === 'undefined') return -1; const d = g.__tycho_rhi.devs[dev - 1]; if (!d || d.state !== 1) return -1; const c = document.createElement('canvas'); c.width = w; c.height = h; document.body.appendChild(c); if (title) document.title = title; const ctx = c.getContext('webgpu'); if (!ctx) return -1; const fmt = navigator.gpu.getPreferredCanvasFormat(); ctx.configure({ device: d.dev, format: fmt, alphaMode: 'opaque', usage: 0x10 | 0x02 | 0x01 }); g.__tycho_rhi.scs.push({ c, ctx, dev: d, w, h, fmt }); return g.__tycho_rhi.scs.length - 1; }"

extern "js" fn js_swapchain_destroy(id : Int) -> Unit =
  "(id) => { const s = globalThis.__tycho_rhi.scs[id]; if (!s) return; if (s.ctx && s.ctx.unconfigure) s.ctx.unconfigure(); s.c.remove(); globalThis.__tycho_rhi.scs[id] = null; }"

extern "js" fn js_swapchain_w(id : Int) -> Int =
  "(id) => { const s = globalThis.__tycho_rhi.scs[id]; return s ? s.w : 0; }"

extern "js" fn js_swapchain_h(id : Int) -> Int =
  "(id) => { const s = globalThis.__tycho_rhi.scs[id]; return s ? s.h : 0; }"

extern "js" fn js_swapchain_bgra(id : Int) -> Bool =
  "(id) => { const s = globalThis.__tycho_rhi.scs[id]; return s ? (s.fmt === 'bgra8unorm') : false; }"

fn empty_caps() -> @types.DeviceCapabilities {
  {
    device_name: "",
    is_discrete: false,
    api_version: (0 : UInt32),
    driver_version: (0 : UInt32),
    max_image_dimension_2d: 0,
    // WebGPU supports 4x multisampling on every format this backend maps, and the
    // attachment resolve is implemented, so this is what the device really offers.
    // It stayed 1 while a frame had never been seen: a capability is only honest
    // once the thing it enables has been observed to work.
    max_framebuffer_samples: 4,
    max_sampler_anisotropy: (1.0 : Float),
    min_uniform_buffer_offset_alignment: 256,
    supports_anisotropy: false,
    supports_indirect_draw: false,
    supports_bindless: false,
    supports_mesh_shader: false,
    supports_ray_query: false,
  }
}

///|
pub fn backend_device_new(app_name : String, _validation : Bool) -> UInt64 {
  backend_device_new_desc(@types.DeviceDesc::new(app_name))
}

///|
pub fn backend_device_new_desc(desc : @types.DeviceDesc) -> UInt64 {
  // Idempotent: the upload path and the frame-end flush are two halves of the
  // same JS helper, and this is the first place that is certain to run.
  js_install_dirty_helper()
  if !js_gpu_available() {
    set_error("this browser has no navigator.gpu")
    return (0 : UInt64)
  }
  let id = js_device_begin(desc.app_name)
  if id <= 0 {
    set_error("could not start the WebGPU device request")
    return (0 : UInt64)
  }
  id.to_uint64()
}

///|
pub fn backend_device_destroy(id : UInt64) -> Unit {
  js_device_destroy(id.to_int())
}

///|
pub fn backend_device_backend(_id : UInt64) -> @types.BackendKind {
  @types.BackendKind::WebGpu
}

///|
/// Empty capabilities mean "still initialising" rather than "failed": the caller
/// polls until `device_name` is non-empty.
pub fn backend_device_capabilities(id : UInt64) -> @types.DeviceCapabilities {
  if js_device_state(id.to_int()) != 1 {
    return empty_caps()
  }
  {
    device_name: js_device_name(id.to_int()),
    is_discrete: false,
    api_version: (0 : UInt32),
    driver_version: (0 : UInt32),
    max_image_dimension_2d: js_device_max2d(id.to_int()),
    // Both capability reports have to agree: this one is what the renderer reads,
    // and it was left at 1 while only the empty-device one said 4 -- so 2D never
    // took its multisampled path even though the backend could do it. That is the
    // same class of mistake as a stub that returns zero: a value nobody re-reads.
    max_framebuffer_samples: 4,
    max_sampler_anisotropy: (16.0 : Float),
    min_uniform_buffer_offset_alignment: js_device_align(id.to_int()),
    supports_anisotropy: true,
    supports_indirect_draw: false,
    supports_bindless: false,
    supports_mesh_shader: false,
    supports_ray_query: false,
  }
}

///|
/// wgpu owns the memory, so the browser has no blocks to report.
pub fn backend_device_allocator_stats_a(_id : UInt64) -> Int32 {
  (0 : Int32)
}

///|
pub fn backend_device_allocator_stats_b(_id : UInt64) -> Int32 {
  (0 : Int32)
}

///|
pub fn backend_device_allocator_used_bytes(_id : UInt64) -> UInt64 {
  (0 : UInt64)
}

///|
pub fn backend_device_create_swapchain(
  dev : UInt64,
  title : String,
  width : Int32,
  height : Int32,
) -> UInt64 {
  backend_device_create_swapchain_desc(
    dev,
    @types.SwapchainDesc::new(title, width, height),
  )
}

///|
pub fn backend_device_create_swapchain_desc(
  dev : UInt64,
  desc : @types.SwapchainDesc,
) -> UInt64 {
  if js_device_state(dev.to_int()) != 1 {
    // Not an error: the device may still be initialising.
    return (0 : UInt64)
  }
  let id = js_swapchain_create(dev.to_int(), desc.title, desc.width, desc.height)
  if id < 0 {
    set_error("could not configure a WebGPU canvas context")
    return (0 : UInt64)
  }
  (id + 1).to_uint64()
}

///|
pub fn backend_swapchain_destroy(id : UInt64) -> Unit {
  js_swapchain_destroy(id.to_int() - 1)
}

///|
pub fn backend_swapchain_width(id : UInt64) -> Int32 {
  js_swapchain_w(id.to_int() - 1)
}

///|
pub fn backend_swapchain_height(id : UInt64) -> Int32 {
  js_swapchain_h(id.to_int() - 1)
}

///|
pub fn backend_swapchain_color_format(id : UInt64) -> @types.TextureFormat {
  if js_swapchain_bgra(id.to_int() - 1) {
    @types.TextureFormat::BGRA8
  } else {
    @types.TextureFormat::RGBA8
  }
}

///|
pub fn backend_swapchain_depth_format(_id : UInt64) -> @types.TextureFormat {
  @types.TextureFormat::Depth32F
}

///|
pub fn backend_swapchain_has_depth(_id : UInt64) -> Bool {
  false
}
