// Browser WebGPU RHI driver (`WgpuJsDriver`) implementing `@driver.RhiDriver`.

///|
pub struct WgpuJsDriver {
  priv _marker : Int
}

///|
pub fn WgpuJsDriver::new() -> WgpuJsDriver {
  { _marker: 0 }
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with kind(_self) {
  @types.BackendKind::WebGpu
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with name(_self) {
  "wgpu-js"
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with last_error(_self) {
  backend_last_error()
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with set_error(_self, msg) {
  set_error(msg)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with device_new_desc(_self, desc) {
  backend_device_new_desc(desc)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with device_destroy(_self, id) {
  backend_device_destroy(id)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with device_capabilities(_self, id) {
  backend_device_capabilities(id)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with device_validation_errors(
  _self,
  id,
) {
  (js_validation_errors(id.to_int()) : Int32)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with device_create_swapchain_desc(
  _self,
  dev,
  desc,
) {
  backend_device_create_swapchain_desc(dev, desc)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with swapchain_destroy(_self, id) {
  backend_swapchain_destroy(id)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with swapchain_width(_self, id) {
  backend_swapchain_width(id)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with swapchain_height(_self, id) {
  backend_swapchain_height(id)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with swapchain_color_format(
  _self,
  id,
) {
  backend_swapchain_color_format(id)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with swapchain_depth_format(
  _self,
  id,
) {
  backend_swapchain_depth_format(id)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with swapchain_has_depth(_self, id) {
  backend_swapchain_has_depth(id)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with swapchain_begin_frame(
  _self,
  sc,
) {
  backend_swapchain_begin_frame(sc)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with swapchain_begin_frame_commands(
  _self,
  sc,
) {
  backend_swapchain_begin_frame_commands(sc)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with swapchain_end_frame(
  _self,
  sc,
  cmd,
) {
  backend_swapchain_end_frame(sc, cmd)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with swapchain_present_texture(
  _self,
  sc,
  tex,
) {
  backend_swapchain_present_texture(sc, tex)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with device_create_buffer_usage(
  _self,
  dev,
  size,
  usage,
  loc,
) {
  backend_device_create_buffer_usage(dev, size, usage, loc)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with buffer_destroy(_self, id) {
  backend_buffer_destroy(id)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with buffer_size(_self, id) {
  backend_buffer_size(id)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with buffer_upload_bytes(
  _self,
  id,
  data,
  offset,
  count,
) {
  backend_buffer_upload_bytes(id, data, offset, count)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with buffer_upload_floats(
  _self,
  id,
  data,
  offset,
  count,
) {
  backend_buffer_upload_floats(id, data, offset, count)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with buffer_upload_uint32(
  _self,
  id,
  data,
  offset,
  count,
) {
  backend_buffer_upload_uint32(id, data, offset, count)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with buffer_upload_uint16(
  _self,
  id,
  data,
  offset,
  count,
) {
  backend_buffer_upload_uint16(id, data, offset, count)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with buffer_upload_mat4(
  _self,
  id,
  value,
  offset,
) {
  backend_buffer_upload_mat4(id, value, offset)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with buffer_download(
  _self,
  id,
  out,
) {
  backend_buffer_download(id, out)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with device_create_texture_desc(
  _self,
  dev,
  desc,
  data,
) {
  backend_device_create_texture_desc(dev, desc, data)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with device_create_texture_mipmapped(
  _self,
  dev,
  w,
  h,
  fmt,
  pixels,
) {
  backend_device_create_texture_mipmapped(dev, w, h, fmt, pixels)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with device_create_texture_array(
  _self,
  dev,
  w,
  h,
  layers,
  fmt,
  pixels,
) {
  backend_device_create_texture_array(dev, w, h, layers, fmt, pixels)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with texture_destroy(_self, id) {
  backend_texture_destroy(id)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with texture_width(_self, id) {
  backend_texture_width(id)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with texture_height(_self, id) {
  backend_texture_height(id)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with texture_layers(_self, id) {
  backend_texture_layers(id)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with texture_mip_levels(_self, id) {
  backend_texture_mip_levels(id)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with texture_format(_self, id) {
  backend_texture_format(id)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with texture_upload_subregion(
  _self,
  id,
  x,
  y,
  w,
  h,
  pixels,
  layer,
  mip,
) {
  backend_texture_upload_subregion(id, x, y, w, h, pixels, layer, mip)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with texture_readback(
  _self,
  id,
  out,
) {
  backend_texture_readback(id, out)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with texture_readback_mip(
  _self,
  id,
  mip,
  out,
) {
  backend_texture_readback_mip(id, mip, out)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with device_create_sampler_desc(
  _self,
  dev,
  desc,
) {
  backend_device_create_sampler_desc(dev, desc)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with sampler_destroy(_self, id) {
  backend_sampler_destroy(id)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with device_create_graphics_pipeline(
  _self,
  dev,
  desc,
) {
  backend_device_create_graphics_pipeline(dev, desc)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with device_create_compute_pipeline(
  _self,
  dev,
  words,
  u,
  s,
  si,
  a,
  pc,
) {
  backend_device_create_compute_pipeline(dev, words, u, s, si, a, pc)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with device_create_compute_pipeline_auto(
  _self,
  dev,
  words,
) {
  backend_device_create_compute_pipeline_auto(dev, words)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with pipeline_destroy(_self, id) {
  backend_pipeline_destroy(id)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with device_begin_commands(
  _self,
  dev,
) {
  backend_device_begin_commands(dev)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with device_end_commands(
  _self,
  dev,
  cmd,
) {
  backend_device_end_commands(dev, cmd)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with device_submit_commands(
  _self,
  dev,
  cmd,
  fence,
) {
  backend_device_submit_commands(dev, cmd, fence)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_begin_render_pass(
  _self,
  cmd,
  colors,
  depth,
) {
  backend_command_buffer_begin_render_pass(cmd, colors, depth)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_end_render_pass(
  _self,
  cmd,
) {
  backend_command_buffer_end_render_pass(cmd)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_begin_swapchain_pass(
  _self,
  cmd,
  sc,
  load_op,
  clear,
) {
  backend_command_buffer_begin_swapchain_pass(cmd, sc, load_op, clear)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_end_swapchain_pass(
  _self,
  cmd,
) {
  backend_command_buffer_end_swapchain_pass(cmd)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_bind_pipeline(
  _self,
  cmd,
  pipe,
) {
  backend_command_buffer_bind_pipeline(cmd, pipe)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_bind_vertex(
  _self,
  cmd,
  slot,
  buf,
  offset,
) {
  backend_command_buffer_bind_vertex(cmd, slot, buf, offset)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_bind_index(
  _self,
  cmd,
  buf,
  index_type,
  offset,
) {
  backend_command_buffer_bind_index(cmd, buf, index_type, offset)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_bind_uniform(
  _self,
  cmd,
  pipe,
  slot,
  buf,
  offset,
  size,
) {
  backend_command_buffer_bind_uniform(cmd, pipe, slot, buf, offset, size)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_bind_texture(
  _self,
  cmd,
  pipe,
  slot,
  tex,
  sampler,
) {
  backend_command_buffer_bind_texture(cmd, pipe, slot, tex, sampler)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_bind_storage(
  _self,
  cmd,
  pipe,
  slot,
  buf,
  offset,
  size,
) {
  backend_command_buffer_bind_storage(cmd, pipe, slot, buf, offset, size)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_bind_storage_image(
  _self,
  cmd,
  pipe,
  slot,
  tex,
) {
  backend_command_buffer_bind_storage_image(cmd, pipe, slot, tex)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_bind_bindless_heap(
  _self,
  cmd,
  pipe,
  heap,
  set_index,
) {
  backend_command_buffer_bind_bindless_heap(cmd, pipe, heap, set_index)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_push_constants_bytes(
  _self,
  cmd,
  pipe,
  data,
  offset,
) {
  backend_command_buffer_push_constants_bytes(cmd, pipe, data, offset)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_push_constants_floats(
  _self,
  cmd,
  pipe,
  data,
  offset,
) {
  backend_command_buffer_push_constants_floats(cmd, pipe, data, offset)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_push_constants_mat4(
  _self,
  cmd,
  pipe,
  value,
  offset,
) {
  backend_command_buffer_push_constants_mat4(cmd, pipe, value, offset)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_draw(
  _self,
  cmd,
  verts,
  inst,
) {
  backend_command_buffer_draw(cmd, verts, inst)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_draw_instanced(
  _self,
  cmd,
  verts,
  inst,
  first_v,
  first_i,
) {
  backend_command_buffer_draw_instanced(cmd, verts, inst, first_v, first_i)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_draw_indexed(
  _self,
  cmd,
  indices,
  inst,
) {
  backend_command_buffer_draw_indexed(cmd, indices, inst)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_draw_indexed_full(
  _self,
  cmd,
  indices,
  inst,
  first_idx,
  vtx_off,
  first_inst,
) {
  backend_command_buffer_draw_indexed_full(
    cmd, indices, inst, first_idx, vtx_off, first_inst,
  )
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_draw_indirect(
  _self,
  cmd,
  buf,
  off,
  cnt,
  stride,
) {
  backend_command_buffer_draw_indirect(cmd, buf, off, cnt, stride)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_draw_indexed_indirect(
  _self,
  cmd,
  buf,
  off,
  cnt,
  stride,
) {
  backend_command_buffer_draw_indexed_indirect(cmd, buf, off, cnt, stride)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_draw_indirect_count(
  _self,
  cmd,
  buf,
  cnt_buf,
  off,
  cnt_off,
  max,
  stride,
) {
  backend_command_buffer_draw_indirect_count(
    cmd, buf, cnt_buf, off, cnt_off, stride, max,
  )
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_draw_indexed_indirect_count(
  _self,
  cmd,
  buf,
  cnt_buf,
  off,
  cnt_off,
  max,
  stride,
) {
  backend_command_buffer_draw_indexed_indirect_count(
    cmd, buf, cnt_buf, off, cnt_off, stride, max,
  )
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_dispatch(
  _self,
  cmd,
  x,
  y,
  z,
) {
  backend_compute_pass_dispatch(cmd, x, y, z)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_dispatch_indirect(
  _self,
  cmd,
  buf,
  offset,
) {
  backend_compute_pass_dispatch_indirect(cmd, buf, offset)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_blit_texture(
  _self,
  cmd,
  src,
  dst,
  filter,
) {
  backend_command_buffer_blit_texture(cmd, src, dst, filter)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_blit_to_swapchain(
  _self,
  cmd,
  src,
  sc,
) {
  backend_command_buffer_blit_to_swapchain(cmd, src, sc)
}
