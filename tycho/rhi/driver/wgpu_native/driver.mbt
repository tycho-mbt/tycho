// `@driver.RhiDriver` implementation for `WgpuNativeDriver`.

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with kind(_self) {
  @types.BackendKind::WebGpu
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with name(_self) {
  "wgpu-native"
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with last_error(self) {
  self.err
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with set_error(self, msg) {
  self.err = msg
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with device_new_desc(self, desc) {
  self.create_device(desc)
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with device_destroy(self, id) {
  match self.devices.remove(id) {
    Some(state) => {
      let _ = state.device.wait_idle()
      state.device.destroy()
    }
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with device_capabilities(
  self,
  id,
) {
  match self.devices.get(id) {
    Some(state) => state.caps
    None => @driver.empty_capabilities()
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with device_wait_idle(self, id) {
  match self.devices.get(id) {
    Some(state) => {
      let _ = state.device.wait_idle()
    }
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with device_validation_errors(
  self,
  id,
) {
  match self.devices.get(id) {
    Some(state) => {
      let count = state.device.validation_errors()
      if count > 0 {
        self.fail(@wgpu.last_error())
      }
      count
    }
    None => (0 : Int32)
  }
}

// ---- Swapchain ----

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with device_create_swapchain_desc(
  self,
  dev_id,
  desc,
) {
  match self.devices.get(dev_id) {
    Some(dev) => self.create_swapchain_impl(dev, desc)
    None => {
      self.fail("create_swapchain_desc: unknown WebGPU device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with swapchain_destroy(self, id) {
  self.destroy_swapchain_impl(id)
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with swapchain_width(self, id) {
  match self.swaps.get(id) {
    Some(sc) => sc.width
    None => (0 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with swapchain_height(self, id) {
  match self.swaps.get(id) {
    Some(sc) => sc.height
    None => (0 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with swapchain_framebuffer_size(
  self,
  id,
) {
  match self.swaps.get(id) {
    Some(sc) =>
      if sc.window != (0 : UInt64) {
        @win.framebuffer_size(sc.window)
      } else {
        (sc.width, sc.height)
      }
    None => ((0 : Int32), (0 : Int32))
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with swapchain_color_format(
  self,
  id,
) {
  match self.swaps.get(id) {
    Some(sc) => sc.format
    None => @types.TextureFormat::RGBA8
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with swapchain_depth_format(
  self,
  id,
) {
  match self.swaps.get(id) {
    Some(sc) =>
      match sc.depth_format {
        Some(f) => f
        None => @types.TextureFormat::Depth32F
      }
    None => @types.TextureFormat::Depth32F
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with swapchain_has_depth(
  self,
  id,
) {
  match self.swaps.get(id) {
    Some(sc) => sc.depth_format is Some(_)
    None => false
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with swapchain_content_scale(
  self,
  id,
) {
  match self.swaps.get(id) {
    Some(sc) =>
      if sc.window != (0 : UInt64) {
        @win.content_scale(sc.window)
      } else {
        1.0
      }
    None => 1.0
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with swapchain_should_close(
  self,
  id,
) {
  match self.swaps.get(id) {
    Some(sc) =>
      if sc.window != (0 : UInt64) {
        @win.should_close(sc.window) != 0
      } else {
        false
      }
    None => true
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with swapchain_is_fullscreen(
  self,
  id,
) {
  match self.swaps.get(id) {
    Some(sc) =>
      if sc.window != (0 : UInt64) {
        @win.is_fullscreen(sc.window)
      } else {
        false
      }
    None => false
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with swapchain_set_fullscreen(
  self,
  id,
  on,
) {
  match self.swaps.get(id) {
    Some(sc) => if sc.window != (0 : UInt64) { @win.set_fullscreen(sc.window, on) }
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with swapchain_set_title(
  self,
  id,
  title,
) {
  match self.swaps.get(id) {
    Some(sc) => if sc.window != (0 : UInt64) { @win.set_title(sc.window, title) }
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with swapchain_poll_events(
  self,
  id,
) {
  match self.swaps.get(id) {
    Some(sc) =>
      if sc.window != (0 : UInt64) {
        poll_win_events(sc.window)
      } else {
        []
      }
    None => []
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with swapchain_mouse_pos(
  self,
  id,
) {
  match self.swaps.get(id) {
    Some(sc) =>
      if sc.window != (0 : UInt64) {
        @win.mouse_pos(sc.window)
      } else {
        (0.0, 0.0)
      }
    None => (0.0, 0.0)
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with swapchain_is_mouse_down(
  self,
  id,
  btn,
) {
  match self.swaps.get(id) {
    Some(sc) =>
      if sc.window != (0 : UInt64) {
        @win.is_mouse_down(sc.window, @win.MouseButton::from_index(btn.index()))
      } else {
        false
      }
    None => false
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with swapchain_set_cursor_mode(
  self,
  id,
  mode,
) {
  match self.swaps.get(id) {
    Some(sc) =>
      if sc.window != (0 : UInt64) {
        let wm = match mode {
          @tycho_plat.CursorMode::Normal => @win.CursorMode::Normal
          @tycho_plat.CursorMode::Hidden => @win.CursorMode::Hidden
          @tycho_plat.CursorMode::Locked => @win.CursorMode::Locked
        }
        @win.set_cursor_mode(sc.window, wm)
      }
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with swapchain_set_cursor_shape(
  self,
  id,
  shape,
) {
  match self.swaps.get(id) {
    Some(sc) =>
      if sc.window != (0 : UInt64) {
        let ws = match shape {
          @tycho_plat.CursorShape::Default => @win.CursorShape::Default
          @tycho_plat.CursorShape::Pointer => @win.CursorShape::Pointer
          @tycho_plat.CursorShape::IBeam => @win.CursorShape::IBeam
          @tycho_plat.CursorShape::Crosshair => @win.CursorShape::Crosshair
          @tycho_plat.CursorShape::HResize => @win.CursorShape::HResize
          @tycho_plat.CursorShape::VResize => @win.CursorShape::VResize
        }
        @win.set_cursor_shape(sc.window, ws)
      }
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with swapchain_clipboard_text(
  self,
  id,
) {
  match self.swaps.get(id) {
    Some(sc) =>
      if sc.window != (0 : UInt64) {
        @win.clipboard_text(sc.window)
      } else {
        ""
      }
    None => ""
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with swapchain_set_clipboard_text(
  self,
  id,
  text,
) {
  match self.swaps.get(id) {
    Some(sc) =>
      if sc.window != (0 : UInt64) {
        @win.set_clipboard_text(sc.window, text)
      }
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with swapchain_window(self, id) {
  match self.swaps.get(id) {
    Some(sc) => sc.window
    None => (0 : UInt64)
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with swapchain_sync_size(
  self,
  id,
) {
  match self.swaps.get(id) {
    Some(sc) => self.sync_size_impl(sc)
    None => (0 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with swapchain_begin_frame(
  self,
  id,
) {
  match self.swaps.get(id) {
    Some(sc) => self.begin_frame_impl(sc)
    None => {
      self.fail("begin_frame: unknown WebGPU swapchain id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with swapchain_begin_frame_commands(
  self,
  id,
) {
  match self.swaps.get(id) {
    Some(sc) => self.begin_frame_commands_impl(sc)
    None => {
      self.fail("begin_frame_commands: unknown WebGPU swapchain id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with swapchain_end_frame(
  self,
  sc_id,
  cmd_id,
) {
  match self.swaps.get(sc_id) {
    Some(sc) => self.end_frame_impl(sc, cmd_id)
    None => {
      self.fail("end_frame: unknown WebGPU swapchain id")
      (-1 : Int32)
    }
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with swapchain_readback(
  self,
  id,
) {
  match self.swaps.get(id) {
    Some(sc) =>
      match sc.pixels {
        Some(px) => px
        None => FixedArray::make(0, (0 : Byte))
      }
    None => FixedArray::make(0, (0 : Byte))
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with swapchain_create_pipeline_desc(
  self,
  sc_id,
  desc,
) {
  match self.swaps.get(sc_id) {
    Some(sc) => self.create_pipeline_impl(sc.device, desc, sc.format)
    None => {
      self.fail("swapchain create_pipeline_desc: unknown WebGPU swapchain id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with swapchain_time(_self) {
  @win.time()
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with swapchain_wait_events(
  _self,
  timeout_ms,
) {
  @win.wait_events(timeout_ms)
}

// ---- Buffers ----

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with device_create_buffer_usage(
  self,
  dev_id,
  size,
  usage,
  _loc,
) {
  match self.devices.get(dev_id) {
    Some(dev) => self.create_buffer_impl(dev, size, usage)
    None => {
      self.fail("create_buffer_usage: unknown WebGPU device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with buffer_destroy(self, id) {
  match self.buffers.remove(id) {
    Some(b) => b.buffer.destroy()
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with buffer_size(self, id) {
  match self.buffers.get(id) {
    Some(b) => b.size
    None => (0 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with buffer_upload_bytes(
  self,
  id,
  data,
  offset,
  count,
) {
  match self.buffers.get(id) {
    Some(b) => self.upload_bytes_impl(b, data, offset, count)
    None => {
      self.fail("buffer_upload_bytes: unknown WebGPU buffer id")
      (-1 : Int32)
    }
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with buffer_upload_floats(
  self,
  id,
  data,
  offset,
  count,
) {
  match self.buffers.get(id) {
    Some(b) => self.upload_floats_impl(b, data, offset, count)
    None => {
      self.fail("buffer_upload_floats: unknown WebGPU buffer id")
      (-1 : Int32)
    }
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with buffer_upload_uint32(
  self,
  id,
  data,
  offset,
  count,
) {
  let n = if count < 0 { data.length() } else { count }
  match self.buffers.get(id) {
    Some(b) =>
      self.upload_bytes_impl(
        b,
        @wgpu_common.pack_uint32(data, n),
        offset,
        n * 4,
      )
    None => {
      self.fail("buffer_upload_uint32: unknown WebGPU buffer id")
      (-1 : Int32)
    }
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with buffer_upload_uint16(
  self,
  id,
  data,
  offset,
  count,
) {
  let n = if count < 0 { data.length() } else { count }
  match self.buffers.get(id) {
    Some(b) =>
      self.upload_bytes_impl(
        b,
        @wgpu_common.pack_uint16(data, n),
        offset,
        n * 2,
      )
    None => {
      self.fail("buffer_upload_uint16: unknown WebGPU buffer id")
      (-1 : Int32)
    }
  }
}

// ---- Textures & Samplers ----

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with device_create_texture_desc(
  self,
  dev_id,
  desc,
  data,
) {
  match self.devices.get(dev_id) {
    Some(dev) => self.create_texture_impl(dev, desc, data)
    None => {
      self.fail("create_texture_desc: unknown WebGPU device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with texture_destroy(self, id) {
  match self.textures.remove(id) {
    Some(t) => t.tex.destroy()
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with texture_width(self, id) {
  match self.textures.get(id) {
    Some(t) => t.width
    None => (0 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with texture_height(self, id) {
  match self.textures.get(id) {
    Some(t) => t.height
    None => (0 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with texture_format(self, id) {
  match self.textures.get(id) {
    Some(t) => t.format
    None => @types.TextureFormat::RGBA8
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with texture_readback(
  self,
  id,
  out,
) {
  match self.textures.get(id) {
    Some(t) =>
      match self.readback_texture_impl(t) {
        Some(px) => {
          if out.length() > 0 {
            out[0] = px
          }
          (0 : Int32)
        }
        None => (-1 : Int32)
      }
    None => {
      self.fail("texture_readback: unknown WebGPU texture id")
      (-1 : Int32)
    }
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with device_create_sampler_desc(
  self,
  dev_id,
  desc,
) {
  match self.devices.get(dev_id) {
    Some(dev) => self.create_sampler_impl(dev, desc)
    None => {
      self.fail("create_sampler_desc: unknown WebGPU device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with sampler_destroy(self, id) {
  match self.samplers.remove(id) {
    Some(s) => s.sampler.destroy()
    None => ()
  }
}

// ---- Pipelines ----

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with device_create_graphics_pipeline(
  self,
  dev_id,
  desc,
) {
  match self.devices.get(dev_id) {
    Some(dev) =>
      self.create_pipeline_impl(dev, desc, @types.TextureFormat::RGBA8)
    None => {
      self.fail("create_graphics_pipeline: unknown WebGPU device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with pipeline_destroy(self, id) {
  match self.pipelines.remove(id) {
    Some(p) => p.pipe.destroy()
    None => ()
  }
}

// ---- Commands ----

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with device_begin_commands(
  self,
  dev_id,
) {
  match self.devices.get(dev_id) {
    Some(dev) => self.begin_commands_impl(dev)
    None => {
      self.fail("begin_commands: unknown WebGPU device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with device_end_commands(
  self,
  _dev_id,
  cmd_id,
) {
  match self.cmds.remove(cmd_id) {
    Some(c) => self.finish_commands_impl(c)
    None => {
      self.fail("end_commands: unknown WebGPU command id")
      (-1 : Int32)
    }
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with command_buffer_first_error(
  self,
  cmd_id,
) {
  match self.cmds.get(cmd_id) {
    Some(c) => c.error
    None => None
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with command_buffer_begin_render_pass(
  self,
  cmd_id,
  colors,
  depth,
) {
  let c = match self.cmds.get(cmd_id) {
    Some(c) => c
    None => {
      self.fail("begin_render_pass: unknown WebGPU command id")
      return (-1 : Int32)
    }
  }
  if colors.length() != 1 {
    self.fail("the WebGPU backend binds exactly one colour target so far")
    return (-1 : Int32)
  }
  let color = colors[0]
  let target = match self.textures.get(color.texture) {
    Some(t) => t.tex
    None => {
      self.fail("begin_render_pass: unknown WebGPU colour texture")
      return (-1 : Int32)
    }
  }
  let resolve : @wgpu.Texture? = match color.resolve_texture {
    Some(id) =>
      match self.textures.get(id) {
        Some(t) => Some(t.tex)
        None => None
      }
    None => None
  }
  let depth_att : (@wgpu.Texture, @types.LoadOp, Float)? = if depth.texture ==
    (0 : UInt64) {
    None
  } else {
    match self.textures.get(depth.texture) {
      Some(t) => Some((t.tex, depth.load_op, depth.clear_depth))
      None => None
    }
  }
  if self.begin_pass_on(
    c,
    target,
    color.load_op,
    color.clear_color,
    depth_att,
    resolve,
  ) {
    (0 : Int32)
  } else {
    (-1 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with command_buffer_end_render_pass(
  self,
  cmd_id,
) {
  match self.cmds.get(cmd_id) {
    Some(c) => end_pass_impl(c)
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with command_buffer_begin_swapchain_pass(
  self,
  cmd_id,
  sc_id,
  load_op,
  clear_color,
) {
  match (self.cmds.get(cmd_id), self.swaps.get(sc_id)) {
    (Some(c), Some(sc)) => {
      let target = match c.target {
        Some(t) => t
        None => {
          cmd_record_error(c, "no WebGPU back buffer acquired for this frame")
          return
        }
      }
      let (ok, depth_tex) = self.ensure_swapchain_depth(sc)
      if !ok {
        cmd_record_error(c, self.err)
        return
      }
      let depth_att = match depth_tex {
        Some(dt) => Some((dt, @types.LoadOp::Clear, (1.0 : Float)))
        None => None
      }
      if !self.begin_pass_on(c, target, load_op, clear_color, depth_att, None) {
        cmd_record_error(c, self.err)
      }
    }
    _ => self.fail("begin_swapchain_pass: unknown WebGPU command or swapchain id")
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with command_buffer_end_swapchain_pass(
  self,
  cmd_id,
) {
  match self.cmds.get(cmd_id) {
    Some(c) => end_pass_impl(c)
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with command_buffer_bind_pipeline(
  self,
  cmd_id,
  pipe_id,
) {
  match (self.cmds.get(cmd_id), self.pipelines.get(pipe_id)) {
    (Some(c), Some(pipe)) => {
      match c.list {
        Some(list) => list.set_pipeline(pipe.pipe)
        None => cmd_record_error(c, "binding a pipeline after submission")
      }
      c.bound = Some(pipe)
    }
    _ => self.fail("bind_pipeline: unknown WebGPU command or pipeline id")
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with command_buffer_bind_vertex(
  self,
  cmd_id,
  slot,
  buf_id,
  offset,
) {
  match (self.cmds.get(cmd_id), self.buffers.get(buf_id)) {
    (Some(c), Some(buf)) => {
      match c.bound {
        Some(pipe) =>
          if slot < 0 || slot >= pipe.strides.length() {
            cmd_record_error(
              c,
              "binding a vertex buffer to an input slot the pipeline does not declare",
            )
            return
          }
        None => ()
      }
      if offset >= buf.size {
        cmd_record_error(c, "binding a vertex buffer at an offset past its end")
        return
      }
      match c.list {
        Some(list) =>
          try {
            list.set_vertex(slot, buf.buffer, offset~)
          } catch {
            e =>
              cmd_record_error(
                c,
                wgpu_error_text("binding the WebGPU vertex buffer", e),
              )
          }
        None => cmd_record_error(c, "binding a vertex buffer after submission")
      }
    }
    _ => self.fail("bind_vertex: unknown WebGPU command or buffer id")
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with command_buffer_bind_index(
  self,
  cmd_id,
  buf_id,
  index_type,
  offset,
) {
  match (self.cmds.get(cmd_id), self.buffers.get(buf_id)) {
    (Some(c), Some(buf)) => {
      let fmt = match index_type {
        @types.IndexType::Uint16 => @wgpu.IndexFormat::Uint16
        @types.IndexType::Uint32 => @wgpu.IndexFormat::Uint32
      }
      match c.list {
        Some(list) =>
          try {
            list.set_index(buf.buffer, fmt, offset~)
          } catch {
            e =>
              cmd_record_error(
                c,
                wgpu_error_text("binding the WebGPU index buffer", e),
              )
          }
        None => cmd_record_error(c, "binding an index buffer after submission")
      }
    }
    _ => self.fail("bind_index: unknown WebGPU command or buffer id")
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with command_buffer_bind_uniform(
  self,
  cmd_id,
  pipe_id,
  slot,
  buf_id,
  offset,
  size,
) {
  match (
    self.cmds.get(cmd_id),
    self.pipelines.get(pipe_id),
    self.buffers.get(buf_id),
  ) {
    (Some(c), Some(pipe), Some(buf)) => {
      if slot < 0 || slot >= pipe.uniform_bindings.length() {
        cmd_record_error(
          c,
          "binding a uniform to a slot the pipeline does not declare",
        )
        return
      }
      c.pending_uniforms.push(
        (pipe.uniform_bindings[slot], buf.buffer, offset, size),
      )
      release_bind_group(c)
    }
    _ => self.fail("bind_uniform: unknown WebGPU command, pipeline or buffer id")
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with command_buffer_bind_texture(
  self,
  cmd_id,
  pipe_id,
  slot,
  tex_id,
  samp_id,
) {
  match (
    self.cmds.get(cmd_id),
    self.pipelines.get(pipe_id),
    self.textures.get(tex_id),
    self.samplers.get(samp_id),
  ) {
    (Some(c), Some(pipe), Some(tex), Some(samp)) => {
      if slot < 0 || slot >= pipe.texture_bindings.length() {
        cmd_record_error(
          c,
          "binding a texture to a slot the pipeline does not declare",
        )
        return
      }
      let tex_binding = pipe.texture_bindings[slot]
      let samp_binding = tex_binding + pipe.texture_slots
      c.pending_textures.push((tex_binding, tex.tex, samp_binding, samp.sampler))
      release_bind_group(c)
    }
    _ =>
      self.fail(
        "bind_texture: unknown WebGPU command, pipeline, texture or sampler id",
      )
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with command_buffer_push_constants_bytes(
  self,
  cmd_id,
  pipe_id,
  data,
  _offset,
) {
  match (self.cmds.get(cmd_id), self.pipelines.get(pipe_id)) {
    (Some(c), Some(pipe)) => push_constants_impl(c, pipe, data, None)
    _ => self.fail("push_constants_bytes: unknown WebGPU command or pipeline id")
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with command_buffer_push_constants_floats(
  self,
  cmd_id,
  pipe_id,
  data,
  _offset,
) {
  match (self.cmds.get(cmd_id), self.pipelines.get(pipe_id)) {
    (Some(c), Some(pipe)) => push_constants_impl(c, pipe, b"", Some(data))
    _ =>
      self.fail("push_constants_floats: unknown WebGPU command or pipeline id")
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with command_buffer_draw(
  self,
  cmd_id,
  vertices,
  instances,
) {
  match self.cmds.get(cmd_id) {
    Some(c) => {
      if c.bound is None {
        cmd_record_error(c, "draw: no pipeline is bound")
        return
      }
      flush_bindings(c)
      match c.list {
        Some(list) => list.draw(vertices, instances~)
        None => cmd_record_error(c, "draw after submission")
      }
    }
    None => self.fail("draw: unknown WebGPU command id")
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with command_buffer_draw_instanced(
  self,
  cmd_id,
  vertices,
  instances,
  _first_vertex,
  _first_instance,
) {
  @driver.RhiDriver::command_buffer_draw(self, cmd_id, vertices, instances)
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with command_buffer_draw_indexed(
  self,
  cmd_id,
  indices,
  instances,
) {
  @driver.RhiDriver::command_buffer_draw_indexed_full(
    self, cmd_id, indices, instances, 0, 0, 0,
  )
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with command_buffer_draw_indexed_full(
  self,
  cmd_id,
  indices,
  instances,
  first_index,
  vertex_offset,
  first_instance,
) {
  match self.cmds.get(cmd_id) {
    Some(c) => {
      if c.bound is None {
        cmd_record_error(c, "draw_indexed: no pipeline is bound")
        return
      }
      flush_bindings(c)
      match c.list {
        Some(list) =>
          list.draw_indexed(
            indices,
            instances~,
            first_index~,
            base_vertex=vertex_offset,
            first_instance~,
          )
        None => cmd_record_error(c, "draw_indexed after submission")
      }
    }
    None => self.fail("draw_indexed: unknown WebGPU command id")
  }
}
