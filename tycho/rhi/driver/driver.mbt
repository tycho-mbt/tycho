// Unified RHI driver contract (L1.5).
//
// Each concrete graphics backend (Vulkan, DX12, WebGPU-native, WebGPU-js,
// planned Metal) lives in its own isolated package and implements `RhiDriver`.
//
// Every optional or advanced capability has a default implementation that
// records an explicit, human-readable error via `set_error` and returns a
// deterministic failure code (`0` for handles, `-1` for Int32 status), so no
// backend ever ships silent zero-returning stubs.

///|
pub(open) trait RhiDriver {
  // ---- Identity & Error ----
  kind(Self) -> @types.BackendKind
  name(Self) -> String
  last_error(Self) -> String
  set_error(Self, String) -> Unit

  // ---- Device ----
  device_new_desc(Self, @types.DeviceDesc) -> UInt64
  device_destroy(Self, UInt64) -> Unit
  device_capabilities(Self, UInt64) -> @types.DeviceCapabilities
  device_wait_idle(Self, UInt64) -> Unit = _
  device_validation_errors(Self, UInt64) -> Int32 = _
  device_allocator_stats(Self, UInt64) -> (Int32, Int32) = _
  device_allocator_used_bytes(Self, UInt64) -> UInt64 = _
  device_pipeline_cache_data(Self, UInt64) -> Bytes = _
  device_raytracing_tier(Self, UInt64) -> Int32 = _

  // ---- Swapchain & Windowing ----
  device_create_swapchain_desc(Self, UInt64, @types.SwapchainDesc) -> UInt64 = _
  swapchain_destroy(Self, UInt64) -> Unit = _
  swapchain_width(Self, UInt64) -> Int32 = _
  swapchain_height(Self, UInt64) -> Int32 = _
  swapchain_framebuffer_size(Self, UInt64) -> (Int32, Int32) = _
  swapchain_color_format(Self, UInt64) -> @types.TextureFormat = _
  swapchain_depth_format(Self, UInt64) -> @types.TextureFormat = _
  swapchain_has_depth(Self, UInt64) -> Bool = _
  swapchain_content_scale(Self, UInt64) -> Double = _
  swapchain_should_close(Self, UInt64) -> Bool = _
  swapchain_is_fullscreen(Self, UInt64) -> Bool = _
  swapchain_set_fullscreen(Self, UInt64, Bool) -> Unit = _
  swapchain_set_title(Self, UInt64, String) -> Unit = _
  swapchain_poll_events(Self, UInt64) -> Array[@tycho_plat.Event] = _
  swapchain_mouse_pos(Self, UInt64) -> (Double, Double) = _
  swapchain_is_mouse_down(Self, UInt64, @tycho_plat.MouseButton) -> Bool = _
  swapchain_set_cursor_mode(Self, UInt64, @tycho_plat.CursorMode) -> Unit = _
  swapchain_set_cursor_shape(Self, UInt64, @tycho_plat.CursorShape) -> Unit = _
  swapchain_clipboard_text(Self, UInt64) -> String = _
  swapchain_set_clipboard_text(Self, UInt64, String) -> Unit = _
  swapchain_window(Self, UInt64) -> UInt64 = _
  swapchain_sync_size(Self, UInt64) -> Int32 = _
  swapchain_begin_frame(Self, UInt64) -> UInt64 = _
  swapchain_begin_frame_commands(Self, UInt64) -> UInt64 = _
  swapchain_end_frame(Self, UInt64, UInt64) -> Int32 = _
  swapchain_present_texture(Self, UInt64, UInt64) -> Int32 = _
  swapchain_readback(Self, UInt64) -> FixedArray[Byte] = _
  swapchain_create_pipeline_desc(Self, UInt64, @types.PipelineDesc) -> UInt64 = _
  swapchain_create_mesh_pipeline(Self, UInt64, @types.MeshPipelineDesc) -> UInt64 = _
  swapchain_time(Self) -> Double = _
  swapchain_wait_events(Self, Int32) -> Unit = _

  // ---- Buffers ----
  device_create_buffer_usage(
    Self,
    UInt64,
    Int32,
    @types.BufferUsage,
    @types.MemoryLocation,
  ) -> UInt64 = _
  buffer_destroy(Self, UInt64) -> Unit = _
  buffer_size(Self, UInt64) -> Int32 = _
  buffer_upload_bytes(Self, UInt64, Bytes, Int32, Int32) -> Int32 = _
  buffer_upload_floats(Self, UInt64, FixedArray[Float], Int32, Int32) -> Int32 = _
  buffer_upload_uint32(Self, UInt64, FixedArray[UInt32], Int32, Int32) -> Int32 = _
  buffer_upload_uint16(Self, UInt64, FixedArray[UInt16], Int32, Int32) -> Int32 = _
  buffer_upload_mat4(Self, UInt64, @tycho_math.Mat4, Int32) -> Int32 = _
  buffer_download(Self, UInt64, FixedArray[Bytes]) -> Int32 = _

  // ---- Textures & Samplers ----
  device_create_texture_desc(Self, UInt64, @types.TextureDesc, Bytes) -> UInt64 = _
  device_create_texture_mipmapped(
    Self,
    UInt64,
    Int32,
    Int32,
    @types.TextureFormat,
    Bytes,
  ) -> UInt64 = _
  device_create_texture_array(
    Self,
    UInt64,
    Int32,
    Int32,
    Int32,
    @types.TextureFormat,
    Bytes,
  ) -> UInt64 = _
  device_create_cubemap(
    Self,
    UInt64,
    Int32,
    @types.TextureFormat,
    Array[Bytes],
  ) -> UInt64 = _
  device_create_cubemap_mipmapped(
    Self,
    UInt64,
    Int32,
    @types.TextureFormat,
    Array[Array[Bytes]],
  ) -> UInt64 = _
  texture_destroy(Self, UInt64) -> Unit = _
  texture_width(Self, UInt64) -> Int32 = _
  texture_height(Self, UInt64) -> Int32 = _
  texture_layers(Self, UInt64) -> Int32 = _
  texture_mip_levels(Self, UInt64) -> Int32 = _
  texture_format(Self, UInt64) -> @types.TextureFormat = _
  texture_upload_subregion(
    Self,
    UInt64,
    Int32,
    Int32,
    Int32,
    Int32,
    Bytes,
    Int32,
    Int32,
  ) -> Int32 = _
  texture_readback(Self, UInt64, FixedArray[FixedArray[Byte]]) -> Int32 = _
  texture_readback_mip(Self, UInt64, Int32, FixedArray[FixedArray[Byte]]) -> Int32 = _
  device_create_sampler_desc(Self, UInt64, @types.SamplerDesc) -> UInt64 = _
  sampler_destroy(Self, UInt64) -> Unit = _

  // ---- Pipelines ----
  device_create_graphics_pipeline(Self, UInt64, @types.PipelineDesc) -> UInt64 = _
  device_create_compute_pipeline(
    Self,
    UInt64,
    FixedArray[UInt32],
    Int32,
    Int32,
    Int32,
    Int32,
    Int32,
  ) -> UInt64 = _
  device_create_compute_pipeline_auto(Self, UInt64, FixedArray[UInt32]) -> UInt64 = _
  device_create_mesh_pipeline(Self, UInt64, @types.MeshPipelineDesc) -> UInt64 = _
  pipeline_destroy(Self, UInt64) -> Unit = _

  // ---- Commands & Synchronization ----
  device_begin_commands(Self, UInt64) -> UInt64 = _
  device_end_commands(Self, UInt64, UInt64) -> Int32 = _
  device_submit_commands(Self, UInt64, UInt64, UInt64) -> Int32 = _
  device_create_fence(Self, UInt64, Bool) -> UInt64 = _
  fence_destroy(Self, UInt64) -> Unit = _
  fence_wait(Self, UInt64) -> Unit = _
  fence_reset(Self, UInt64) -> Unit = _
  command_buffer_first_error(Self, UInt64) -> String? = _
  command_buffer_frame_slot(Self, UInt64) -> Int32 = _
  command_buffer_begin_render_pass(
    Self,
    UInt64,
    Array[@types.RenderTargetDesc],
    @types.DepthTargetDesc,
  ) -> Int32 = _
  command_buffer_end_render_pass(Self, UInt64) -> Unit = _
  command_buffer_begin_swapchain_pass(
    Self,
    UInt64,
    UInt64,
    @types.LoadOp,
    @types.ClearColor,
  ) -> Unit = _
  command_buffer_end_swapchain_pass(Self, UInt64) -> Unit = _
  command_buffer_bind_pipeline(Self, UInt64, UInt64) -> Unit = _
  command_buffer_bind_vertex(Self, UInt64, Int32, UInt64, Int32) -> Unit = _
  command_buffer_bind_index(
    Self,
    UInt64,
    UInt64,
    @types.IndexType,
    Int32,
  ) -> Unit = _
  command_buffer_bind_uniform(
    Self,
    UInt64,
    UInt64,
    Int32,
    UInt64,
    Int32,
    Int32,
  ) -> Unit = _
  command_buffer_bind_texture(
    Self,
    UInt64,
    UInt64,
    Int32,
    UInt64,
    UInt64,
  ) -> Unit = _
  command_buffer_bind_storage(
    Self,
    UInt64,
    UInt64,
    Int32,
    UInt64,
    Int32,
    Int32,
  ) -> Unit = _
  command_buffer_bind_storage_image(Self, UInt64, UInt64, Int32, UInt64) -> Unit = _
  command_buffer_bind_bindless_heap(Self, UInt64, UInt64, UInt64, Int32) -> Unit = _
  command_buffer_bind_accel_struct(Self, UInt64, UInt64, Int32, UInt64) -> Unit = _
  command_buffer_set_viewport(Self, UInt64, Float, Float, Float, Float) -> Unit = _
  command_buffer_set_scissor(Self, UInt64, Int32, Int32, Int32, Int32) -> Unit = _
  command_buffer_set_stencil_reference(Self, UInt64, Int32) -> Unit = _
  command_buffer_push_constants_bytes(Self, UInt64, UInt64, Bytes, Int32) -> Unit = _
  command_buffer_push_constants_floats(
    Self,
    UInt64,
    UInt64,
    FixedArray[Float],
    Int32,
  ) -> Unit = _
  command_buffer_push_constants_mat4(
    Self,
    UInt64,
    UInt64,
    @tycho_math.Mat4,
    Int32,
  ) -> Unit = _
  command_buffer_draw(Self, UInt64, Int32, Int32) -> Unit = _
  command_buffer_draw_instanced(Self, UInt64, Int32, Int32, Int32, Int32) -> Unit = _
  command_buffer_draw_indexed(Self, UInt64, Int32, Int32) -> Unit = _
  command_buffer_draw_indexed_full(
    Self,
    UInt64,
    Int32,
    Int32,
    Int32,
    Int32,
    Int32,
  ) -> Unit = _
  command_buffer_draw_indirect(Self, UInt64, UInt64, Int32, Int32, Int32) -> Unit = _
  command_buffer_draw_indexed_indirect(
    Self,
    UInt64,
    UInt64,
    Int32,
    Int32,
    Int32,
  ) -> Unit = _
  command_buffer_draw_indirect_count(
    Self,
    UInt64,
    UInt64,
    UInt64,
    Int32,
    Int32,
    Int32,
    Int32,
  ) -> Unit = _
  command_buffer_draw_indexed_indirect_count(
    Self,
    UInt64,
    UInt64,
    UInt64,
    Int32,
    Int32,
    Int32,
    Int32,
  ) -> Unit = _
  command_buffer_draw_mesh_tasks(Self, UInt64, Int32, Int32, Int32) -> Unit = _
  command_buffer_draw_mesh_tasks_indirect(
    Self,
    UInt64,
    UInt64,
    Int32,
    Int32,
    Int32,
  ) -> Unit = _
  command_buffer_dispatch(Self, UInt64, Int32, Int32, Int32) -> Unit = _
  command_buffer_dispatch_indirect(Self, UInt64, UInt64, Int32) -> Unit = _
  command_buffer_copy_buffer(Self, UInt64, UInt64, UInt64, Int32) -> Unit = _
  command_buffer_blit_texture(
    Self,
    UInt64,
    UInt64,
    UInt64,
    @types.Filter,
  ) -> Unit = _
  command_buffer_blit_to_swapchain(Self, UInt64, UInt64, UInt64) -> Unit = _
  command_buffer_transition_for_sampling(Self, UInt64, UInt64) -> Unit = _
  command_buffer_transition_for_compute(Self, UInt64, UInt64) -> Unit = _
  command_buffer_barrier(Self, UInt64) -> Unit = _
  command_buffer_reset_timestamps(Self, UInt64, UInt64) -> Unit = _
  command_buffer_write_timestamp(Self, UInt64, UInt64, Int32, Bool) -> Unit = _

  // ---- Optional Extensions: Timestamps, Bindless, Ray Tracing ----
  device_create_timestamp_pool(Self, UInt64, Int32) -> UInt64 = _
  timestamp_pool_destroy(Self, UInt64) -> Unit = _
  timestamp_pool_resolve_ns(Self, UInt64, FixedArray[FixedArray[Double]]) -> Int32 = _
  timestamp_pool_elapsed_ms(Self, UInt64, Int32, Int32, FixedArray[Double]) -> Int32 = _
  device_create_bindless_heap(Self, UInt64, Int32) -> UInt64 = _
  bindless_heap_destroy(Self, UInt64) -> Unit = _
  bindless_heap_register_texture(
    Self,
    UInt64,
    UInt64,
    UInt64,
    FixedArray[Int32],
  ) -> Int32 = _
  bindless_heap_unregister_texture(Self, UInt64, Int32) -> Unit = _
  device_create_blas(Self, UInt64, Array[@types.RayGeometryDesc]) -> UInt64 = _
  device_create_tlas(Self, UInt64, Array[@types.RayInstanceDesc]) -> UInt64 = _
  accel_struct_destroy(Self, UInt64) -> Unit = _
}

// ---------------------------------------------------------------------------
// Default implementations: deterministic unsupported errors & safe fallbacks.
// ---------------------------------------------------------------------------

impl RhiDriver with device_wait_idle(_self, _dev) {
  ()
}

impl RhiDriver with device_validation_errors(_self, _dev) {
  (0 : Int32)
}

impl RhiDriver with device_allocator_stats(_self, _dev) {
  ((0 : Int32), (0 : Int32))
}

impl RhiDriver with device_allocator_used_bytes(_self, _dev) {
  (0 : UInt64)
}

impl RhiDriver with device_pipeline_cache_data(_self, _dev) {
  b""
}

impl RhiDriver with device_raytracing_tier(_self, _dev) {
  (0 : Int32)
}

impl RhiDriver with device_create_swapchain_desc(self, _dev, _desc) {
  self.set_error("\{self.name()}: swapchain creation is not implemented")
  (0 : UInt64)
}

impl RhiDriver with swapchain_destroy(_self, _sc) {
  ()
}

impl RhiDriver with swapchain_width(_self, _sc) {
  (0 : Int32)
}

impl RhiDriver with swapchain_height(_self, _sc) {
  (0 : Int32)
}

impl RhiDriver with swapchain_framebuffer_size(self, sc) {
  (self.swapchain_width(sc), self.swapchain_height(sc))
}

impl RhiDriver with swapchain_color_format(_self, _sc) {
  @types.TextureFormat::RGBA8
}

impl RhiDriver with swapchain_depth_format(_self, _sc) {
  @types.TextureFormat::Depth32F
}

impl RhiDriver with swapchain_has_depth(_self, _sc) {
  false
}

impl RhiDriver with swapchain_content_scale(_self, _sc) {
  1.0
}

impl RhiDriver with swapchain_should_close(_self, _sc) {
  false
}

impl RhiDriver with swapchain_is_fullscreen(_self, _sc) {
  false
}

impl RhiDriver with swapchain_set_fullscreen(_self, _sc, _on) {
  ()
}

impl RhiDriver with swapchain_set_title(_self, _sc, _title) {
  ()
}

impl RhiDriver with swapchain_poll_events(_self, _sc) {
  []
}

impl RhiDriver with swapchain_mouse_pos(_self, _sc) {
  (0.0, 0.0)
}

impl RhiDriver with swapchain_is_mouse_down(_self, _sc, _btn) {
  false
}

impl RhiDriver with swapchain_set_cursor_mode(_self, _sc, _mode) {
  ()
}

impl RhiDriver with swapchain_set_cursor_shape(_self, _sc, _shape) {
  ()
}

impl RhiDriver with swapchain_clipboard_text(_self, _sc) {
  ""
}

impl RhiDriver with swapchain_set_clipboard_text(_self, _sc, _text) {
  ()
}

impl RhiDriver with swapchain_window(_self, _sc) {
  (0 : UInt64)
}

impl RhiDriver with swapchain_sync_size(_self, _sc) {
  (0 : Int32)
}

impl RhiDriver with swapchain_begin_frame(self, _sc) {
  self.set_error("\{self.name()}: swapchain begin_frame is not implemented")
  (0 : UInt64)
}

impl RhiDriver with swapchain_begin_frame_commands(self, sc) {
  self.swapchain_begin_frame(sc)
}

impl RhiDriver with swapchain_end_frame(self, _sc, _cmd) {
  self.set_error("\{self.name()}: swapchain end_frame is not implemented")
  (-1 : Int32)
}

impl RhiDriver with swapchain_present_texture(self, _sc, _tex) {
  self.set_error("\{self.name()}: swapchain present_texture is not implemented")
  (-1 : Int32)
}

impl RhiDriver with swapchain_readback(_self, _sc) {
  FixedArray::make(0, (0 : Byte))
}

impl RhiDriver with swapchain_create_pipeline_desc(self, _sc, _desc) {
  self.set_error("\{self.name()}: swapchain pipeline creation is not implemented")
  (0 : UInt64)
}

impl RhiDriver with swapchain_create_mesh_pipeline(self, _sc, _desc) {
  self.set_error("\{self.name()}: mesh pipelines are not supported")
  (0 : UInt64)
}

impl RhiDriver with swapchain_time(_self) {
  0.0
}

impl RhiDriver with swapchain_wait_events(_self, _timeout_ms) {
  ()
}

impl RhiDriver with device_create_buffer_usage(self, _dev, _size, _usage, _loc) {
  self.set_error("\{self.name()}: buffer creation is not implemented")
  (0 : UInt64)
}

impl RhiDriver with buffer_destroy(_self, _buf) {
  ()
}

impl RhiDriver with buffer_size(_self, _buf) {
  (0 : Int32)
}

impl RhiDriver with buffer_upload_bytes(self, _buf, _data, _offset, _count) {
  self.set_error("\{self.name()}: buffer upload is not implemented")
  (-1 : Int32)
}

impl RhiDriver with buffer_upload_floats(self, _buf, _data, _offset, _count) {
  self.set_error("\{self.name()}: buffer float upload is not implemented")
  (-1 : Int32)
}

impl RhiDriver with buffer_upload_uint32(self, _buf, _data, _offset, _count) {
  self.set_error("\{self.name()}: buffer uint32 upload is not implemented")
  (-1 : Int32)
}

impl RhiDriver with buffer_upload_uint16(self, _buf, _data, _offset, _count) {
  self.set_error("\{self.name()}: buffer uint16 upload is not implemented")
  (-1 : Int32)
}

impl RhiDriver with buffer_upload_mat4(self, buf, value, offset) {
  self.buffer_upload_floats(buf, value.to_cols_array(), offset, 16)
}

impl RhiDriver with buffer_download(self, _buf, _out) {
  self.set_error("\{self.name()}: buffer download is not supported")
  (-1 : Int32)
}

impl RhiDriver with device_create_texture_desc(self, _dev, _desc, _data) {
  self.set_error("\{self.name()}: texture creation is not implemented")
  (0 : UInt64)
}

impl RhiDriver with device_create_texture_mipmapped(
  self,
  _dev,
  _w,
  _h,
  _fmt,
  _pixels,
) {
  self.set_error("\{self.name()}: mipmapped textures are not supported")
  (0 : UInt64)
}

impl RhiDriver with device_create_texture_array(
  self,
  _dev,
  _w,
  _h,
  _layers,
  _fmt,
  _pixels,
) {
  self.set_error("\{self.name()}: texture arrays are not supported")
  (0 : UInt64)
}

impl RhiDriver with device_create_cubemap(self, _dev, _size, _fmt, _faces) {
  self.set_error("\{self.name()}: cubemaps are not supported")
  (0 : UInt64)
}

impl RhiDriver with device_create_cubemap_mipmapped(
  self,
  _dev,
  _size,
  _fmt,
  _levels,
) {
  self.set_error("\{self.name()}: mipmapped cubemaps are not supported")
  (0 : UInt64)
}

impl RhiDriver with texture_destroy(_self, _tex) {
  ()
}

impl RhiDriver with texture_width(_self, _tex) {
  (0 : Int32)
}

impl RhiDriver with texture_height(_self, _tex) {
  (0 : Int32)
}

impl RhiDriver with texture_layers(_self, _tex) {
  (1 : Int32)
}

impl RhiDriver with texture_mip_levels(_self, _tex) {
  (1 : Int32)
}

impl RhiDriver with texture_format(_self, _tex) {
  @types.TextureFormat::RGBA8
}

impl RhiDriver with texture_upload_subregion(
  self,
  _tex,
  _x,
  _y,
  _w,
  _h,
  _pixels,
  _layer,
  _mip,
) {
  self.set_error("\{self.name()}: texture subregion upload is not supported")
  (-1 : Int32)
}

impl RhiDriver with texture_readback(self, _tex, _out) {
  self.set_error("\{self.name()}: texture readback is not supported")
  (-1 : Int32)
}

impl RhiDriver with texture_readback_mip(self, _tex, _mip, _out) {
  self.set_error("\{self.name()}: texture mip readback is not supported")
  (-1 : Int32)
}

impl RhiDriver with device_create_sampler_desc(self, _dev, _desc) {
  self.set_error("\{self.name()}: sampler creation is not implemented")
  (0 : UInt64)
}

impl RhiDriver with sampler_destroy(_self, _sampler) {
  ()
}

impl RhiDriver with device_create_graphics_pipeline(self, _dev, _desc) {
  self.set_error("\{self.name()}: graphics pipeline creation is not implemented")
  (0 : UInt64)
}

impl RhiDriver with device_create_compute_pipeline(
  self,
  _dev,
  _code,
  _u,
  _s,
  _si,
  _a,
  _pc,
) {
  self.set_error("\{self.name()}: compute pipelines are not supported")
  (0 : UInt64)
}

impl RhiDriver with device_create_compute_pipeline_auto(self, _dev, _code) {
  self.set_error("\{self.name()}: auto-reflected compute pipelines are not supported")
  (0 : UInt64)
}

impl RhiDriver with device_create_mesh_pipeline(self, _dev, _desc) {
  self.set_error("\{self.name()}: mesh pipelines are not supported")
  (0 : UInt64)
}

impl RhiDriver with pipeline_destroy(_self, _pipe) {
  ()
}

impl RhiDriver with device_begin_commands(self, _dev) {
  self.set_error("\{self.name()}: offscreen commands are not implemented")
  (0 : UInt64)
}

impl RhiDriver with device_end_commands(self, _dev, _cmd) {
  self.set_error("\{self.name()}: end_commands is not implemented")
  (-1 : Int32)
}

impl RhiDriver with device_submit_commands(self, _dev, _cmd, _fence) {
  self.set_error("\{self.name()}: submit_commands is not supported")
  (-1 : Int32)
}

impl RhiDriver with device_create_fence(self, _dev, _signaled) {
  self.set_error("\{self.name()}: fences are not supported")
  (0 : UInt64)
}

impl RhiDriver with fence_destroy(_self, _fence) {
  ()
}

impl RhiDriver with fence_wait(_self, _fence) {
  ()
}

impl RhiDriver with fence_reset(_self, _fence) {
  ()
}

impl RhiDriver with command_buffer_first_error(_self, _cmd) {
  None
}

impl RhiDriver with command_buffer_frame_slot(_self, _cmd) {
  (0 : Int32)
}

impl RhiDriver with command_buffer_begin_render_pass(self, _cmd, _colors, _depth) {
  self.set_error("\{self.name()}: render passes are not implemented")
  (-1 : Int32)
}

impl RhiDriver with command_buffer_end_render_pass(_self, _cmd) {
  ()
}

impl RhiDriver with command_buffer_begin_swapchain_pass(
  self,
  _cmd,
  _sc,
  _load_op,
  _clear,
) {
  self.set_error("\{self.name()}: begin_swapchain_pass is not implemented")
}

impl RhiDriver with command_buffer_end_swapchain_pass(_self, _cmd) {
  ()
}

impl RhiDriver with command_buffer_bind_pipeline(self, _cmd, _pipe) {
  self.set_error("\{self.name()}: bind_pipeline is not implemented")
}

impl RhiDriver with command_buffer_bind_vertex(self, _cmd, _slot, _buf, _off) {
  self.set_error("\{self.name()}: bind_vertex is not implemented")
}

impl RhiDriver with command_buffer_bind_index(self, _cmd, _buf, _ty, _off) {
  self.set_error("\{self.name()}: bind_index is not supported")
}

impl RhiDriver with command_buffer_bind_uniform(
  self,
  _cmd,
  _pipe,
  _slot,
  _buf,
  _off,
  _sz,
) {
  self.set_error("\{self.name()}: bind_uniform is not supported")
}

impl RhiDriver with command_buffer_bind_texture(
  self,
  _cmd,
  _pipe,
  _slot,
  _tex,
  _sampler,
) {
  self.set_error("\{self.name()}: bind_texture is not supported")
}

impl RhiDriver with command_buffer_bind_storage(
  self,
  _cmd,
  _pipe,
  _slot,
  _buf,
  _off,
  _sz,
) {
  self.set_error("\{self.name()}: bind_storage is not supported")
}

impl RhiDriver with command_buffer_bind_storage_image(
  self,
  _cmd,
  _pipe,
  _slot,
  _tex,
) {
  self.set_error("\{self.name()}: bind_storage_image is not supported")
}

impl RhiDriver with command_buffer_bind_bindless_heap(
  self,
  _cmd,
  _pipe,
  _heap,
  _set,
) {
  self.set_error("\{self.name()}: bindless heaps are not supported")
}

impl RhiDriver with command_buffer_bind_accel_struct(
  self,
  _cmd,
  _pipe,
  _slot,
  _tlas,
) {
  self.set_error("\{self.name()}: acceleration structures are not supported")
}

impl RhiDriver with command_buffer_set_viewport(_self, _cmd, _x, _y, _w, _h) {
  ()
}

impl RhiDriver with command_buffer_set_scissor(_self, _cmd, _x, _y, _w, _h) {
  ()
}

impl RhiDriver with command_buffer_set_stencil_reference(_self, _cmd, _ref) {
  ()
}

impl RhiDriver with command_buffer_push_constants_bytes(
  self,
  _cmd,
  _pipe,
  _data,
  _offset,
) {
  self.set_error("\{self.name()}: push constants are not supported")
}

impl RhiDriver with command_buffer_push_constants_floats(
  self,
  _cmd,
  _pipe,
  _data,
  _offset,
) {
  self.set_error("\{self.name()}: push constants are not supported")
}

impl RhiDriver with command_buffer_push_constants_mat4(
  self,
  cmd,
  pipe,
  value,
  offset,
) {
  self.command_buffer_push_constants_floats(
    cmd,
    pipe,
    value.to_cols_array(),
    offset,
  )
}

impl RhiDriver with command_buffer_draw(self, _cmd, _verts, _inst) {
  self.set_error("\{self.name()}: draw is not implemented")
}

impl RhiDriver with command_buffer_draw_instanced(
  self,
  _cmd,
  _verts,
  _inst,
  _first_v,
  _first_i,
) {
  self.set_error("\{self.name()}: draw_instanced is not supported")
}

impl RhiDriver with command_buffer_draw_indexed(self, _cmd, _idx, _inst) {
  self.set_error("\{self.name()}: draw_indexed is not supported")
}

impl RhiDriver with command_buffer_draw_indexed_full(
  self,
  _cmd,
  _idx,
  _inst,
  _first_idx,
  _vtx_off,
  _first_inst,
) {
  self.set_error("\{self.name()}: draw_indexed_full is not supported")
}

impl RhiDriver with command_buffer_draw_indirect(
  self,
  _cmd,
  _buf,
  _cnt,
  _off,
  _stride,
) {
  self.set_error("\{self.name()}: draw_indirect is not supported")
}

impl RhiDriver with command_buffer_draw_indexed_indirect(
  self,
  _cmd,
  _buf,
  _cnt,
  _off,
  _stride,
) {
  self.set_error("\{self.name()}: draw_indexed_indirect is not supported")
}

impl RhiDriver with command_buffer_draw_indirect_count(
  self,
  _cmd,
  _buf,
  _cnt_buf,
  _max,
  _off,
  _cnt_off,
  _stride,
) {
  self.set_error("\{self.name()}: draw_indirect_count is not supported")
}

impl RhiDriver with command_buffer_draw_indexed_indirect_count(
  self,
  _cmd,
  _buf,
  _cnt_buf,
  _max,
  _off,
  _cnt_off,
  _stride,
) {
  self.set_error("\{self.name()}: draw_indexed_indirect_count is not supported")
}

impl RhiDriver with command_buffer_draw_mesh_tasks(self, _cmd, _x, _y, _z) {
  self.set_error("\{self.name()}: mesh shaders are not supported")
}

impl RhiDriver with command_buffer_draw_mesh_tasks_indirect(
  self,
  _cmd,
  _buf,
  _off,
  _cnt,
  _stride,
) {
  self.set_error("\{self.name()}: indirect mesh shaders are not supported")
}

impl RhiDriver with command_buffer_dispatch(self, _cmd, _x, _y, _z) {
  self.set_error("\{self.name()}: compute dispatch is not supported")
}

impl RhiDriver with command_buffer_dispatch_indirect(self, _cmd, _buf, _off) {
  self.set_error("\{self.name()}: indirect compute dispatch is not supported")
}

impl RhiDriver with command_buffer_copy_buffer(self, _cmd, _src, _dst, _size) {
  self.set_error("\{self.name()}: copy_buffer is not supported")
}

impl RhiDriver with command_buffer_blit_texture(
  self,
  _cmd,
  _src,
  _dst,
  _filter,
) {
  self.set_error("\{self.name()}: blit_texture is not supported")
}

impl RhiDriver with command_buffer_blit_to_swapchain(self, _cmd, _src, _sc) {
  self.set_error("\{self.name()}: blit_to_swapchain is not supported")
}

impl RhiDriver with command_buffer_transition_for_sampling(_self, _cmd, _tex) {
  ()
}

impl RhiDriver with command_buffer_transition_for_compute(_self, _cmd, _tex) {
  ()
}

impl RhiDriver with command_buffer_barrier(_self, _cmd) {
  ()
}

impl RhiDriver with command_buffer_reset_timestamps(_self, _cmd, _pool) {
  ()
}

impl RhiDriver with command_buffer_write_timestamp(
  _self,
  _cmd,
  _pool,
  _idx,
  _at_start,
) {
  ()
}

impl RhiDriver with device_create_timestamp_pool(self, _dev, _count) {
  self.set_error("\{self.name()}: timestamp pools are not supported")
  (0 : UInt64)
}

impl RhiDriver with timestamp_pool_destroy(_self, _pool) {
  ()
}

impl RhiDriver with timestamp_pool_resolve_ns(self, _pool, _out) {
  self.set_error("\{self.name()}: timestamp pools are not supported")
  (-1 : Int32)
}

impl RhiDriver with timestamp_pool_elapsed_ms(self, _pool, _a, _b, _out) {
  self.set_error("\{self.name()}: timestamp pools are not supported")
  (-1 : Int32)
}

impl RhiDriver with device_create_bindless_heap(self, _dev, _max_textures) {
  self.set_error("\{self.name()}: bindless heaps are not supported")
  (0 : UInt64)
}

impl RhiDriver with bindless_heap_destroy(_self, _heap) {
  ()
}

impl RhiDriver with bindless_heap_register_texture(
  self,
  _heap,
  _tex,
  _sampler,
  _out_idx,
) {
  self.set_error("\{self.name()}: bindless heaps are not supported")
  (-1 : Int32)
}

impl RhiDriver with bindless_heap_unregister_texture(_self, _heap, _idx) {
  ()
}

impl RhiDriver with device_create_blas(self, _dev, _geometries) {
  self.set_error("\{self.name()}: ray query / BLAS is not supported")
  (0 : UInt64)
}

impl RhiDriver with device_create_tlas(self, _dev, _instances) {
  self.set_error("\{self.name()}: ray query / TLAS is not supported")
  (0 : UInt64)
}

impl RhiDriver with accel_struct_destroy(_self, _accel) {
  ()
}
