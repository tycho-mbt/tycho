// Browser WebGPU RHI driver (`WgpuJsDriver`) implementing `@driver.RhiDriver`.

///|
pub impl @driver.RhiDriver for WgpuJsDriver with kind(_self) {
  @types.BackendKind::WebGpu
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with name(_self) {
  "wgpu-js"
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with last_error(self) {
  self.last_error_impl()
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with set_error(self, msg) {
  self.fail(msg)
}

// ---- Device ----

///|
pub impl @driver.RhiDriver for WgpuJsDriver with device_new_desc(self, desc) {
  self.create_device_impl(desc)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with device_destroy(self, id) {
  match self.devices.remove(id) {
    Some(d) => d.device.destroy()
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with device_capabilities(self, id) {
  self.device_capabilities_impl(id)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with device_validation_errors(
  self,
  id,
) {
  match self.devices.get(id) {
    Some(d) => d.device.validation_errors()
    None => (0 : Int32)
  }
}

// ---- Swapchain ----

///|
pub impl @driver.RhiDriver for WgpuJsDriver with device_create_swapchain_desc(
  self,
  dev,
  desc,
) {
  self.create_swapchain_impl(dev, desc)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with swapchain_destroy(self, id) {
  match self.swaps.remove(id) {
    Some(s) => s.surface.destroy()
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with swapchain_width(self, id) {
  match self.swaps.get(id) {
    Some(s) => s.surface.width()
    None => (0 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with swapchain_height(self, id) {
  match self.swaps.get(id) {
    Some(s) => s.surface.height()
    None => (0 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with swapchain_color_format(
  self,
  id,
) {
  match self.swaps.get(id) {
    Some(s) => @wgpu_common.from_wgpu_format(s.surface.format())
    None => @types.TextureFormat::RGBA8
  }
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with swapchain_depth_format(
  _self,
  _id,
) {
  @types.TextureFormat::Depth32F
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with swapchain_has_depth(_self, _id) {
  false
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with swapchain_begin_frame(
  self,
  sc,
) {
  @driver.RhiDriver::swapchain_begin_frame_commands(self, sc)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with swapchain_begin_frame_commands(
  self,
  sc,
) {
  match self.swaps.get(sc) {
    Some(s) => self.begin_encoder_impl(s.dev, Some(s))
    None => {
      self.fail("begin_frame: unknown swapchain id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with swapchain_end_frame(
  self,
  _sc,
  cmd,
) {
  self.finish_and_submit_impl(cmd)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with swapchain_present_texture(
  _self,
  _sc,
  _tex,
) {
  // Browser canvas presents automatically when the frame commands submit.
  (0 : Int32)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with swapchain_create_pipeline_desc(
  self,
  sc,
  desc,
) {
  match self.swaps.get(sc) {
    Some(s) => {
      // Find the device id owning this swapchain or create directly through s.dev.
      let fallback = @wgpu_common.from_wgpu_format(s.surface.format())
      let targets = desc.color_target_states()
      if targets.length() != 1 {
        self.fail(
          "swapchain create_pipeline_desc: exactly one colour target is supported for now",
        )
        return (0 : UInt64)
      }
      let target = targets[0]
      let color_fmt = match target.format {
        Some(f) => f
        None => fallback
      }
      let vert_wgsl = match
        @wgpu_common.validate_wgsl_words(desc.vert, "vertex") {
        Ok(text) => text
        Err(msg) => {
          self.fail("swapchain create_pipeline_desc: \{msg}")
          return (0 : UInt64)
        }
      }
      let frag_wgsl = match
        @wgpu_common.validate_wgsl_words(desc.frag, "fragment") {
        Ok(text) => text
        Err(msg) => {
          self.fail("swapchain create_pipeline_desc: \{msg}")
          return (0 : UInt64)
        }
      }
      let vs = match s.dev.device.create_shader_module(vert_wgsl) {
        Some(m) => m
        None => {
          let _ = self.take_device_error(
            s.dev,
            "swapchain create_pipeline_desc: vertex shader creation failed",
          )
          return (0 : UInt64)
        }
      }
      let fs = match s.dev.device.create_shader_module(frag_wgsl) {
        Some(m) => m
        None => {
          let _ = self.take_device_error(
            s.dev,
            "swapchain create_pipeline_desc: fragment shader creation failed",
          )
          return (0 : UInt64)
        }
      }
      let ds : @wgpu_types.DepthStencilState? = match desc.depth_stencil {
        Some(st) => Some(@wgpu_common.to_wgpu_depth_stencil(st))
        None => None
      }
      match
        s.dev.device.create_render_pipeline(
          vs,
          Some(fs),
          vs_entry=desc.vert_entry,
          fs_entry=desc.frag_entry,
          color_format=@wgpu_common.to_wgpu_format(color_fmt),
          topology=@wgpu_common.to_wgpu_topology(desc.raster.topology),
          cull_mode=@wgpu_common.to_wgpu_cull_mode(desc.raster.cull_mode),
          front_face=@wgpu_common.to_wgpu_front_face(desc.raster.front_face),
          samples=@wgpu_common.to_wgpu_samples(desc.raster.samples),
          vertex_layouts=@wgpu_common.to_wgpu_vertex_layouts(desc),
          blend=@wgpu_common.to_wgpu_blend_state(target),
          depth_stencil=ds,
        ) {
        Some(pipe) =>
          self.pipelines.insert(
            {
              render: Some(pipe),
              compute: None,
              plan: @wgpu_common.plan_pipeline_bindings(desc),
            },
          )
        None => {
          let _ = self.take_device_error(
            s.dev,
            "swapchain create_pipeline_desc: pipeline creation failed",
          )
          (0 : UInt64)
        }
      }
    }
    None => {
      self.fail("swapchain create_pipeline_desc: unknown swapchain id")
      (0 : UInt64)
    }
  }
}

// ---- Buffers ----

///|
pub impl @driver.RhiDriver for WgpuJsDriver with device_create_buffer_usage(
  self,
  dev,
  size,
  usage,
  _loc,
) {
  self.create_buffer_impl(dev, size.to_int(), usage)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with buffer_destroy(self, id) {
  match self.buffers.remove(id) {
    Some(b) => b.buffer.destroy()
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with buffer_size(self, id) {
  match self.buffers.get(id) {
    Some(b) => b.buffer.size()
    None => (-1 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with buffer_upload_bytes(
  self,
  id,
  data,
  offset,
  count,
) {
  let len = if count < 0 { data.length() } else { count.to_int() }
  match self.buffers.get(id) {
    Some(b) => {
      let rc = b.buffer.write_bytes(data, offset.to_int(), len)
      if rc != 0 {
        self.fail(
          "buffer_upload_bytes failed with code \{rc} (offset=\{offset}, len=\{len})",
        )
      }
      rc
    }
    None => {
      self.fail("buffer_upload_bytes: unknown buffer id")
      (-1 : Int32)
    }
  }
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with buffer_upload_floats(
  self,
  id,
  data,
  offset,
  count,
) {
  let len = if count < 0 { data.length() } else { count.to_int() }
  match self.buffers.get(id) {
    Some(b) => {
      let rc = b.buffer.write_floats(data, offset.to_int(), len)
      if rc != 0 {
        self.fail(
          "buffer_upload_floats failed with code \{rc} (offset=\{offset}, len=\{len})",
        )
      }
      rc
    }
    None => {
      self.fail("buffer_upload_floats: unknown buffer id")
      (-1 : Int32)
    }
  }
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with buffer_upload_uint32(
  self,
  id,
  data,
  offset,
  count,
) {
  let len = if count < 0 { data.length() } else { count.to_int() }
  match self.buffers.get(id) {
    Some(b) => {
      let rc = b.buffer.write_uint32(data, offset.to_int(), len)
      if rc != 0 {
        self.fail(
          "buffer_upload_uint32 failed with code \{rc} (offset=\{offset}, len=\{len})",
        )
      }
      rc
    }
    None => {
      self.fail("buffer_upload_uint32: unknown buffer id")
      (-1 : Int32)
    }
  }
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with buffer_upload_uint16(
  self,
  id,
  data,
  offset,
  count,
) {
  let len = if count < 0 { data.length() } else { count.to_int() }
  match self.buffers.get(id) {
    Some(b) => {
      let rc = b.buffer.write_uint16(data, offset.to_int(), len)
      if rc != 0 {
        self.fail(
          "buffer_upload_uint16 failed with code \{rc} (offset=\{offset}, len=\{len})",
        )
      }
      rc
    }
    None => {
      self.fail("buffer_upload_uint16: unknown buffer id")
      (-1 : Int32)
    }
  }
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with buffer_upload_mat4(
  self,
  id,
  value,
  offset,
) {
  let cols = value.to_cols_array()
  @driver.RhiDriver::buffer_upload_floats(self, id, cols, offset, 16)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with buffer_download(self, id, out) {
  match self.buffers.get(id) {
    Some(b) => {
      if out.length() > 0 {
        out[0] = b.buffer.read_shadow()
      }
      (0 : Int32)
    }
    None => {
      self.fail("buffer_download: unknown buffer id \{id}")
      (-1 : Int32)
    }
  }
}

// ---- Textures & Samplers ----

///|
pub impl @driver.RhiDriver for WgpuJsDriver with device_create_texture_desc(
  self,
  dev,
  desc,
  data,
) {
  self.create_texture_impl(dev, desc, data)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with device_create_texture_mipmapped(
  self,
  dev,
  w,
  h,
  fmt,
  pixels,
) {
  self.create_texture_impl(
    dev,
    @types.TextureDesc::new(w, h, fmt, mip_levels=0),
    pixels,
  )
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with device_create_texture_array(
  self,
  dev,
  w,
  h,
  layers,
  fmt,
  pixels,
) {
  self.create_texture_impl(
    dev,
    @types.TextureDesc::new(
      w,
      h,
      fmt,
      dimension=@types.TextureDimension::D2Array(layers),
    ),
    pixels,
  )
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with texture_destroy(self, id) {
  match self.textures.remove(id) {
    Some(t) => t.tex.destroy()
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with texture_width(self, id) {
  match self.textures.get(id) {
    Some(t) => t.tex.width()
    None => (-1 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with texture_height(self, id) {
  match self.textures.get(id) {
    Some(t) => t.tex.height()
    None => (-1 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with texture_layers(self, id) {
  match self.textures.get(id) {
    Some(t) => t.tex.layers()
    None => (-1 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with texture_mip_levels(self, id) {
  match self.textures.get(id) {
    Some(t) => t.tex.mip_levels()
    None => (-1 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with texture_format(self, id) {
  match self.textures.get(id) {
    Some(t) => @wgpu_common.from_wgpu_format(t.tex.format())
    None => @types.TextureFormat::RGBA8
  }
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with texture_upload_subregion(
  self,
  id,
  x,
  y,
  w,
  h,
  pixels,
  layer,
  mip,
) {
  match self.textures.get(id) {
    Some(t) => {
      let rc = t.tex.write_subregion(
        x.to_int(),
        y.to_int(),
        w.to_int(),
        h.to_int(),
        layer.to_int(),
        mip.to_int(),
        pixels,
      )
      if rc != 0 {
        let _ = self.take_device_error(
          t.dev,
          "texture_upload_subregion failed with code \{rc}",
        )
      }
      rc
    }
    None => {
      self.fail("texture_upload_subregion: unknown texture id")
      (-1 : Int32)
    }
  }
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with texture_readback(
  self,
  id,
  out,
) {
  self.readback_texture_mip_impl(id, 0, out)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with texture_readback_mip(
  self,
  id,
  level,
  out,
) {
  self.readback_texture_mip_impl(id, level, out)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with device_create_sampler_desc(
  self,
  dev,
  desc,
) {
  self.create_sampler_impl(dev, desc)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with sampler_destroy(self, id) {
  match self.samplers.remove(id) {
    Some(s) => s.sampler.destroy()
    None => ()
  }
}

// ---- Pipelines ----

///|
pub impl @driver.RhiDriver for WgpuJsDriver with device_create_graphics_pipeline(
  self,
  dev,
  desc,
) {
  self.create_graphics_pipeline_impl(dev, desc, None)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with device_create_compute_pipeline(
  self,
  dev,
  words,
  _u,
  _s,
  _si,
  _a,
  _pc,
) {
  self.create_compute_pipeline_impl(dev, words)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with device_create_compute_pipeline_auto(
  self,
  dev,
  words,
) {
  self.create_compute_pipeline_impl(dev, words)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with pipeline_destroy(self, id) {
  let _ = self.pipelines.remove(id)
}

// ---- Commands ----

///|
pub impl @driver.RhiDriver for WgpuJsDriver with device_begin_commands(
  self,
  dev,
) {
  match self.devices.get(dev) {
    Some(d) => self.begin_encoder_impl(d, None)
    None => {
      self.fail("begin_commands: unknown WebGPU-js device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with device_end_commands(
  self,
  _dev,
  cmd,
) {
  let rc = self.finish_and_submit_impl(cmd)
  if rc == 0 { (0 : Int32) } else { (-1 : Int32) }
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with device_submit_commands(
  self,
  _dev,
  cmd,
  _fence,
) {
  self.finish_and_submit_impl(cmd)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_begin_render_pass(
  self,
  cmd,
  targets,
  depth,
) {
  self.begin_render_pass_impl(cmd, targets, depth)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_end_render_pass(
  self,
  cmd,
) {
  self.end_render_pass_impl(cmd)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_begin_swapchain_pass(
  self,
  cmd,
  _sc,
  load_op,
  clear,
) {
  self.begin_swapchain_pass_impl(cmd, load_op, clear)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_end_swapchain_pass(
  self,
  cmd,
) {
  self.end_render_pass_impl(cmd)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_bind_pipeline(
  self,
  cmd,
  pipe,
) {
  self.bind_pipeline_impl(cmd, pipe)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_bind_vertex(
  self,
  cmd,
  slot,
  buf,
  offset,
) {
  match (self.cmds.get(cmd), self.buffers.get(buf)) {
    (Some(c), Some(b)) =>
      match c.rpass {
        Some(pass) =>
          pass.set_vertex_buffer(
            slot_nonneg(slot),
            b.buffer,
            offset=offset.to_int(),
          )
        None => self.fail_log("bind_vertex: no active render pass")
      }
    _ => self.fail_log("bind_vertex: unknown command or buffer id")
  }
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_bind_index(
  self,
  cmd,
  buf,
  kind,
  offset,
) {
  match (self.cmds.get(cmd), self.buffers.get(buf)) {
    (Some(c), Some(b)) =>
      match c.rpass {
        Some(pass) => {
          pass.set_index_buffer(
            b.buffer,
            @wgpu_common.to_wgpu_index_format(kind),
            offset=offset.to_int(),
          )
          c.indexed = true
        }
        None => self.fail_log("bind_index: no active render pass")
      }
    _ => self.fail_log("bind_index: unknown command or buffer id")
  }
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_bind_uniform(
  self,
  cmd,
  pipe,
  slot,
  buf,
  offset,
  size,
) {
  self.bind_uniform_impl(cmd, pipe, slot, buf, offset, size)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_bind_texture(
  self,
  cmd,
  pipe,
  slot,
  tex,
  sampler,
) {
  self.bind_texture_impl(cmd, pipe, slot, tex, sampler)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_bind_storage(
  self,
  cmd,
  pipe,
  slot,
  buf,
  offset,
  size,
) {
  self.bind_storage_impl(cmd, pipe, slot, buf, offset, size)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_bind_storage_image(
  self,
  cmd,
  _pipe,
  slot,
  tex,
) {
  self.bind_storage_image_impl(cmd, slot, tex)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_bind_bindless_heap(
  self,
  _cmd,
  _pipe,
  _heap,
  _set,
) {
  self.fail(
    "bind_bindless_heap: WebGPU has no bindless descriptors; a fixed-size texture array in WGSL is required",
  )
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_set_viewport(
  self,
  cmd,
  x,
  y,
  w,
  h,
) {
  match self.cmds.get(cmd) {
    Some(c) =>
      match c.rpass {
        Some(pass) =>
          pass.set_viewport(
            x.to_double(),
            y.to_double(),
            w.to_double(),
            h.to_double(),
          )
        None => ()
      }
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_set_scissor(
  self,
  cmd,
  x,
  y,
  w,
  h,
) {
  match self.cmds.get(cmd) {
    Some(c) =>
      match c.rpass {
        Some(pass) =>
          if w > 0 && h > 0 {
            let cx = if x < 0 { 0 } else { x.to_int() }
            let cy = if y < 0 { 0 } else { y.to_int() }
            pass.set_scissor_rect(cx, cy, w.to_int(), h.to_int())
          }
        None => ()
      }
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_set_stencil_reference(
  self,
  cmd,
  reference,
) {
  match self.cmds.get(cmd) {
    Some(c) =>
      match c.rpass {
        Some(pass) => pass.set_stencil_reference(reference.to_int())
        None => ()
      }
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_push_constants_bytes(
  self,
  cmd,
  pipe,
  data,
  offset,
) {
  self.push_constants_bytes_impl(cmd, pipe, data, offset)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_push_constants_floats(
  self,
  cmd,
  pipe,
  data,
  offset,
) {
  self.push_constants_floats_impl(cmd, pipe, data, offset)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_push_constants_mat4(
  self,
  cmd,
  pipe,
  value,
  offset,
) {
  self.push_constants_floats_impl(cmd, pipe, value.to_cols_array(), offset)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_draw(
  self,
  cmd,
  vertices,
  instances,
) {
  self.draw_impl(cmd, vertices, instances, false, 0, 0, 0)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_draw_instanced(
  self,
  cmd,
  vertices,
  instances,
  first_vertex,
  first_instance,
) {
  self.draw_impl(
    cmd,
    vertices,
    instances,
    false,
    first_vertex,
    0,
    first_instance,
  )
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_draw_indexed(
  self,
  cmd,
  indices,
  instances,
) {
  self.draw_impl(cmd, indices, instances, true, 0, 0, 0)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_draw_indexed_full(
  self,
  cmd,
  indices,
  instances,
  first_index,
  base_vertex,
  first_instance,
) {
  self.draw_impl(
    cmd,
    indices,
    instances,
    true,
    first_index,
    base_vertex,
    first_instance,
  )
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_draw_indirect(
  self,
  cmd,
  buf,
  _draw_count,
  offset,
  _stride,
) {
  self.draw_indirect_impl(cmd, buf, offset, false)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_draw_indexed_indirect(
  self,
  cmd,
  buf,
  _draw_count,
  offset,
  _stride,
) {
  self.draw_indirect_impl(cmd, buf, offset, true)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_draw_indirect_count(
  self,
  _cmd,
  _buf,
  _count,
  _max,
  _offset,
  _count_offset,
  _stride,
) {
  self.fail(
    "draw_indirect_count: WebGPU has no indirect count draw; compact the draw list in a compute pass first",
  )
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_draw_indexed_indirect_count(
  self,
  _cmd,
  _buf,
  _count,
  _max,
  _offset,
  _count_offset,
  _stride,
) {
  self.fail(
    "draw_indexed_indirect_count: WebGPU has no indirect count draw; compact the draw list in a compute pass first",
  )
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_dispatch(
  self,
  cmd,
  x,
  y,
  z,
) {
  self.dispatch_impl(cmd, x, y, z, (0 : UInt64), 0)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_dispatch_indirect(
  self,
  cmd,
  buf,
  offset,
) {
  self.dispatch_impl(cmd, 0, 0, 0, buf, offset)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_copy_buffer(
  self,
  cmd,
  src,
  dst,
  size,
) {
  match (self.cmds.get(cmd), self.buffers.get(src), self.buffers.get(dst)) {
    (Some(c), Some(s), Some(d)) =>
      if !c.encoder.copy_buffer_to_buffer(s.buffer, d.buffer, size.to_int()) {
        let msg = self.take_device_error(c.dev, "copy_buffer failed")
        self.fail_log(msg)
      }
    _ => self.fail_log("copy_buffer: unknown command or buffer id")
  }
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_blit_texture(
  self,
  cmd,
  src,
  dst,
  filter,
) {
  self.blit_resample_impl(cmd, src, dst, filter)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_blit_to_swapchain(
  self,
  cmd,
  src,
  _sc,
) {
  self.blit_resample_impl(cmd, src, (0 : UInt64), @types.Filter::Linear)
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_transition_for_sampling(
  _self,
  _cmd,
  _tex,
) {
  // WebGPU tracks resource transitions automatically.
  ()
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_transition_for_compute(
  _self,
  _cmd,
  _tex,
) {
  // WebGPU tracks resource transitions automatically.
  ()
}

///|
pub impl @driver.RhiDriver for WgpuJsDriver with command_buffer_barrier(
  _self,
  _cmd,
) {
  // WebGPU synchronizes passes automatically.
  ()
}
