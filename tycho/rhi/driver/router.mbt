// Target-agnostic RHI Driver Router (L1.5).
//
// Translates the virtual RHI ABI (`laplaceliu/tycho/rhi/backend`) into calls on
// registered `&RhiDriver` instances. Owns:
//   * handle tagging `(driver_slot << 48) | local_id`
//   * cross-driver handle validation in one place
//   * embedded handle unpacking inside descriptors (RenderTargetDesc, etc.)
//   * convenience overloads (create_buffer, create_render_target, ...)
//   * all RenderPass / ComputePass forwards to CommandBuffer
//   * unified `last_error` reporting

///|
pub struct DriverRouter {
  priv drivers : Array[&RhiDriver]
  priv allow_default_fallback : Bool
  priv mut router_error : String
  priv mut last_slot : Int
}

///|
/// Build a router over `drivers`.
///
/// When `allow_default_fallback` is `false` (native multi-backend), a
/// `DeviceDesc` requesting a backend with no registered driver fails explicitly
/// instead of silently substituting another API. When `true` (single-API targets
/// such as browser JS where callers still construct `DeviceDesc::new(...)` with
/// the default `Vulkan` field), the single registered driver serves the request.
pub fn DriverRouter::new(
  drivers : Array[&RhiDriver],
  allow_default_fallback? : Bool = false,
) -> DriverRouter {
  { drivers, allow_default_fallback, router_error: "", last_slot: 0 }
}

///|
fn DriverRouter::fail(self : DriverRouter, msg : String) -> Unit {
  self.router_error = msg
}

///|
fn DriverRouter::clear_router_error(self : DriverRouter, slot : Int) -> Unit {
  self.router_error = ""
  self.last_slot = slot
}

///|
fn DriverRouter::find_by_kind(
  self : DriverRouter,
  kind : @types.BackendKind,
) -> (Int, &RhiDriver)? {
  for i = 0; i < self.drivers.length(); i = i + 1 {
    if self.drivers[i].kind() == kind {
      return Some((i + 1, self.drivers[i]))
    }
  }
  if self.allow_default_fallback && self.drivers.length() > 0 {
    return Some((1, self.drivers[0]))
  }
  None
}

///|
fn DriverRouter::resolve(
  self : DriverRouter,
  handle : UInt64,
  what : String,
) -> (Int, UInt64, &RhiDriver)? {
  if handle == (0 : UInt64) {
    self.fail("\{what}: null handle")
    return None
  }
  let slot = handle_slot(handle)
  let local_id = handle_local(handle)
  if slot <= 0 || slot > self.drivers.length() || local_id == (0 : UInt64) {
    self.fail("\{what}: invalid handle \{handle}")
    return None
  }
  let drv = self.drivers[slot - 1]
  self.clear_router_error(slot)
  Some((slot, local_id, drv))
}

///|
fn DriverRouter::resolve_quiet(
  self : DriverRouter,
  handle : UInt64,
) -> (Int, UInt64, &RhiDriver)? {
  if handle == (0 : UInt64) {
    return None
  }
  let slot = handle_slot(handle)
  let local_id = handle_local(handle)
  if slot <= 0 || slot > self.drivers.length() || local_id == (0 : UInt64) {
    return None
  }
  Some((slot, local_id, self.drivers[slot - 1]))
}

///|
fn DriverRouter::unpack_same(
  self : DriverRouter,
  expected_slot : Int,
  handle : UInt64,
  what : String,
) -> UInt64? {
  if handle == (0 : UInt64) {
    self.fail("\{what}: null handle")
    return None
  }
  let slot = handle_slot(handle)
  let local_id = handle_local(handle)
  if slot <= 0 || slot > self.drivers.length() || local_id == (0 : UInt64) {
    self.fail("\{what}: invalid handle \{handle}")
    return None
  }
  if slot != expected_slot {
    let expected_name = self.drivers[expected_slot - 1].name()
    let got_name = self.drivers[slot - 1].name()
    self.fail(
      "\{what}: cross-backend handle mismatch (expected \{expected_name}, got \{got_name})",
    )
    return None
  }
  Some(local_id)
}

///|
fn DriverRouter::unpack_opt_same(
  self : DriverRouter,
  expected_slot : Int,
  handle : UInt64?,
  what : String,
) -> (Bool, UInt64?) {
  match handle {
    None => (true, None)
    Some(h) =>
      if h == (0 : UInt64) {
        (true, None)
      } else {
        match self.unpack_same(expected_slot, h, what) {
          Some(local_id) => (true, Some(local_id))
          None => (false, None)
        }
      }
  }
}

///|
pub fn DriverRouter::last_error(self : DriverRouter) -> String {
  if self.router_error != "" {
    return self.router_error
  }
  if self.last_slot > 0 && self.last_slot <= self.drivers.length() {
    return self.drivers[self.last_slot - 1].last_error()
  }
  ""
}

// ---------------------------------------------------------------------------
// Device
// ---------------------------------------------------------------------------

///|
pub fn DriverRouter::device_new(
  self : DriverRouter,
  app_name : String,
  validation : Bool,
) -> UInt64 {
  self.device_new_desc(@types.DeviceDesc::new(app_name, validation~))
}

///|
pub fn DriverRouter::device_new_desc(
  self : DriverRouter,
  desc : @types.DeviceDesc,
) -> UInt64 {
  match self.find_by_kind(desc.backend) {
    Some((slot, drv)) => {
      self.clear_router_error(slot)
      pack_handle(slot, drv.device_new_desc(desc))
    }
    None => {
      self.fail(
        "no RHI driver registered for backend '\{desc.backend.name()}' on this target",
      )
      (0 : UInt64)
    }
  }
}

///|
pub fn DriverRouter::device_destroy(self : DriverRouter, dev : UInt64) -> Unit {
  match self.resolve(dev, "device_destroy") {
    Some((_, local_id, drv)) => drv.device_destroy(local_id)
    None => ()
  }
}

///|
pub fn DriverRouter::device_backend(
  self : DriverRouter,
  dev : UInt64,
) -> @types.BackendKind {
  match self.resolve_quiet(dev) {
    Some((_, _, drv)) => drv.kind()
    None => @types.BackendKind::Vulkan
  }
}

///|
pub fn DriverRouter::device_capabilities(
  self : DriverRouter,
  dev : UInt64,
) -> @types.DeviceCapabilities {
  match self.resolve_quiet(dev) {
    Some((_, local_id, drv)) => drv.device_capabilities(local_id)
    None => empty_capabilities()
  }
}

///|
pub fn DriverRouter::device_wait_idle(self : DriverRouter, dev : UInt64) -> Unit {
  match self.resolve(dev, "device_wait_idle") {
    Some((_, local_id, drv)) => drv.device_wait_idle(local_id)
    None => ()
  }
}

///|
pub fn DriverRouter::device_validation_errors(
  self : DriverRouter,
  dev : UInt64,
) -> Int32 {
  match self.resolve_quiet(dev) {
    Some((slot, local_id, drv)) => {
      self.last_slot = slot
      drv.device_validation_errors(local_id)
    }
    None => (0 : Int32)
  }
}

///|
pub fn DriverRouter::device_allocator_stats_a(
  self : DriverRouter,
  dev : UInt64,
) -> Int32 {
  match self.resolve_quiet(dev) {
    Some((_, local_id, drv)) => drv.device_allocator_stats(local_id).0
    None => (0 : Int32)
  }
}

///|
pub fn DriverRouter::device_allocator_stats_b(
  self : DriverRouter,
  dev : UInt64,
) -> Int32 {
  match self.resolve_quiet(dev) {
    Some((_, local_id, drv)) => drv.device_allocator_stats(local_id).1
    None => (0 : Int32)
  }
}

///|
pub fn DriverRouter::device_allocator_used_bytes(
  self : DriverRouter,
  dev : UInt64,
) -> UInt64 {
  match self.resolve_quiet(dev) {
    Some((_, local_id, drv)) => drv.device_allocator_used_bytes(local_id)
    None => (0 : UInt64)
  }
}

///|
pub fn DriverRouter::device_pipeline_cache_data(
  self : DriverRouter,
  dev : UInt64,
) -> Bytes {
  match self.resolve_quiet(dev) {
    Some((_, local_id, drv)) => drv.device_pipeline_cache_data(local_id)
    None => b""
  }
}

///|
pub fn DriverRouter::device_raytracing_tier(
  self : DriverRouter,
  dev : UInt64,
) -> Int32 {
  match self.resolve_quiet(dev) {
    Some((_, local_id, drv)) => drv.device_raytracing_tier(local_id)
    None => (0 : Int32)
  }
}

// ---------------------------------------------------------------------------
// Swapchain
// ---------------------------------------------------------------------------

///|
pub fn DriverRouter::device_create_swapchain(
  self : DriverRouter,
  dev : UInt64,
  title : String,
  width : Int32,
  height : Int32,
) -> UInt64 {
  self.device_create_swapchain_desc(
    dev,
    @types.SwapchainDesc::new(title, width.to_int(), height.to_int()),
  )
}

///|
pub fn DriverRouter::device_create_swapchain_desc(
  self : DriverRouter,
  dev : UInt64,
  desc : @types.SwapchainDesc,
) -> UInt64 {
  match self.resolve(dev, "create_swapchain_desc") {
    Some((slot, local_id, drv)) =>
      pack_handle(slot, drv.device_create_swapchain_desc(local_id, desc))
    None => (0 : UInt64)
  }
}

///|
pub fn DriverRouter::swapchain_destroy(self : DriverRouter, sc : UInt64) -> Unit {
  match self.resolve(sc, "swapchain_destroy") {
    Some((_, local_id, drv)) => drv.swapchain_destroy(local_id)
    None => ()
  }
}

///|
pub fn DriverRouter::swapchain_width(self : DriverRouter, sc : UInt64) -> Int32 {
  match self.resolve_quiet(sc) {
    Some((_, local_id, drv)) => drv.swapchain_width(local_id)
    None => (0 : Int32)
  }
}

///|
pub fn DriverRouter::swapchain_height(self : DriverRouter, sc : UInt64) -> Int32 {
  match self.resolve_quiet(sc) {
    Some((_, local_id, drv)) => drv.swapchain_height(local_id)
    None => (0 : Int32)
  }
}

///|
pub fn DriverRouter::swapchain_framebuffer_size_a(
  self : DriverRouter,
  sc : UInt64,
) -> Int32 {
  match self.resolve_quiet(sc) {
    Some((_, local_id, drv)) => drv.swapchain_framebuffer_size(local_id).0
    None => (0 : Int32)
  }
}

///|
pub fn DriverRouter::swapchain_framebuffer_size_b(
  self : DriverRouter,
  sc : UInt64,
) -> Int32 {
  match self.resolve_quiet(sc) {
    Some((_, local_id, drv)) => drv.swapchain_framebuffer_size(local_id).1
    None => (0 : Int32)
  }
}

///|
pub fn DriverRouter::swapchain_color_format(
  self : DriverRouter,
  sc : UInt64,
) -> @types.TextureFormat {
  match self.resolve_quiet(sc) {
    Some((_, local_id, drv)) => drv.swapchain_color_format(local_id)
    None => @types.TextureFormat::RGBA8
  }
}

///|
pub fn DriverRouter::swapchain_depth_format(
  self : DriverRouter,
  sc : UInt64,
) -> @types.TextureFormat {
  match self.resolve_quiet(sc) {
    Some((_, local_id, drv)) => drv.swapchain_depth_format(local_id)
    None => @types.TextureFormat::Depth32F
  }
}

///|
pub fn DriverRouter::swapchain_has_depth(
  self : DriverRouter,
  sc : UInt64,
) -> Bool {
  match self.resolve_quiet(sc) {
    Some((_, local_id, drv)) => drv.swapchain_has_depth(local_id)
    None => false
  }
}

///|
pub fn DriverRouter::swapchain_content_scale(
  self : DriverRouter,
  sc : UInt64,
) -> Double {
  match self.resolve_quiet(sc) {
    Some((_, local_id, drv)) => drv.swapchain_content_scale(local_id)
    None => 1.0
  }
}

///|
pub fn DriverRouter::swapchain_should_close(
  self : DriverRouter,
  sc : UInt64,
) -> Bool {
  match self.resolve_quiet(sc) {
    Some((_, local_id, drv)) => drv.swapchain_should_close(local_id)
    None => false
  }
}

///|
pub fn DriverRouter::swapchain_is_fullscreen(
  self : DriverRouter,
  sc : UInt64,
) -> Bool {
  match self.resolve_quiet(sc) {
    Some((_, local_id, drv)) => drv.swapchain_is_fullscreen(local_id)
    None => false
  }
}

///|
pub fn DriverRouter::swapchain_set_fullscreen(
  self : DriverRouter,
  sc : UInt64,
  on : Bool,
) -> Unit {
  match self.resolve_quiet(sc) {
    Some((_, local_id, drv)) => drv.swapchain_set_fullscreen(local_id, on)
    None => ()
  }
}

///|
pub fn DriverRouter::swapchain_set_title(
  self : DriverRouter,
  sc : UInt64,
  title : String,
) -> Unit {
  match self.resolve_quiet(sc) {
    Some((_, local_id, drv)) => drv.swapchain_set_title(local_id, title)
    None => ()
  }
}

///|
pub fn DriverRouter::swapchain_poll_events(
  self : DriverRouter,
  sc : UInt64,
) -> Array[@tycho_plat.Event] {
  match self.resolve_quiet(sc) {
    Some((_, local_id, drv)) => drv.swapchain_poll_events(local_id)
    None => []
  }
}

///|
pub fn DriverRouter::swapchain_mouse_pos_a(
  self : DriverRouter,
  sc : UInt64,
) -> Double {
  match self.resolve_quiet(sc) {
    Some((_, local_id, drv)) => drv.swapchain_mouse_pos(local_id).0
    None => 0.0
  }
}

///|
pub fn DriverRouter::swapchain_mouse_pos_b(
  self : DriverRouter,
  sc : UInt64,
) -> Double {
  match self.resolve_quiet(sc) {
    Some((_, local_id, drv)) => drv.swapchain_mouse_pos(local_id).1
    None => 0.0
  }
}

///|
pub fn DriverRouter::swapchain_is_mouse_down(
  self : DriverRouter,
  sc : UInt64,
  btn : @tycho_plat.MouseButton,
) -> Bool {
  match self.resolve_quiet(sc) {
    Some((_, local_id, drv)) => drv.swapchain_is_mouse_down(local_id, btn)
    None => false
  }
}

///|
pub fn DriverRouter::swapchain_set_cursor_mode(
  self : DriverRouter,
  sc : UInt64,
  mode : @tycho_plat.CursorMode,
) -> Unit {
  match self.resolve_quiet(sc) {
    Some((_, local_id, drv)) => drv.swapchain_set_cursor_mode(local_id, mode)
    None => ()
  }
}

///|
pub fn DriverRouter::swapchain_set_cursor_shape(
  self : DriverRouter,
  sc : UInt64,
  shape : @tycho_plat.CursorShape,
) -> Unit {
  match self.resolve_quiet(sc) {
    Some((_, local_id, drv)) => drv.swapchain_set_cursor_shape(local_id, shape)
    None => ()
  }
}

///|
pub fn DriverRouter::swapchain_clipboard_text(
  self : DriverRouter,
  sc : UInt64,
) -> String {
  match self.resolve_quiet(sc) {
    Some((_, local_id, drv)) => drv.swapchain_clipboard_text(local_id)
    None => ""
  }
}

///|
pub fn DriverRouter::swapchain_set_clipboard_text(
  self : DriverRouter,
  sc : UInt64,
  text : String,
) -> Unit {
  match self.resolve_quiet(sc) {
    Some((_, local_id, drv)) => drv.swapchain_set_clipboard_text(local_id, text)
    None => ()
  }
}

///|
/// Returns the raw platform window handle (NOT a tagged RHI resource handle).
pub fn DriverRouter::swapchain_window(
  self : DriverRouter,
  sc : UInt64,
) -> UInt64 {
  match self.resolve_quiet(sc) {
    Some((_, local_id, drv)) => drv.swapchain_window(local_id)
    None => (0 : UInt64)
  }
}

///|
pub fn DriverRouter::swapchain_sync_size(
  self : DriverRouter,
  sc : UInt64,
) -> Int32 {
  match self.resolve(sc, "swapchain_sync_size") {
    Some((_, local_id, drv)) => drv.swapchain_sync_size(local_id)
    None => (-1 : Int32)
  }
}

///|
pub fn DriverRouter::swapchain_begin_frame(
  self : DriverRouter,
  sc : UInt64,
) -> UInt64 {
  match self.resolve(sc, "swapchain_begin_frame") {
    Some((slot, local_id, drv)) =>
      pack_handle(slot, drv.swapchain_begin_frame(local_id))
    None => (0 : UInt64)
  }
}

///|
pub fn DriverRouter::swapchain_begin_frame_commands(
  self : DriverRouter,
  sc : UInt64,
) -> UInt64 {
  match self.resolve(sc, "swapchain_begin_frame_commands") {
    Some((slot, local_id, drv)) =>
      pack_handle(slot, drv.swapchain_begin_frame_commands(local_id))
    None => (0 : UInt64)
  }
}

///|
pub fn DriverRouter::swapchain_end_frame(
  self : DriverRouter,
  sc : UInt64,
  cmd : UInt64,
) -> Int32 {
  match self.resolve(sc, "swapchain_end_frame") {
    Some((slot, sc_local, drv)) =>
      match self.unpack_same(slot, cmd, "swapchain_end_frame(cmd)") {
        Some(cmd_local) => drv.swapchain_end_frame(sc_local, cmd_local)
        None => (-1 : Int32)
      }
    None => (-1 : Int32)
  }
}

///|
pub fn DriverRouter::swapchain_present_texture(
  self : DriverRouter,
  sc : UInt64,
  tex : UInt64,
) -> Int32 {
  match self.resolve(sc, "swapchain_present_texture") {
    Some((slot, sc_local, drv)) =>
      match self.unpack_same(slot, tex, "swapchain_present_texture(tex)") {
        Some(tex_local) => drv.swapchain_present_texture(sc_local, tex_local)
        None => (-1 : Int32)
      }
    None => (-1 : Int32)
  }
}

///|
pub fn DriverRouter::swapchain_readback(
  self : DriverRouter,
  sc : UInt64,
) -> FixedArray[Byte] {
  match self.resolve_quiet(sc) {
    Some((_, local_id, drv)) => drv.swapchain_readback(local_id)
    None => FixedArray::make(0, (0 : Byte))
  }
}

///|
pub fn DriverRouter::swapchain_create_pipeline(
  self : DriverRouter,
  sc : UInt64,
  vert : FixedArray[UInt32],
  frag : FixedArray[UInt32],
  uniform_slots : Int32,
) -> UInt64 {
  self.swapchain_create_pipeline_desc(
    sc,
    @types.PipelineDesc::new(vert, frag, uniform_slots~),
  )
}

///|
pub fn DriverRouter::swapchain_create_pipeline_desc(
  self : DriverRouter,
  sc : UInt64,
  desc : @types.PipelineDesc,
) -> UInt64 {
  match self.resolve(sc, "swapchain_create_pipeline_desc") {
    Some((slot, sc_local, drv)) => {
      let (ok, heap_local) = self.unpack_opt_same(
        slot,
        desc.bindless_heap,
        "swapchain_create_pipeline_desc(bindless_heap)",
      )
      if !ok {
        return (0 : UInt64)
      }
      let unpacked : @types.PipelineDesc = { ..desc, bindless_heap: heap_local }
      pack_handle(slot, drv.swapchain_create_pipeline_desc(sc_local, unpacked))
    }
    None => (0 : UInt64)
  }
}

///|
pub fn DriverRouter::swapchain_create_mesh_pipeline(
  self : DriverRouter,
  sc : UInt64,
  desc : @types.MeshPipelineDesc,
) -> UInt64 {
  match self.resolve(sc, "swapchain_create_mesh_pipeline") {
    Some((slot, sc_local, drv)) => {
      let (ok, heap_local) = self.unpack_opt_same(
        slot,
        desc.bindless_heap,
        "swapchain_create_mesh_pipeline(bindless_heap)",
      )
      if !ok {
        return (0 : UInt64)
      }
      let unpacked : @types.MeshPipelineDesc = {
        ..desc,
        bindless_heap: heap_local,
      }
      pack_handle(slot, drv.swapchain_create_mesh_pipeline(sc_local, unpacked))
    }
    None => (0 : UInt64)
  }
}

///|
pub fn DriverRouter::swapchain_time(self : DriverRouter) -> Double {
  if self.drivers.length() > 0 {
    self.drivers[0].swapchain_time()
  } else {
    0.0
  }
}

///|
pub fn DriverRouter::swapchain_wait_events(
  self : DriverRouter,
  timeout_ms : Int32,
) -> Unit {
  if self.drivers.length() > 0 {
    self.drivers[0].swapchain_wait_events(timeout_ms)
  }
}

// ---------------------------------------------------------------------------
// Buffers
// ---------------------------------------------------------------------------

///|
pub fn DriverRouter::device_create_buffer(
  self : DriverRouter,
  dev : UInt64,
  size : Int32,
  kind : @types.BufferKind,
) -> UInt64 {
  self.device_create_buffer_usage(
    dev,
    size,
    @types.BufferUsage::from_kind(kind),
    @types.MemoryLocation::CpuToGpu,
  )
}

///|
pub fn DriverRouter::device_create_buffer_with(
  self : DriverRouter,
  dev : UInt64,
  size : Int32,
  kind : @types.BufferKind,
  location : @types.MemoryLocation,
) -> UInt64 {
  self.device_create_buffer_usage(
    dev,
    size,
    @types.BufferUsage::from_kind(kind),
    location,
  )
}

///|
pub fn DriverRouter::device_create_buffer_usage(
  self : DriverRouter,
  dev : UInt64,
  size : Int32,
  usage : @types.BufferUsage,
  location : @types.MemoryLocation,
) -> UInt64 {
  match self.resolve(dev, "create_buffer_usage") {
    Some((slot, local_id, drv)) =>
      pack_handle(
        slot,
        drv.device_create_buffer_usage(local_id, size, usage, location),
      )
    None => (0 : UInt64)
  }
}

///|
pub fn DriverRouter::buffer_destroy(self : DriverRouter, buf : UInt64) -> Unit {
  match self.resolve(buf, "buffer_destroy") {
    Some((_, local_id, drv)) => drv.buffer_destroy(local_id)
    None => ()
  }
}

///|
pub fn DriverRouter::buffer_size(self : DriverRouter, buf : UInt64) -> Int32 {
  match self.resolve_quiet(buf) {
    Some((_, local_id, drv)) => drv.buffer_size(local_id)
    None => (0 : Int32)
  }
}

///|
pub fn DriverRouter::buffer_upload_bytes(
  self : DriverRouter,
  buf : UInt64,
  data : Bytes,
  offset : Int32,
  count : Int32,
) -> Int32 {
  match self.resolve(buf, "buffer_upload_bytes") {
    Some((_, local_id, drv)) =>
      drv.buffer_upload_bytes(local_id, data, offset, count)
    None => (-1 : Int32)
  }
}

///|
pub fn DriverRouter::buffer_upload_floats(
  self : DriverRouter,
  buf : UInt64,
  data : FixedArray[Float],
  offset : Int32,
  count : Int32,
) -> Int32 {
  match self.resolve(buf, "buffer_upload_floats") {
    Some((_, local_id, drv)) =>
      drv.buffer_upload_floats(local_id, data, offset, count)
    None => (-1 : Int32)
  }
}

///|
pub fn DriverRouter::buffer_upload_uint32(
  self : DriverRouter,
  buf : UInt64,
  data : FixedArray[UInt32],
  offset : Int32,
  count : Int32,
) -> Int32 {
  match self.resolve(buf, "buffer_upload_uint32") {
    Some((_, local_id, drv)) =>
      drv.buffer_upload_uint32(local_id, data, offset, count)
    None => (-1 : Int32)
  }
}

///|
pub fn DriverRouter::buffer_upload_uint16(
  self : DriverRouter,
  buf : UInt64,
  data : FixedArray[UInt16],
  offset : Int32,
  count : Int32,
) -> Int32 {
  match self.resolve(buf, "buffer_upload_uint16") {
    Some((_, local_id, drv)) =>
      drv.buffer_upload_uint16(local_id, data, offset, count)
    None => (-1 : Int32)
  }
}

///|
pub fn DriverRouter::buffer_upload_mat4(
  self : DriverRouter,
  buf : UInt64,
  value : @tycho_math.Mat4,
  offset : Int32,
) -> Int32 {
  match self.resolve(buf, "buffer_upload_mat4") {
    Some((_, local_id, drv)) => drv.buffer_upload_mat4(local_id, value, offset)
    None => (-1 : Int32)
  }
}

///|
pub fn DriverRouter::buffer_download(
  self : DriverRouter,
  buf : UInt64,
  out : FixedArray[Bytes],
) -> Int32 {
  match self.resolve(buf, "buffer_download") {
    Some((_, local_id, drv)) => drv.buffer_download(local_id, out)
    None => (-1 : Int32)
  }
}

// ---------------------------------------------------------------------------
// Textures & Samplers
// ---------------------------------------------------------------------------

///|
pub fn DriverRouter::device_create_texture(
  self : DriverRouter,
  dev : UInt64,
  width : Int32,
  height : Int32,
  pixels : Bytes,
) -> UInt64 {
  self.device_create_texture_format(
    dev,
    width,
    height,
    @types.TextureFormat::RGBA8,
    pixels,
  )
}

///|
pub fn DriverRouter::device_create_texture_format(
  self : DriverRouter,
  dev : UInt64,
  width : Int32,
  height : Int32,
  format : @types.TextureFormat,
  pixels : Bytes,
) -> UInt64 {
  let desc = @types.TextureDesc::new(
    width,
    height,
    format,
    usage=@types.TextureUsage::sampled()
      .combine(@types.TextureUsage::copy_src())
      .combine(@types.TextureUsage::copy_dst()),
  )
  self.device_create_texture_desc(dev, desc, pixels)
}

///|
pub fn DriverRouter::device_create_depth_texture(
  self : DriverRouter,
  dev : UInt64,
  width : Int32,
  height : Int32,
  samples : @types.SampleCount,
) -> UInt64 {
  self.device_create_depth_texture_format(
    dev,
    width,
    height,
    @types.TextureFormat::Depth32F,
    samples,
  )
}

///|
pub fn DriverRouter::device_create_depth_texture_format(
  self : DriverRouter,
  dev : UInt64,
  width : Int32,
  height : Int32,
  format : @types.TextureFormat,
  samples : @types.SampleCount,
) -> UInt64 {
  self.device_create_texture_desc(
    dev,
    @types.TextureDesc::new(
      width,
      height,
      format,
      usage=@types.TextureUsage::render_attachment()
        .combine(@types.TextureUsage::sampled())
        .combine(@types.TextureUsage::copy_src()),
      samples~,
    ),
    b"",
  )
}

///|
pub fn DriverRouter::device_create_render_target(
  self : DriverRouter,
  dev : UInt64,
  width : Int32,
  height : Int32,
  format : @types.TextureFormat,
  samples : @types.SampleCount,
) -> UInt64 {
  self.device_create_texture_desc(
    dev,
    @types.TextureDesc::new(
      width,
      height,
      format,
      usage=@types.TextureUsage::render_attachment()
        .combine(@types.TextureUsage::sampled())
        .combine(@types.TextureUsage::copy_src()),
      samples~,
    ),
    b"",
  )
}

///|
pub fn DriverRouter::device_create_storage_texture(
  self : DriverRouter,
  dev : UInt64,
  width : Int32,
  height : Int32,
  format : @types.TextureFormat,
) -> UInt64 {
  self.device_create_texture_desc(
    dev,
    @types.TextureDesc::new(
      width,
      height,
      format,
      usage=@types.TextureUsage::storage()
        .combine(@types.TextureUsage::sampled())
        .combine(@types.TextureUsage::copy_src()),
    ),
    b"",
  )
}

///|
pub fn DriverRouter::device_create_texture_desc(
  self : DriverRouter,
  dev : UInt64,
  desc : @types.TextureDesc,
  data : Bytes,
) -> UInt64 {
  match self.resolve(dev, "create_texture_desc") {
    Some((slot, local_id, drv)) =>
      pack_handle(slot, drv.device_create_texture_desc(local_id, desc, data))
    None => (0 : UInt64)
  }
}

///|
pub fn DriverRouter::device_create_texture_mipmapped(
  self : DriverRouter,
  dev : UInt64,
  width : Int32,
  height : Int32,
  format : @types.TextureFormat,
  pixels : Bytes,
) -> UInt64 {
  match self.resolve(dev, "create_texture_mipmapped") {
    Some((slot, local_id, drv)) =>
      pack_handle(
        slot,
        drv.device_create_texture_mipmapped(
          local_id, width, height, format, pixels,
        ),
      )
    None => (0 : UInt64)
  }
}

///|
pub fn DriverRouter::device_create_texture_array(
  self : DriverRouter,
  dev : UInt64,
  width : Int32,
  height : Int32,
  layers : Int32,
  format : @types.TextureFormat,
  pixels : Bytes,
) -> UInt64 {
  match self.resolve(dev, "create_texture_array") {
    Some((slot, local_id, drv)) =>
      pack_handle(
        slot,
        drv.device_create_texture_array(
          local_id, width, height, layers, format, pixels,
        ),
      )
    None => (0 : UInt64)
  }
}

///|
pub fn DriverRouter::device_create_cubemap(
  self : DriverRouter,
  dev : UInt64,
  size : Int32,
  format : @types.TextureFormat,
  faces : Array[Bytes],
) -> UInt64 {
  match self.resolve(dev, "create_cubemap") {
    Some((slot, local_id, drv)) =>
      pack_handle(
        slot,
        drv.device_create_cubemap(local_id, size, format, faces),
      )
    None => (0 : UInt64)
  }
}

///|
pub fn DriverRouter::device_create_cubemap_mipmapped(
  self : DriverRouter,
  dev : UInt64,
  size : Int32,
  format : @types.TextureFormat,
  levels : Array[Array[Bytes]],
) -> UInt64 {
  match self.resolve(dev, "create_cubemap_mipmapped") {
    Some((slot, local_id, drv)) =>
      pack_handle(
        slot,
        drv.device_create_cubemap_mipmapped(local_id, size, format, levels),
      )
    None => (0 : UInt64)
  }
}

///|
pub fn DriverRouter::texture_destroy(self : DriverRouter, tex : UInt64) -> Unit {
  match self.resolve(tex, "texture_destroy") {
    Some((_, local_id, drv)) => drv.texture_destroy(local_id)
    None => ()
  }
}

///|
pub fn DriverRouter::texture_width(self : DriverRouter, tex : UInt64) -> Int32 {
  match self.resolve_quiet(tex) {
    Some((_, local_id, drv)) => drv.texture_width(local_id)
    None => (0 : Int32)
  }
}

///|
pub fn DriverRouter::texture_height(self : DriverRouter, tex : UInt64) -> Int32 {
  match self.resolve_quiet(tex) {
    Some((_, local_id, drv)) => drv.texture_height(local_id)
    None => (0 : Int32)
  }
}

///|
pub fn DriverRouter::texture_layers(self : DriverRouter, tex : UInt64) -> Int32 {
  match self.resolve_quiet(tex) {
    Some((_, local_id, drv)) => drv.texture_layers(local_id)
    None => (1 : Int32)
  }
}

///|
pub fn DriverRouter::texture_mip_levels(
  self : DriverRouter,
  tex : UInt64,
) -> Int32 {
  match self.resolve_quiet(tex) {
    Some((_, local_id, drv)) => drv.texture_mip_levels(local_id)
    None => (1 : Int32)
  }
}

///|
pub fn DriverRouter::texture_format(
  self : DriverRouter,
  tex : UInt64,
) -> @types.TextureFormat {
  match self.resolve_quiet(tex) {
    Some((_, local_id, drv)) => drv.texture_format(local_id)
    None => @types.TextureFormat::RGBA8
  }
}

///|
pub fn DriverRouter::texture_upload_subregion(
  self : DriverRouter,
  tex : UInt64,
  x : Int32,
  y : Int32,
  width : Int32,
  height : Int32,
  pixels : Bytes,
  layer : Int32,
  mip_level : Int32,
) -> Int32 {
  match self.resolve(tex, "texture_upload_subregion") {
    Some((_, local_id, drv)) =>
      drv.texture_upload_subregion(
        local_id, x, y, width, height, pixels, layer, mip_level,
      )
    None => (-1 : Int32)
  }
}

///|
pub fn DriverRouter::texture_readback(
  self : DriverRouter,
  tex : UInt64,
  out : FixedArray[FixedArray[Byte]],
) -> Int32 {
  match self.resolve(tex, "texture_readback") {
    Some((_, local_id, drv)) => drv.texture_readback(local_id, out)
    None => (-1 : Int32)
  }
}

///|
pub fn DriverRouter::texture_readback_mip(
  self : DriverRouter,
  tex : UInt64,
  mip_level : Int32,
  out : FixedArray[FixedArray[Byte]],
) -> Int32 {
  match self.resolve(tex, "texture_readback_mip") {
    Some((_, local_id, drv)) =>
      drv.texture_readback_mip(local_id, mip_level, out)
    None => (-1 : Int32)
  }
}

///|
pub fn DriverRouter::device_create_sampler(
  self : DriverRouter,
  dev : UInt64,
) -> UInt64 {
  self.device_create_sampler_desc(dev, @types.SamplerDesc::new())
}

///|
pub fn DriverRouter::device_create_sampler_desc(
  self : DriverRouter,
  dev : UInt64,
  desc : @types.SamplerDesc,
) -> UInt64 {
  match self.resolve(dev, "create_sampler_desc") {
    Some((slot, local_id, drv)) =>
      pack_handle(slot, drv.device_create_sampler_desc(local_id, desc))
    None => (0 : UInt64)
  }
}

///|
pub fn DriverRouter::sampler_destroy(
  self : DriverRouter,
  sampler : UInt64,
) -> Unit {
  match self.resolve(sampler, "sampler_destroy") {
    Some((_, local_id, drv)) => drv.sampler_destroy(local_id)
    None => ()
  }
}

// ---------------------------------------------------------------------------
// Pipelines
// ---------------------------------------------------------------------------

///|
pub fn DriverRouter::device_create_graphics_pipeline(
  self : DriverRouter,
  dev : UInt64,
  desc : @types.PipelineDesc,
) -> UInt64 {
  match self.resolve(dev, "create_graphics_pipeline") {
    Some((slot, local_id, drv)) => {
      let (ok, heap_local) = self.unpack_opt_same(
        slot,
        desc.bindless_heap,
        "create_graphics_pipeline(bindless_heap)",
      )
      if !ok {
        return (0 : UInt64)
      }
      let unpacked : @types.PipelineDesc = { ..desc, bindless_heap: heap_local }
      pack_handle(slot, drv.device_create_graphics_pipeline(local_id, unpacked))
    }
    None => (0 : UInt64)
  }
}

///|
pub fn DriverRouter::device_create_compute_pipeline(
  self : DriverRouter,
  dev : UInt64,
  code : FixedArray[UInt32],
  uniform_slots : Int32,
  storage_slots : Int32,
  storage_image_slots : Int32,
  accel_slots : Int32,
  push_constant_size : Int32,
) -> UInt64 {
  match self.resolve(dev, "create_compute_pipeline") {
    Some((slot, local_id, drv)) =>
      pack_handle(
        slot,
        drv.device_create_compute_pipeline(
          local_id, code, uniform_slots, storage_slots, storage_image_slots, accel_slots,
          push_constant_size,
        ),
      )
    None => (0 : UInt64)
  }
}

///|
pub fn DriverRouter::device_create_compute_pipeline_auto(
  self : DriverRouter,
  dev : UInt64,
  code : FixedArray[UInt32],
) -> UInt64 {
  match self.resolve(dev, "create_compute_pipeline_auto") {
    Some((slot, local_id, drv)) =>
      pack_handle(
        slot,
        drv.device_create_compute_pipeline_auto(local_id, code),
      )
    None => (0 : UInt64)
  }
}

///|
pub fn DriverRouter::device_create_mesh_pipeline(
  self : DriverRouter,
  dev : UInt64,
  desc : @types.MeshPipelineDesc,
) -> UInt64 {
  match self.resolve(dev, "create_mesh_pipeline") {
    Some((slot, local_id, drv)) => {
      let (ok, heap_local) = self.unpack_opt_same(
        slot,
        desc.bindless_heap,
        "create_mesh_pipeline(bindless_heap)",
      )
      if !ok {
        return (0 : UInt64)
      }
      let unpacked : @types.MeshPipelineDesc = {
        ..desc,
        bindless_heap: heap_local,
      }
      pack_handle(slot, drv.device_create_mesh_pipeline(local_id, unpacked))
    }
    None => (0 : UInt64)
  }
}

///|
pub fn DriverRouter::pipeline_destroy(
  self : DriverRouter,
  pipe : UInt64,
) -> Unit {
  match self.resolve(pipe, "pipeline_destroy") {
    Some((_, local_id, drv)) => drv.pipeline_destroy(local_id)
    None => ()
  }
}

// ---------------------------------------------------------------------------
// Commands & Synchronization
// ---------------------------------------------------------------------------

///|
pub fn DriverRouter::device_begin_commands(
  self : DriverRouter,
  dev : UInt64,
) -> UInt64 {
  match self.resolve(dev, "device_begin_commands") {
    Some((slot, local_id, drv)) =>
      pack_handle(slot, drv.device_begin_commands(local_id))
    None => (0 : UInt64)
  }
}

///|
pub fn DriverRouter::device_end_commands(
  self : DriverRouter,
  dev : UInt64,
  cmd : UInt64,
) -> Int32 {
  match self.resolve(dev, "device_end_commands") {
    Some((slot, dev_local, drv)) =>
      match self.unpack_same(slot, cmd, "device_end_commands(cmd)") {
        Some(cmd_local) => drv.device_end_commands(dev_local, cmd_local)
        None => (-1 : Int32)
      }
    None => (-1 : Int32)
  }
}

///|
pub fn DriverRouter::device_submit_commands(
  self : DriverRouter,
  dev : UInt64,
  cmd : UInt64,
  fence : UInt64,
) -> Int32 {
  match self.resolve(dev, "device_submit_commands") {
    Some((slot, dev_local, drv)) => {
      let cmd_local = match
        self.unpack_same(slot, cmd, "device_submit_commands(cmd)") {
        Some(v) => v
        None => return (-1 : Int32)
      }
      let fence_local = if fence == (0 : UInt64) {
        (0 : UInt64)
      } else {
        match self.unpack_same(slot, fence, "device_submit_commands(fence)") {
          Some(v) => v
          None => return (-1 : Int32)
        }
      }
      drv.device_submit_commands(dev_local, cmd_local, fence_local)
    }
    None => (-1 : Int32)
  }
}

///|
pub fn DriverRouter::device_create_fence(
  self : DriverRouter,
  dev : UInt64,
  signaled : Bool,
) -> UInt64 {
  match self.resolve(dev, "create_fence") {
    Some((slot, local_id, drv)) =>
      pack_handle(slot, drv.device_create_fence(local_id, signaled))
    None => (0 : UInt64)
  }
}

///|
pub fn DriverRouter::fence_destroy(self : DriverRouter, fence : UInt64) -> Unit {
  match self.resolve(fence, "fence_destroy") {
    Some((_, local_id, drv)) => drv.fence_destroy(local_id)
    None => ()
  }
}

///|
pub fn DriverRouter::fence_wait(self : DriverRouter, fence : UInt64) -> Unit {
  match self.resolve(fence, "fence_wait") {
    Some((_, local_id, drv)) => drv.fence_wait(local_id)
    None => ()
  }
}

///|
pub fn DriverRouter::fence_reset(self : DriverRouter, fence : UInt64) -> Unit {
  match self.resolve(fence, "fence_reset") {
    Some((_, local_id, drv)) => drv.fence_reset(local_id)
    None => ()
  }
}

///|
pub fn DriverRouter::command_buffer_first_error(
  self : DriverRouter,
  cmd : UInt64,
) -> String? {
  match self.resolve_quiet(cmd) {
    Some((_, local_id, drv)) => drv.command_buffer_first_error(local_id)
    None => None
  }
}

///|
pub fn DriverRouter::command_buffer_frame_slot(
  self : DriverRouter,
  cmd : UInt64,
) -> Int32 {
  match self.resolve_quiet(cmd) {
    Some((_, local_id, drv)) => drv.command_buffer_frame_slot(local_id)
    None => (0 : Int32)
  }
}

///|
pub fn DriverRouter::command_buffer_begin_render_pass(
  self : DriverRouter,
  cmd : UInt64,
  colors : Array[@types.RenderTargetDesc],
  depth : @types.DepthTargetDesc,
) -> Int32 {
  match self.resolve(cmd, "begin_render_pass") {
    Some((slot, cmd_local, drv)) => {
      let unpacked_colors : Array[@types.RenderTargetDesc] = []
      for c in colors {
        let tex_local = match
          self.unpack_same(slot, c.texture, "begin_render_pass(color.texture)") {
          Some(v) => v
          None => return (-1 : Int32)
        }
        let (ok, res_local) = self.unpack_opt_same(
          slot,
          c.resolve_texture,
          "begin_render_pass(color.resolve_texture)",
        )
        if !ok {
          return (-1 : Int32)
        }
        unpacked_colors.push(
          { ..c, texture: tex_local, resolve_texture: res_local },
        )
      }
      let depth_tex_local = if depth.texture == (0 : UInt64) {
        (0 : UInt64)
      } else {
        match
          self.unpack_same(slot, depth.texture, "begin_render_pass(depth)") {
          Some(v) => v
          None => return (-1 : Int32)
        }
      }
      let unpacked_depth : @types.DepthTargetDesc = {
        ..depth,
        texture: depth_tex_local,
      }
      drv.command_buffer_begin_render_pass(
        cmd_local, unpacked_colors, unpacked_depth,
      )
    }
    None => (-1 : Int32)
  }
}

///|
pub fn DriverRouter::command_buffer_end_render_pass(
  self : DriverRouter,
  cmd : UInt64,
) -> Unit {
  match self.resolve(cmd, "end_render_pass") {
    Some((_, cmd_local, drv)) => drv.command_buffer_end_render_pass(cmd_local)
    None => ()
  }
}

///|
pub fn DriverRouter::command_buffer_begin_swapchain_pass(
  self : DriverRouter,
  cmd : UInt64,
  sc : UInt64,
  load_op : @types.LoadOp,
  clear_color : @types.ClearColor,
) -> Unit {
  match self.resolve(cmd, "begin_swapchain_pass") {
    Some((slot, cmd_local, drv)) =>
      match self.unpack_same(slot, sc, "begin_swapchain_pass(swapchain)") {
        Some(sc_local) =>
          drv.command_buffer_begin_swapchain_pass(
            cmd_local, sc_local, load_op, clear_color,
          )
        None => ()
      }
    None => ()
  }
}

///|
pub fn DriverRouter::command_buffer_end_swapchain_pass(
  self : DriverRouter,
  cmd : UInt64,
) -> Unit {
  match self.resolve(cmd, "end_swapchain_pass") {
    Some((_, cmd_local, drv)) =>
      drv.command_buffer_end_swapchain_pass(cmd_local)
    None => ()
  }
}

///|
pub fn DriverRouter::command_buffer_bind_pipeline(
  self : DriverRouter,
  cmd : UInt64,
  pipe : UInt64,
) -> Unit {
  match self.resolve(cmd, "bind_pipeline") {
    Some((slot, cmd_local, drv)) =>
      match self.unpack_same(slot, pipe, "bind_pipeline(pipeline)") {
        Some(pipe_local) =>
          drv.command_buffer_bind_pipeline(cmd_local, pipe_local)
        None => ()
      }
    None => ()
  }
}

///|
pub fn DriverRouter::command_buffer_bind_vertex(
  self : DriverRouter,
  cmd : UInt64,
  vslot : Int32,
  buf : UInt64,
  offset : Int32,
) -> Unit {
  match self.resolve(cmd, "bind_vertex") {
    Some((slot, cmd_local, drv)) =>
      match self.unpack_same(slot, buf, "bind_vertex(buffer)") {
        Some(buf_local) =>
          drv.command_buffer_bind_vertex(cmd_local, vslot, buf_local, offset)
        None => ()
      }
    None => ()
  }
}

///|
pub fn DriverRouter::command_buffer_bind_index(
  self : DriverRouter,
  cmd : UInt64,
  buf : UInt64,
  index_type : @types.IndexType,
  offset : Int32,
) -> Unit {
  match self.resolve(cmd, "bind_index") {
    Some((slot, cmd_local, drv)) =>
      match self.unpack_same(slot, buf, "bind_index(buffer)") {
        Some(buf_local) =>
          drv.command_buffer_bind_index(cmd_local, buf_local, index_type, offset)
        None => ()
      }
    None => ()
  }
}

///|
pub fn DriverRouter::command_buffer_bind_uniform(
  self : DriverRouter,
  cmd : UInt64,
  pipe : UInt64,
  binding_slot : Int32,
  buf : UInt64,
  offset : Int32,
  size : Int32,
) -> Unit {
  match self.resolve(cmd, "bind_uniform") {
    Some((slot, cmd_local, drv)) => {
      let pipe_local = match
        self.unpack_same(slot, pipe, "bind_uniform(pipeline)") {
        Some(v) => v
        None => return
      }
      let buf_local = match
        self.unpack_same(slot, buf, "bind_uniform(buffer)") {
        Some(v) => v
        None => return
      }
      drv.command_buffer_bind_uniform(
        cmd_local, pipe_local, binding_slot, buf_local, offset, size,
      )
    }
    None => ()
  }
}

///|
pub fn DriverRouter::command_buffer_bind_texture(
  self : DriverRouter,
  cmd : UInt64,
  pipe : UInt64,
  binding_slot : Int32,
  tex : UInt64,
  sampler : UInt64,
) -> Unit {
  match self.resolve(cmd, "bind_texture") {
    Some((slot, cmd_local, drv)) => {
      let pipe_local = match
        self.unpack_same(slot, pipe, "bind_texture(pipeline)") {
        Some(v) => v
        None => return
      }
      let tex_local = match
        self.unpack_same(slot, tex, "bind_texture(texture)") {
        Some(v) => v
        None => return
      }
      let samp_local = match
        self.unpack_same(slot, sampler, "bind_texture(sampler)") {
        Some(v) => v
        None => return
      }
      drv.command_buffer_bind_texture(
        cmd_local, pipe_local, binding_slot, tex_local, samp_local,
      )
    }
    None => ()
  }
}

///|
pub fn DriverRouter::command_buffer_bind_storage(
  self : DriverRouter,
  cmd : UInt64,
  pipe : UInt64,
  binding_slot : Int32,
  buf : UInt64,
  offset : Int32,
  size : Int32,
) -> Unit {
  match self.resolve(cmd, "bind_storage") {
    Some((slot, cmd_local, drv)) => {
      let pipe_local = match
        self.unpack_same(slot, pipe, "bind_storage(pipeline)") {
        Some(v) => v
        None => return
      }
      let buf_local = match
        self.unpack_same(slot, buf, "bind_storage(buffer)") {
        Some(v) => v
        None => return
      }
      drv.command_buffer_bind_storage(
        cmd_local, pipe_local, binding_slot, buf_local, offset, size,
      )
    }
    None => ()
  }
}

///|
pub fn DriverRouter::command_buffer_bind_storage_image(
  self : DriverRouter,
  cmd : UInt64,
  pipe : UInt64,
  binding_slot : Int32,
  tex : UInt64,
) -> Unit {
  match self.resolve(cmd, "bind_storage_image") {
    Some((slot, cmd_local, drv)) => {
      let pipe_local = match
        self.unpack_same(slot, pipe, "bind_storage_image(pipeline)") {
        Some(v) => v
        None => return
      }
      let tex_local = match
        self.unpack_same(slot, tex, "bind_storage_image(texture)") {
        Some(v) => v
        None => return
      }
      drv.command_buffer_bind_storage_image(
        cmd_local, pipe_local, binding_slot, tex_local,
      )
    }
    None => ()
  }
}

///|
pub fn DriverRouter::command_buffer_bind_bindless_heap(
  self : DriverRouter,
  cmd : UInt64,
  pipe : UInt64,
  heap : UInt64,
  set_index : Int32,
) -> Unit {
  match self.resolve(cmd, "bind_bindless_heap") {
    Some((slot, cmd_local, drv)) => {
      let pipe_local = match
        self.unpack_same(slot, pipe, "bind_bindless_heap(pipeline)") {
        Some(v) => v
        None => return
      }
      let heap_local = match
        self.unpack_same(slot, heap, "bind_bindless_heap(heap)") {
        Some(v) => v
        None => return
      }
      drv.command_buffer_bind_bindless_heap(
        cmd_local, pipe_local, heap_local, set_index,
      )
    }
    None => ()
  }
}

///|
pub fn DriverRouter::command_buffer_bind_accel_struct(
  self : DriverRouter,
  cmd : UInt64,
  pipe : UInt64,
  binding_slot : Int32,
  tlas : UInt64,
) -> Unit {
  match self.resolve(cmd, "bind_accel_struct") {
    Some((slot, cmd_local, drv)) => {
      let pipe_local = match
        self.unpack_same(slot, pipe, "bind_accel_struct(pipeline)") {
        Some(v) => v
        None => return
      }
      let tlas_local = match
        self.unpack_same(slot, tlas, "bind_accel_struct(tlas)") {
        Some(v) => v
        None => return
      }
      drv.command_buffer_bind_accel_struct(
        cmd_local, pipe_local, binding_slot, tlas_local,
      )
    }
    None => ()
  }
}

///|
pub fn DriverRouter::command_buffer_set_viewport(
  self : DriverRouter,
  cmd : UInt64,
  x : Float,
  y : Float,
  width : Float,
  height : Float,
) -> Unit {
  match self.resolve(cmd, "set_viewport") {
    Some((_, cmd_local, drv)) =>
      drv.command_buffer_set_viewport(cmd_local, x, y, width, height)
    None => ()
  }
}

///|
pub fn DriverRouter::command_buffer_set_scissor(
  self : DriverRouter,
  cmd : UInt64,
  x : Int32,
  y : Int32,
  width : Int32,
  height : Int32,
) -> Unit {
  match self.resolve(cmd, "set_scissor") {
    Some((_, cmd_local, drv)) =>
      drv.command_buffer_set_scissor(cmd_local, x, y, width, height)
    None => ()
  }
}

///|
pub fn DriverRouter::command_buffer_set_stencil_reference(
  self : DriverRouter,
  cmd : UInt64,
  reference : Int32,
) -> Unit {
  match self.resolve(cmd, "set_stencil_reference") {
    Some((_, cmd_local, drv)) =>
      drv.command_buffer_set_stencil_reference(cmd_local, reference)
    None => ()
  }
}

///|
pub fn DriverRouter::command_buffer_push_constants_bytes(
  self : DriverRouter,
  cmd : UInt64,
  pipe : UInt64,
  data : Bytes,
  offset : Int32,
) -> Unit {
  match self.resolve(cmd, "push_constants_bytes") {
    Some((slot, cmd_local, drv)) =>
      match self.unpack_same(slot, pipe, "push_constants_bytes(pipeline)") {
        Some(pipe_local) =>
          drv.command_buffer_push_constants_bytes(
            cmd_local, pipe_local, data, offset,
          )
        None => ()
      }
    None => ()
  }
}

///|
pub fn DriverRouter::command_buffer_push_constants_floats(
  self : DriverRouter,
  cmd : UInt64,
  pipe : UInt64,
  data : FixedArray[Float],
  offset : Int32,
) -> Unit {
  match self.resolve(cmd, "push_constants_floats") {
    Some((slot, cmd_local, drv)) =>
      match self.unpack_same(slot, pipe, "push_constants_floats(pipeline)") {
        Some(pipe_local) =>
          drv.command_buffer_push_constants_floats(
            cmd_local, pipe_local, data, offset,
          )
        None => ()
      }
    None => ()
  }
}

///|
pub fn DriverRouter::command_buffer_push_constants_mat4(
  self : DriverRouter,
  cmd : UInt64,
  pipe : UInt64,
  value : @tycho_math.Mat4,
  offset : Int32,
) -> Unit {
  match self.resolve(cmd, "push_constants_mat4") {
    Some((slot, cmd_local, drv)) =>
      match self.unpack_same(slot, pipe, "push_constants_mat4(pipeline)") {
        Some(pipe_local) =>
          drv.command_buffer_push_constants_mat4(
            cmd_local, pipe_local, value, offset,
          )
        None => ()
      }
    None => ()
  }
}

///|
pub fn DriverRouter::command_buffer_draw(
  self : DriverRouter,
  cmd : UInt64,
  vertices : Int32,
  instances : Int32,
) -> Unit {
  match self.resolve(cmd, "draw") {
    Some((_, cmd_local, drv)) =>
      drv.command_buffer_draw(cmd_local, vertices, instances)
    None => ()
  }
}

///|
pub fn DriverRouter::command_buffer_draw_instanced(
  self : DriverRouter,
  cmd : UInt64,
  vertices : Int32,
  instances : Int32,
  first_vertex : Int32,
  first_instance : Int32,
) -> Unit {
  match self.resolve(cmd, "draw_instanced") {
    Some((_, cmd_local, drv)) =>
      drv.command_buffer_draw_instanced(
        cmd_local, vertices, instances, first_vertex, first_instance,
      )
    None => ()
  }
}

///|
pub fn DriverRouter::command_buffer_draw_indexed(
  self : DriverRouter,
  cmd : UInt64,
  indices : Int32,
  instances : Int32,
) -> Unit {
  match self.resolve(cmd, "draw_indexed") {
    Some((_, cmd_local, drv)) =>
      drv.command_buffer_draw_indexed(cmd_local, indices, instances)
    None => ()
  }
}

///|
pub fn DriverRouter::command_buffer_draw_indexed_full(
  self : DriverRouter,
  cmd : UInt64,
  indices : Int32,
  instances : Int32,
  first_index : Int32,
  vertex_offset : Int32,
  first_instance : Int32,
) -> Unit {
  match self.resolve(cmd, "draw_indexed_full") {
    Some((_, cmd_local, drv)) =>
      drv.command_buffer_draw_indexed_full(
        cmd_local, indices, instances, first_index, vertex_offset, first_instance,
      )
    None => ()
  }
}

///|
pub fn DriverRouter::command_buffer_draw_indirect(
  self : DriverRouter,
  cmd : UInt64,
  buf : UInt64,
  offset : Int32,
  draw_count : Int32,
  stride : Int32,
) -> Unit {
  match self.resolve(cmd, "draw_indirect") {
    Some((slot, cmd_local, drv)) =>
      match self.unpack_same(slot, buf, "draw_indirect(buffer)") {
        Some(buf_local) =>
          drv.command_buffer_draw_indirect(
            cmd_local, buf_local, offset, draw_count, stride,
          )
        None => ()
      }
    None => ()
  }
}

///|
pub fn DriverRouter::command_buffer_draw_indexed_indirect(
  self : DriverRouter,
  cmd : UInt64,
  buf : UInt64,
  offset : Int32,
  draw_count : Int32,
  stride : Int32,
) -> Unit {
  match self.resolve(cmd, "draw_indexed_indirect") {
    Some((slot, cmd_local, drv)) =>
      match self.unpack_same(slot, buf, "draw_indexed_indirect(buffer)") {
        Some(buf_local) =>
          drv.command_buffer_draw_indexed_indirect(
            cmd_local, buf_local, offset, draw_count, stride,
          )
        None => ()
      }
    None => ()
  }
}

///|
pub fn DriverRouter::command_buffer_draw_indirect_count(
  self : DriverRouter,
  cmd : UInt64,
  buf : UInt64,
  count_buf : UInt64,
  offset : Int32,
  count_offset : Int32,
  max_draws : Int32,
  stride : Int32,
) -> Unit {
  match self.resolve(cmd, "draw_indirect_count") {
    Some((slot, cmd_local, drv)) => {
      let buf_local = match
        self.unpack_same(slot, buf, "draw_indirect_count(buffer)") {
        Some(v) => v
        None => return
      }
      let cnt_local = match
        self.unpack_same(slot, count_buf, "draw_indirect_count(count_buffer)") {
        Some(v) => v
        None => return
      }
      drv.command_buffer_draw_indirect_count(
        cmd_local, buf_local, cnt_local, offset, count_offset, max_draws, stride,
      )
    }
    None => ()
  }
}

///|
pub fn DriverRouter::command_buffer_draw_indexed_indirect_count(
  self : DriverRouter,
  cmd : UInt64,
  buf : UInt64,
  count_buf : UInt64,
  offset : Int32,
  count_offset : Int32,
  max_draws : Int32,
  stride : Int32,
) -> Unit {
  match self.resolve(cmd, "draw_indexed_indirect_count") {
    Some((slot, cmd_local, drv)) => {
      let buf_local = match
        self.unpack_same(slot, buf, "draw_indexed_indirect_count(buffer)") {
        Some(v) => v
        None => return
      }
      let cnt_local = match
        self.unpack_same(
          slot, count_buf, "draw_indexed_indirect_count(count_buffer)",
        ) {
        Some(v) => v
        None => return
      }
      drv.command_buffer_draw_indexed_indirect_count(
        cmd_local, buf_local, cnt_local, offset, count_offset, max_draws, stride,
      )
    }
    None => ()
  }
}

///|
pub fn DriverRouter::command_buffer_draw_mesh_tasks(
  self : DriverRouter,
  cmd : UInt64,
  x : Int32,
  y : Int32,
  z : Int32,
) -> Unit {
  match self.resolve(cmd, "draw_mesh_tasks") {
    Some((_, cmd_local, drv)) =>
      drv.command_buffer_draw_mesh_tasks(cmd_local, x, y, z)
    None => ()
  }
}

///|
pub fn DriverRouter::command_buffer_draw_mesh_tasks_indirect(
  self : DriverRouter,
  cmd : UInt64,
  buf : UInt64,
  offset : Int32,
  draw_count : Int32,
  stride : Int32,
) -> Unit {
  match self.resolve(cmd, "draw_mesh_tasks_indirect") {
    Some((slot, cmd_local, drv)) =>
      match self.unpack_same(slot, buf, "draw_mesh_tasks_indirect(buffer)") {
        Some(buf_local) =>
          drv.command_buffer_draw_mesh_tasks_indirect(
            cmd_local, buf_local, offset, draw_count, stride,
          )
        None => ()
      }
    None => ()
  }
}

///|
pub fn DriverRouter::command_buffer_dispatch(
  self : DriverRouter,
  cmd : UInt64,
  x : Int32,
  y : Int32,
  z : Int32,
) -> Unit {
  match self.resolve(cmd, "dispatch") {
    Some((_, cmd_local, drv)) => drv.command_buffer_dispatch(cmd_local, x, y, z)
    None => ()
  }
}

///|
pub fn DriverRouter::command_buffer_dispatch_indirect(
  self : DriverRouter,
  cmd : UInt64,
  buf : UInt64,
  offset : Int32,
) -> Unit {
  match self.resolve(cmd, "dispatch_indirect") {
    Some((slot, cmd_local, drv)) =>
      match self.unpack_same(slot, buf, "dispatch_indirect(buffer)") {
        Some(buf_local) =>
          drv.command_buffer_dispatch_indirect(cmd_local, buf_local, offset)
        None => ()
      }
    None => ()
  }
}

///|
pub fn DriverRouter::command_buffer_copy_buffer(
  self : DriverRouter,
  cmd : UInt64,
  src : UInt64,
  dst : UInt64,
  size : Int32,
) -> Unit {
  match self.resolve(cmd, "copy_buffer") {
    Some((slot, cmd_local, drv)) => {
      let src_local = match self.unpack_same(slot, src, "copy_buffer(src)") {
        Some(v) => v
        None => return
      }
      let dst_local = match self.unpack_same(slot, dst, "copy_buffer(dst)") {
        Some(v) => v
        None => return
      }
      drv.command_buffer_copy_buffer(cmd_local, src_local, dst_local, size)
    }
    None => ()
  }
}

///|
pub fn DriverRouter::command_buffer_blit_texture(
  self : DriverRouter,
  cmd : UInt64,
  src : UInt64,
  dst : UInt64,
  filter : @types.Filter,
) -> Unit {
  match self.resolve(cmd, "blit_texture") {
    Some((slot, cmd_local, drv)) => {
      let src_local = match self.unpack_same(slot, src, "blit_texture(src)") {
        Some(v) => v
        None => return
      }
      let dst_local = match self.unpack_same(slot, dst, "blit_texture(dst)") {
        Some(v) => v
        None => return
      }
      drv.command_buffer_blit_texture(cmd_local, src_local, dst_local, filter)
    }
    None => ()
  }
}

///|
pub fn DriverRouter::command_buffer_blit_to_swapchain(
  self : DriverRouter,
  cmd : UInt64,
  src : UInt64,
  sc : UInt64,
) -> Unit {
  match self.resolve(cmd, "blit_to_swapchain") {
    Some((slot, cmd_local, drv)) => {
      let src_local = match
        self.unpack_same(slot, src, "blit_to_swapchain(src)") {
        Some(v) => v
        None => return
      }
      let sc_local = match
        self.unpack_same(slot, sc, "blit_to_swapchain(swapchain)") {
        Some(v) => v
        None => return
      }
      drv.command_buffer_blit_to_swapchain(cmd_local, src_local, sc_local)
    }
    None => ()
  }
}

///|
pub fn DriverRouter::command_buffer_transition_for_sampling(
  self : DriverRouter,
  cmd : UInt64,
  tex : UInt64,
) -> Unit {
  match self.resolve(cmd, "transition_for_sampling") {
    Some((slot, cmd_local, drv)) =>
      match self.unpack_same(slot, tex, "transition_for_sampling(texture)") {
        Some(tex_local) =>
          drv.command_buffer_transition_for_sampling(cmd_local, tex_local)
        None => ()
      }
    None => ()
  }
}

///|
pub fn DriverRouter::command_buffer_transition_for_compute(
  self : DriverRouter,
  cmd : UInt64,
  tex : UInt64,
) -> Unit {
  match self.resolve(cmd, "transition_for_compute") {
    Some((slot, cmd_local, drv)) =>
      match self.unpack_same(slot, tex, "transition_for_compute(texture)") {
        Some(tex_local) =>
          drv.command_buffer_transition_for_compute(cmd_local, tex_local)
        None => ()
      }
    None => ()
  }
}

///|
pub fn DriverRouter::command_buffer_barrier(
  self : DriverRouter,
  cmd : UInt64,
) -> Unit {
  match self.resolve(cmd, "barrier") {
    Some((_, cmd_local, drv)) => drv.command_buffer_barrier(cmd_local)
    None => ()
  }
}

///|
pub fn DriverRouter::command_buffer_reset_timestamps(
  self : DriverRouter,
  cmd : UInt64,
  pool : UInt64,
) -> Unit {
  match self.resolve(cmd, "reset_timestamps") {
    Some((slot, cmd_local, drv)) =>
      match self.unpack_same(slot, pool, "reset_timestamps(pool)") {
        Some(pool_local) =>
          drv.command_buffer_reset_timestamps(cmd_local, pool_local)
        None => ()
      }
    None => ()
  }
}

///|
pub fn DriverRouter::command_buffer_write_timestamp(
  self : DriverRouter,
  cmd : UInt64,
  pool : UInt64,
  index : Int32,
  at_start : Bool,
) -> Unit {
  match self.resolve(cmd, "write_timestamp") {
    Some((slot, cmd_local, drv)) =>
      match self.unpack_same(slot, pool, "write_timestamp(pool)") {
        Some(pool_local) =>
          drv.command_buffer_write_timestamp(
            cmd_local, pool_local, index, at_start,
          )
        None => ()
      }
    None => ()
  }
}

// ---------------------------------------------------------------------------
// Timestamps, Bindless, Ray Tracing
// ---------------------------------------------------------------------------

///|
pub fn DriverRouter::device_create_timestamp_pool(
  self : DriverRouter,
  dev : UInt64,
  count : Int32,
) -> UInt64 {
  match self.resolve(dev, "create_timestamp_pool") {
    Some((slot, local_id, drv)) =>
      pack_handle(slot, drv.device_create_timestamp_pool(local_id, count))
    None => (0 : UInt64)
  }
}

///|
pub fn DriverRouter::timestamp_pool_destroy(
  self : DriverRouter,
  pool : UInt64,
) -> Unit {
  match self.resolve(pool, "timestamp_pool_destroy") {
    Some((_, local_id, drv)) => drv.timestamp_pool_destroy(local_id)
    None => ()
  }
}

///|
pub fn DriverRouter::timestamp_pool_resolve_ns(
  self : DriverRouter,
  pool : UInt64,
  out : FixedArray[FixedArray[Double]],
) -> Int32 {
  match self.resolve(pool, "timestamp_pool_resolve_ns") {
    Some((_, local_id, drv)) => drv.timestamp_pool_resolve_ns(local_id, out)
    None => (-1 : Int32)
  }
}

///|
pub fn DriverRouter::timestamp_pool_elapsed_ms(
  self : DriverRouter,
  pool : UInt64,
  start_idx : Int32,
  end_idx : Int32,
  out : FixedArray[Double],
) -> Int32 {
  match self.resolve(pool, "timestamp_pool_elapsed_ms") {
    Some((_, local_id, drv)) =>
      drv.timestamp_pool_elapsed_ms(local_id, start_idx, end_idx, out)
    None => (-1 : Int32)
  }
}

///|
pub fn DriverRouter::device_create_bindless_heap(
  self : DriverRouter,
  dev : UInt64,
  max_textures : Int32,
) -> UInt64 {
  match self.resolve(dev, "create_bindless_heap") {
    Some((slot, local_id, drv)) =>
      pack_handle(
        slot,
        drv.device_create_bindless_heap(local_id, max_textures),
      )
    None => (0 : UInt64)
  }
}

///|
pub fn DriverRouter::bindless_heap_destroy(
  self : DriverRouter,
  heap : UInt64,
) -> Unit {
  match self.resolve(heap, "bindless_heap_destroy") {
    Some((_, local_id, drv)) => drv.bindless_heap_destroy(local_id)
    None => ()
  }
}

///|
pub fn DriverRouter::bindless_heap_register_texture(
  self : DriverRouter,
  heap : UInt64,
  tex : UInt64,
  sampler : UInt64,
  out_idx : FixedArray[Int32],
) -> Int32 {
  match self.resolve(heap, "bindless_heap_register_texture") {
    Some((slot, heap_local, drv)) => {
      let tex_local = match
        self.unpack_same(slot, tex, "bindless_heap_register_texture(texture)") {
        Some(v) => v
        None => return (-1 : Int32)
      }
      let samp_local = match
        self.unpack_same(
          slot, sampler, "bindless_heap_register_texture(sampler)",
        ) {
        Some(v) => v
        None => return (-1 : Int32)
      }
      drv.bindless_heap_register_texture(
        heap_local, tex_local, samp_local, out_idx,
      )
    }
    None => (-1 : Int32)
  }
}

///|
pub fn DriverRouter::bindless_heap_unregister_texture(
  self : DriverRouter,
  heap : UInt64,
  index : Int32,
) -> Unit {
  match self.resolve(heap, "bindless_heap_unregister_texture") {
    Some((_, local_id, drv)) =>
      drv.bindless_heap_unregister_texture(local_id, index)
    None => ()
  }
}

///|
pub fn DriverRouter::device_create_blas(
  self : DriverRouter,
  dev : UInt64,
  geometries : Array[@types.RayGeometryDesc],
) -> UInt64 {
  match self.resolve(dev, "create_blas") {
    Some((slot, local_id, drv)) => {
      let unpacked : Array[@types.RayGeometryDesc] = []
      for g in geometries {
        let vb_local = match
          self.unpack_same(slot, g.vertex_buffer, "create_blas(vertex_buffer)") {
          Some(v) => v
          None => return (0 : UInt64)
        }
        let (ok, ib_local) = self.unpack_opt_same(
          slot,
          g.index_buffer,
          "create_blas(index_buffer)",
        )
        if !ok {
          return (0 : UInt64)
        }
        unpacked.push({ ..g, vertex_buffer: vb_local, index_buffer: ib_local })
      }
      pack_handle(slot, drv.device_create_blas(local_id, unpacked))
    }
    None => (0 : UInt64)
  }
}

///|
pub fn DriverRouter::device_create_tlas(
  self : DriverRouter,
  dev : UInt64,
  instances : Array[@types.RayInstanceDesc],
) -> UInt64 {
  match self.resolve(dev, "create_tlas") {
    Some((slot, local_id, drv)) => {
      let unpacked : Array[@types.RayInstanceDesc] = []
      for inst in instances {
        let blas_local = match
          self.unpack_same(slot, inst.blas, "create_tlas(blas)") {
          Some(v) => v
          None => return (0 : UInt64)
        }
        unpacked.push({ ..inst, blas: blas_local })
      }
      pack_handle(slot, drv.device_create_tlas(local_id, unpacked))
    }
    None => (0 : UInt64)
  }
}

///|
pub fn DriverRouter::accel_struct_destroy(
  self : DriverRouter,
  accel : UInt64,
) -> Unit {
  match self.resolve(accel, "accel_struct_destroy") {
    Some((_, local_id, drv)) => drv.accel_struct_destroy(local_id)
    None => ()
  }
}
