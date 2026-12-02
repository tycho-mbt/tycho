// `@driver.RhiDriver` implementation for `Dx12Driver`.

///|
pub impl @driver.RhiDriver for Dx12Driver with kind(_self) {
  @types.BackendKind::Dx12
}

///|
pub impl @driver.RhiDriver for Dx12Driver with name(_self) {
  "dx12"
}

///|
pub impl @driver.RhiDriver for Dx12Driver with last_error(self) {
  self.err
}

///|
pub impl @driver.RhiDriver for Dx12Driver with set_error(self, msg) {
  self.err = msg
}

///|
pub impl @driver.RhiDriver for Dx12Driver with device_new_desc(self, desc) {
  self.create_device(desc)
}

///|
pub impl @driver.RhiDriver for Dx12Driver with device_destroy(self, id) {
  match self.devices.remove(id) {
    Some(state) => {
      let _ = state.device.wait_idle()
      match state.buffers {
        Some(pool) => pool.heap.destroy()
        None => ()
      }
      state.device.destroy()
    }
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with device_capabilities(self, id) {
  match self.devices.get(id) {
    Some(state) => dx12_capabilities(state)
    None => @driver.empty_capabilities()
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with device_wait_idle(self, id) {
  match self.devices.get(id) {
    Some(state) => {
      let _ = state.device.wait_idle()
    }
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with device_validation_errors(
  self,
  id,
) {
  match self.devices.get(id) {
    Some(state) => state.device.validation_errors()
    None => (0 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with device_allocator_stats(self, id) {
  match self.devices.get(id) {
    Some(state) =>
      match state.buffers {
        Some(pool) => ((1 : Int32), pool.pool.active_allocs())
        None => ((0 : Int32), (0 : Int32))
      }
    None => ((0 : Int32), (0 : Int32))
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with device_allocator_used_bytes(
  self,
  id,
) {
  match self.devices.get(id) {
    Some(state) =>
      match state.buffers {
        Some(pool) => pool.pool.used_bytes()
        None => (0 : UInt64)
      }
    None => (0 : UInt64)
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with device_raytracing_tier(self, id) {
  match self.devices.get(id) {
    Some(state) => state.device.raytracing_tier()
    None => (0 : Int32)
  }
}

// ---- Swapchain ----

///|
pub impl @driver.RhiDriver for Dx12Driver with device_create_swapchain_desc(
  self,
  dev_id,
  desc,
) {
  match self.devices.get(dev_id) {
    Some(state) => self.create_swapchain_impl(state, desc)
    None => {
      self.fail("create_swapchain_desc: unknown DX12 device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with swapchain_destroy(self, id) {
  match self.swaps.remove(id) {
    Some(sc) => {
      let _ = sc.device.wait_idle()
      sc.readback.destroy()
      sc.commands.destroy()
      sc.swapchain.destroy()
      if sc.window != (0 : UInt64) {
        @win.destroy(sc.window)
      }
    }
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with swapchain_width(self, id) {
  match self.swaps.get(id) {
    Some(sc) => sc.width
    None => (0 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with swapchain_height(self, id) {
  match self.swaps.get(id) {
    Some(sc) => sc.height
    None => (0 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with swapchain_framebuffer_size(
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
pub impl @driver.RhiDriver for Dx12Driver with swapchain_color_format(
  _self,
  _id,
) {
  @types.TextureFormat::RGBA8
}

///|
pub impl @driver.RhiDriver for Dx12Driver with swapchain_content_scale(self, id) {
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
pub impl @driver.RhiDriver for Dx12Driver with swapchain_should_close(self, id) {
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
pub impl @driver.RhiDriver for Dx12Driver with swapchain_is_fullscreen(self, id) {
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
pub impl @driver.RhiDriver for Dx12Driver with swapchain_set_fullscreen(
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
pub impl @driver.RhiDriver for Dx12Driver with swapchain_set_title(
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
pub impl @driver.RhiDriver for Dx12Driver with swapchain_poll_events(self, id) {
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
pub impl @driver.RhiDriver for Dx12Driver with swapchain_mouse_pos(self, id) {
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
pub impl @driver.RhiDriver for Dx12Driver with swapchain_is_mouse_down(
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
pub impl @driver.RhiDriver for Dx12Driver with swapchain_set_cursor_mode(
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
pub impl @driver.RhiDriver for Dx12Driver with swapchain_set_cursor_shape(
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
pub impl @driver.RhiDriver for Dx12Driver with swapchain_clipboard_text(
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
pub impl @driver.RhiDriver for Dx12Driver with swapchain_set_clipboard_text(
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
pub impl @driver.RhiDriver for Dx12Driver with swapchain_window(self, id) {
  match self.swaps.get(id) {
    Some(sc) => sc.window
    None => (0 : UInt64)
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with swapchain_sync_size(self, id) {
  match self.swaps.get(id) {
    Some(sc) => self.sync_size_impl(sc)
    None => (0 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with swapchain_begin_frame(self, id) {
  match self.swaps.get(id) {
    Some(sc) => {
      let cmd_id = self.begin_frame_commands_impl(sc)
      if cmd_id == (0 : UInt64) {
        return (0 : UInt64)
      }
      @driver.RhiDriver::command_buffer_begin_swapchain_pass(
        self,
        cmd_id,
        id,
        @types.LoadOp::Clear,
        sc.clear,
      )
      cmd_id
    }
    None => {
      self.fail("begin_frame: unknown DX12 swapchain id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with swapchain_begin_frame_commands(
  self,
  id,
) {
  match self.swaps.get(id) {
    Some(sc) => self.begin_frame_commands_impl(sc)
    None => {
      self.fail("begin_frame_commands: unknown DX12 swapchain id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with swapchain_end_frame(
  self,
  sc_id,
  cmd_id,
) {
  match self.swaps.get(sc_id) {
    Some(sc) => self.end_frame_impl(sc, cmd_id)
    None => {
      self.fail("end_frame: unknown DX12 swapchain id")
      (-1 : Int32)
    }
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with swapchain_readback(self, id) {
  match self.swaps.get(id) {
    Some(sc) => {
      let bytes = sc.readback.bytes()
      FixedArray::makei(bytes.length(), fn(i) { bytes[i] })
    }
    None => FixedArray::make(0, (0 : Byte))
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with swapchain_create_pipeline_desc(
  self,
  sc_id,
  desc,
) {
  match self.swaps.get(sc_id) {
    Some(sc) => self.create_graphics_pipeline_impl(sc.device, desc)
    None => {
      self.fail("swapchain create_pipeline_desc: unknown DX12 swapchain id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with swapchain_create_mesh_pipeline(
  self,
  sc_id,
  desc,
) {
  match self.swaps.get(sc_id) {
    Some(sc) => self.create_mesh_pipeline_impl(sc.device, desc)
    None => {
      self.fail("swapchain create_mesh_pipeline: unknown DX12 swapchain id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with swapchain_time(_self) {
  @win.time()
}

///|
pub impl @driver.RhiDriver for Dx12Driver with swapchain_wait_events(
  _self,
  timeout_ms,
) {
  @win.wait_events(timeout_ms)
}

// ---- Buffers ----

///|
pub impl @driver.RhiDriver for Dx12Driver with device_create_buffer_usage(
  self,
  dev_id,
  size,
  usage,
  location,
) {
  match self.devices.get(dev_id) {
    Some(state) => self.create_buffer_impl(dev_id, state, size, usage, location)
    None => {
      self.fail("create_buffer_usage: unknown DX12 device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with buffer_destroy(self, id) {
  match self.buffers.remove(id) {
    Some(b) => {
      b.buffer.destroy()
      match b.placed_offset {
        Some(offset) =>
          match self.devices.get(b.dev_id) {
            Some(state) =>
              match state.buffers {
                Some(pool) => pool.pool.free(offset, b.size.to_uint64())
                None => ()
              }
            None => ()
          }
        None => ()
      }
    }
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with buffer_size(self, id) {
  match self.buffers.get(id) {
    Some(b) => b.size
    None => (0 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with buffer_upload_bytes(
  self,
  id,
  data,
  offset,
  count,
) {
  match self.buffers.get(id) {
    Some(b) => {
      let n = if count < 0 { data.length() } else { count }
      let payload = if n == data.length() {
        data
      } else {
        Bytes::makei(n, fn(i) { data[i] })
      }
      if b.buffer.write(payload, offset~) {
        (0 : Int32)
      } else {
        self.fail("DX12 buffer write failed")
        (-1 : Int32)
      }
    }
    None => {
      self.fail("buffer_upload_bytes: unknown DX12 buffer id")
      (-1 : Int32)
    }
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with buffer_upload_floats(
  self,
  id,
  data,
  offset,
  count,
) {
  match self.buffers.get(id) {
    Some(b) => {
      let n = if count < 0 { data.length() } else { count }
      let slice = if n == data.length() {
        data
      } else {
        FixedArray::makei(n, fn(i) { data[i] })
      }
      if b.buffer.write_floats(slice, offset~) {
        (0 : Int32)
      } else {
        self.fail("DX12 buffer float write failed")
        (-1 : Int32)
      }
    }
    None => {
      self.fail("buffer_upload_floats: unknown DX12 buffer id")
      (-1 : Int32)
    }
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with buffer_upload_uint32(
  self,
  id,
  data,
  offset,
  count,
) {
  let n = if count < 0 { data.length() } else { count }
  match self.buffers.get(id) {
    Some(b) =>
      if b.buffer.write(pack_uint32_le(data, n), offset~) {
        (0 : Int32)
      } else {
        self.fail("DX12 buffer uint32 write failed")
        (-1 : Int32)
      }
    None => {
      self.fail("buffer_upload_uint32: unknown DX12 buffer id")
      (-1 : Int32)
    }
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with buffer_upload_uint16(
  self,
  id,
  data,
  offset,
  count,
) {
  let n = if count < 0 { data.length() } else { count }
  match self.buffers.get(id) {
    Some(b) =>
      if b.buffer.write(pack_uint16_le(data, n), offset~) {
        (0 : Int32)
      } else {
        self.fail("DX12 buffer uint16 write failed")
        (-1 : Int32)
      }
    None => {
      self.fail("buffer_upload_uint16: unknown DX12 buffer id")
      (-1 : Int32)
    }
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with buffer_download(self, id, out) {
  match self.buffers.get(id) {
    Some(b) =>
      match b.buffer.download(b.device, b.size) {
        Some(arr) => {
          if out.length() > 0 {
            out[0] = Bytes::from_array(arr[:])
          }
          (0 : Int32)
        }
        None => {
          self.fail("DX12 buffer download failed")
          (-1 : Int32)
        }
      }
    None => {
      self.fail("buffer_download: unknown DX12 buffer id")
      (-1 : Int32)
    }
  }
}

// ---- Textures & Samplers ----

///|
pub impl @driver.RhiDriver for Dx12Driver with device_create_texture_desc(
  self,
  dev_id,
  desc,
  data,
) {
  match self.devices.get(dev_id) {
    Some(state) => self.create_texture_impl(state, desc, data)
    None => {
      self.fail("create_texture_desc: unknown DX12 device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with texture_destroy(self, id) {
  match self.textures.remove(id) {
    Some(t) => t.tex.destroy()
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with texture_width(self, id) {
  match self.textures.get(id) {
    Some(t) => t.width
    None => (0 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with texture_height(self, id) {
  match self.textures.get(id) {
    Some(t) => t.height
    None => (0 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with texture_format(self, id) {
  match self.textures.get(id) {
    Some(t) => t.format
    None => @types.TextureFormat::RGBA8
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with texture_readback(self, id, out) {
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
      self.fail("texture_readback: unknown DX12 texture id")
      (-1 : Int32)
    }
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with device_create_sampler_desc(
  self,
  dev_id,
  desc,
) {
  match self.devices.get(dev_id) {
    Some(state) => self.create_sampler_impl(state, desc)
    None => {
      self.fail("create_sampler_desc: unknown DX12 device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with sampler_destroy(self, id) {
  match self.samplers.remove(id) {
    Some(s) => s.sampler.destroy()
    None => ()
  }
}

// ---- Pipelines ----

///|
pub impl @driver.RhiDriver for Dx12Driver with device_create_graphics_pipeline(
  self,
  dev_id,
  desc,
) {
  match self.devices.get(dev_id) {
    Some(state) => self.create_graphics_pipeline_impl(state.device, desc)
    None => {
      self.fail("create_graphics_pipeline: unknown DX12 device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with device_create_compute_pipeline(
  self,
  dev_id,
  cs,
  uniform_slots,
  storage_slots,
  storage_image_slots,
  accel_slots,
  push_constant_size,
) {
  match self.devices.get(dev_id) {
    Some(state) =>
      self.create_compute_pipeline_impl(
        state,
        cs,
        uniform_slots,
        storage_slots,
        storage_image_slots,
        accel_slots,
        push_constant_size,
      )
    None => {
      self.fail("create_compute_pipeline: unknown DX12 device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with device_create_mesh_pipeline(
  self,
  dev_id,
  desc,
) {
  match self.devices.get(dev_id) {
    Some(state) => self.create_mesh_pipeline_impl(state.device, desc)
    None => {
      self.fail("create_mesh_pipeline: unknown DX12 device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with pipeline_destroy(self, id) {
  match self.pipelines.remove(id) {
    Some(p) =>
      match p.kind {
        Dx12PipeKind::Graphics(g, _, _, _, _, _) => g.destroy()
        Dx12PipeKind::Mesh(m) => m.destroy()
        Dx12PipeKind::Compute(c, _, _, _, _, _, _) => c.destroy()
      }
    None => ()
  }
}

// ---- Commands & Passes ----

///|
pub impl @driver.RhiDriver for Dx12Driver with device_begin_commands(
  self,
  dev_id,
) {
  let state = match self.devices.get(dev_id) {
    Some(s) => s
    None => {
      self.fail("begin_commands: unknown DX12 device id")
      return (0 : UInt64)
    }
  }
  let cmd = match @d3d12.CommandList::create(state.device) {
    Some(c) => c
    None => {
      self.fail("DX12 command list creation failed")
      return (0 : UInt64)
    }
  }
  if !cmd.begin() {
    cmd.destroy()
    self.fail("DX12 command list begin failed")
    return (0 : UInt64)
  }
  self.cmds.insert(
    {
      device: state.device,
      commands: cmd,
      target: None,
      bound: None,
      error: None,
      ts_pools: [],
      owned_target: false,
    },
  )
}

///|
pub impl @driver.RhiDriver for Dx12Driver with device_end_commands(
  self,
  _dev_id,
  cmd_id,
) {
  let cmd = match self.cmds.remove(cmd_id) {
    Some(c) => c
    None => {
      self.fail("end_commands: unknown DX12 command id")
      return (-1 : Int32)
    }
  }
  match cmd.error {
    Some(msg) => {
      cmd.commands.destroy()
      self.fail(msg)
      return (-1 : Int32)
    }
    None => ()
  }
  for pool in cmd.ts_pools {
    let _ = pool.resolve(cmd.commands)
  }
  let ok = cmd.commands.execute_wait(cmd.device)
  cmd.commands.destroy()
  if !ok {
    self.fail("DX12 command submission failed")
    (-1 : Int32)
  } else {
    (0 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with command_buffer_first_error(
  self,
  cmd_id,
) {
  match self.cmds.get(cmd_id) {
    Some(c) => c.error
    None => None
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with command_buffer_begin_render_pass(
  self,
  cmd_id,
  colors,
  depth,
) {
  let cmd = match self.cmds.get(cmd_id) {
    Some(c) => c
    None => {
      self.fail("begin_render_pass: unknown DX12 command id")
      return (-1 : Int32)
    }
  }
  if colors.length() == 0 || colors.length() > 4 {
    self.fail("the DX12 backend binds between one and four colour targets")
    return (-1 : Int32)
  }
  let color = colors[0]
  let target = match self.textures.get(color.texture) {
    Some(t) => t
    None => {
      self.fail("begin_render_pass: unknown DX12 colour texture")
      return (-1 : Int32)
    }
  }
  let mut ok = cmd.commands.transition(
    target.tex,
    @d3d12.ResourceState::RenderTarget,
  )
  cmd.target = Some(target.tex)
  let extras : Array[@d3d12.Texture] = []
  for i = 1; i < colors.length(); i = i + 1 {
    match self.textures.get(colors[i].texture) {
      Some(extra) => {
        ok = ok &&
          cmd.commands.transition(extra.tex, @d3d12.ResourceState::RenderTarget)
        extras.push(extra.tex)
      }
      None => {
        self.fail("begin_render_pass: unknown DX12 MRT colour texture")
        return (-1 : Int32)
      }
    }
  }
  if extras.length() > 0 {
    let _ = cmd.commands.set_extra_targets(
      Some(extras[0]),
      if extras.length() > 1 { Some(extras[1]) } else { None },
      if extras.length() > 2 { Some(extras[2]) } else { None },
    )
  }
  match color.load_op {
    @types.LoadOp::Clear =>
      ok = ok &&
        cmd.commands.clear(
          target.tex,
          color.clear_color.r,
          color.clear_color.g,
          color.clear_color.b,
          color.clear_color.a,
        )
    _ => ()
  }
  if depth.texture != (0 : UInt64) {
    match self.textures.get(depth.texture) {
      Some(ds) => {
        ok = ok &&
          cmd.commands.transition(ds.tex, @d3d12.ResourceState::DepthWrite)
        ok = ok && cmd.commands.set_depth(ds.tex)
        match depth.load_op {
          @types.LoadOp::Clear =>
            ok = ok && cmd.commands.clear_depth(ds.tex, depth=depth.clear_depth)
          _ => ()
        }
      }
      None => {
        self.fail("begin_render_pass: unknown DX12 depth texture")
        return (-1 : Int32)
      }
    }
  }
  if ok {
    (0 : Int32)
  } else {
    self.fail("DX12 begin render pass failed")
    (-1 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with command_buffer_end_render_pass(
  self,
  cmd_id,
) {
  match self.cmds.get(cmd_id) {
    Some(cmd) => {
      match cmd.target {
        Some(t) => {
          let _ = cmd.commands.transition(t, @d3d12.ResourceState::CopySource)
        }
        None => ()
      }
      cmd.target = None
    }
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with command_buffer_begin_swapchain_pass(
  self,
  cmd_id,
  _sc_id,
  load_op,
  clear_color,
) {
  match self.cmds.get(cmd_id) {
    Some(cmd) =>
      match load_op {
        @types.LoadOp::Clear =>
          match cmd.target {
            Some(target) => {
              let _ = cmd.commands.clear(
                target,
                clear_color.r,
                clear_color.g,
                clear_color.b,
                clear_color.a,
              )
            }
            None => ()
          }
        _ => ()
      }
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with command_buffer_bind_pipeline(
  self,
  cmd_id,
  pipe_id,
) {
  match (self.cmds.get(cmd_id), self.pipelines.get(pipe_id)) {
    (Some(cmd), Some(pipe)) => {
      let _ = match pipe.kind {
        Dx12PipeKind::Graphics(g, _, _, _, _, _) =>
          cmd.commands.set_pipeline(g)
        Dx12PipeKind::Mesh(m) => cmd.commands.set_mesh_pipeline(m)
        Dx12PipeKind::Compute(c, _, _, _, _, _, _) =>
          cmd.commands.set_compute_pipeline(c)
      }
      cmd.bound = Some(pipe)
    }
    _ => self.fail("bind_pipeline: unknown DX12 command or pipeline id")
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with command_buffer_bind_vertex(
  self,
  cmd_id,
  slot,
  buf_id,
  offset,
) {
  match (self.cmds.get(cmd_id), self.buffers.get(buf_id)) {
    (Some(cmd), Some(buf)) =>
      match cmd.bound {
        Some(p) =>
          match p.kind {
            Dx12PipeKind::Graphics(_, _, strides, _, _, _) =>
              if slot < 0 || slot >= strides.length() || strides[slot] <= 0 {
                dx12_unsupported(cmd, "vertex slot out of range")
              } else {
                let _ = cmd.commands.bind_vertex(
                  slot,
                  buf.buffer,
                  buf.size - offset,
                  strides[slot],
                  offset~,
                )
              }
            _ => dx12_unsupported(cmd, "bind_vertex on non-graphics pipeline")
          }
        None => dx12_unsupported(cmd, "bind_vertex without a bound pipeline")
      }
    _ => self.fail("bind_vertex: unknown DX12 command or buffer id")
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with command_buffer_bind_index(
  self,
  cmd_id,
  buf_id,
  index_type,
  offset,
) {
  match (self.cmds.get(cmd_id), self.buffers.get(buf_id)) {
    (Some(cmd), Some(buf)) => {
      let index32 = match index_type {
        @types.IndexType::Uint16 => false
        @types.IndexType::Uint32 => true
      }
      let _ = cmd.commands.bind_index(
        buf.buffer,
        buf.size - offset,
        index32,
        offset~,
      )
    }
    _ => self.fail("bind_index: unknown DX12 command or buffer id")
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with command_buffer_bind_uniform(
  self,
  cmd_id,
  pipe_id,
  slot,
  buf_id,
  offset,
  _size,
) {
  match (
    self.cmds.get(cmd_id),
    self.pipelines.get(pipe_id),
    self.buffers.get(buf_id),
  ) {
    (Some(cmd), Some(pipe), Some(buf)) => {
      let (uniform_slots, is_compute) = match pipe.kind {
        Dx12PipeKind::Graphics(_, u, _, _, _, _) => (u, false)
        Dx12PipeKind::Compute(_, u, _, _, _, _, _) => (u, true)
        Dx12PipeKind::Mesh(_) => (0, false)
      }
      if slot < 0 || slot >= uniform_slots || offset + 16 > buf.size {
        dx12_unsupported(cmd, "uniform slot out of range")
      } else if is_compute {
        let _ = cmd.commands.set_compute_cbv(slot, buf.buffer, offset~)
      } else {
        let _ = cmd.commands.set_cbv(slot, buf.buffer, offset~)
      }
    }
    _ => self.fail("bind_uniform: unknown DX12 command, pipeline or buffer id")
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with command_buffer_bind_texture(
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
  ) {
    (Some(cmd), Some(pipe), Some(tex)) =>
      match pipe.kind {
        Dx12PipeKind::Graphics(_, uniform_slots, _, texture_slots, _, _) => {
          if slot < 0 || slot >= texture_slots {
            dx12_unsupported(cmd, "texture slot out of range")
            return
          }
          let sampler = match self.samplers.get(samp_id) {
            Some(s) => Some(s.sampler)
            None => None
          }
          let root_index = uniform_slots + slot
          let sampler_root = uniform_slots + texture_slots
          let _ = match sampler {
            Some(s) =>
              cmd.commands.set_texture(root_index, sampler_root, tex.tex, sampler=s)
            None => cmd.commands.set_texture(root_index, sampler_root, tex.tex)
          }
        }
        _ => dx12_unsupported(cmd, "bind_texture on non-graphics pipeline")
      }
    _ => self.fail("bind_texture: unknown DX12 command, pipeline or texture id")
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with command_buffer_bind_storage(
  self,
  cmd_id,
  pipe_id,
  slot,
  buf_id,
  offset,
  _size,
) {
  match (
    self.cmds.get(cmd_id),
    self.pipelines.get(pipe_id),
    self.buffers.get(buf_id),
  ) {
    (Some(cmd), Some(pipe), Some(buf)) =>
      match pipe.kind {
        Dx12PipeKind::Compute(_, uniform_slots, storage_slots, _, _, _, _) =>
          if !buf.storage || slot < 0 || slot >= storage_slots {
            dx12_unsupported(cmd, "storage buffer slot \{slot}")
          } else if offset != 0 {
            dx12_unsupported(cmd, "non-zero storage buffer offset (\{offset})")
          } else {
            let _ = cmd.commands.set_buffer_uav(uniform_slots + slot, buf.buffer)
          }
        _ => dx12_unsupported(cmd, "storage buffers in graphics passes")
      }
    _ => self.fail("bind_storage: unknown DX12 command, pipeline or buffer id")
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with command_buffer_bind_storage_image(
  self,
  cmd_id,
  pipe_id,
  slot,
  tex_id,
) {
  match (
    self.cmds.get(cmd_id),
    self.pipelines.get(pipe_id),
    self.textures.get(tex_id),
  ) {
    (Some(cmd), Some(pipe), Some(tex)) =>
      match pipe.kind {
        Dx12PipeKind::Compute(
          _,
          uniform_slots,
          storage_slots,
          storage_image_slots,
          _,
          _,
          _,
        ) =>
          if slot < 0 || slot >= storage_image_slots {
            dx12_unsupported(cmd, "storage image slot \{slot}")
          } else {
            let _ = cmd.commands.set_uav(
              uniform_slots + storage_slots + slot,
              tex.tex,
            )
          }
        _ => dx12_unsupported(cmd, "storage images in graphics passes")
      }
    _ =>
      self.fail(
        "bind_storage_image: unknown DX12 command, pipeline or texture id",
      )
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with command_buffer_bind_accel_struct(
  self,
  cmd_id,
  pipe_id,
  slot,
  tlas_id,
) {
  match (
    self.cmds.get(cmd_id),
    self.pipelines.get(pipe_id),
    self.accels.get(tlas_id),
  ) {
    (Some(cmd), Some(pipe), Some(acc)) =>
      match pipe.kind {
        Dx12PipeKind::Compute(
          _,
          uniform_slots,
          storage_slots,
          storage_image_slots,
          accel_slots,
          _,
          _,
        ) =>
          if slot < 0 || slot >= accel_slots {
            dx12_unsupported(cmd, "accel struct slot \{slot}")
          } else {
            let _ = cmd.commands.set_accel(
              uniform_slots + storage_slots + storage_image_slots + slot,
              acc.accel,
              compute=true,
            )
          }
        _ => dx12_unsupported(cmd, "accel structs in graphics passes")
      }
    _ =>
      self.fail(
        "bind_accel_struct: unknown DX12 command, pipeline or accel id",
      )
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with command_buffer_push_constants_bytes(
  self,
  cmd_id,
  pipe_id,
  data,
  offset,
) {
  match (self.cmds.get(cmd_id), self.pipelines.get(pipe_id)) {
    (Some(cmd), Some(pipe)) =>
      match pipe.kind {
        Dx12PipeKind::Graphics(_, _, _, _, push_index, push_bytes) =>
          if push_bytes <= 0 {
            dx12_unsupported(cmd, "push constants on pipeline without push block")
          } else {
            let _ = cmd.commands.set_root_constants_bytes(
              push_index,
              data,
              offset~,
            )
          }
        Dx12PipeKind::Compute(_, _, _, _, _, push_index, push_bytes) =>
          if push_bytes <= 0 {
            dx12_unsupported(cmd, "push constants on compute pipeline without push block")
          } else {
            let _ = cmd.commands.set_compute_root_constants_bytes(
              push_index,
              data,
              offset~,
            )
          }
        Dx12PipeKind::Mesh(_) =>
          dx12_unsupported(cmd, "push constants on mesh pipeline")
      }
    _ => self.fail("push_constants_bytes: unknown DX12 command or pipeline id")
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with command_buffer_push_constants_floats(
  self,
  cmd_id,
  pipe_id,
  data,
  offset,
) {
  match (self.cmds.get(cmd_id), self.pipelines.get(pipe_id)) {
    (Some(cmd), Some(pipe)) =>
      match pipe.kind {
        Dx12PipeKind::Graphics(_, _, _, _, push_index, push_bytes) =>
          if push_bytes <= 0 {
            dx12_unsupported(cmd, "push constants on pipeline without push block")
          } else {
            let _ = cmd.commands.set_root_constants(push_index, data, offset~)
          }
        Dx12PipeKind::Compute(_, _, _, _, _, push_index, push_bytes) =>
          if push_bytes <= 0 {
            dx12_unsupported(cmd, "push constants on compute pipeline without push block")
          } else {
            let _ = cmd.commands.set_compute_root_constants(
              push_index,
              data,
              offset~,
            )
          }
        Dx12PipeKind::Mesh(_) =>
          dx12_unsupported(cmd, "push constants on mesh pipeline")
      }
    _ => self.fail("push_constants_floats: unknown DX12 command or pipeline id")
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with command_buffer_draw(
  self,
  cmd_id,
  vertices,
  instances,
) {
  match self.cmds.get(cmd_id) {
    Some(cmd) =>
      match cmd.target {
        Some(target) => {
          let _ = cmd.commands.draw(target, vertices, instances~, flip_y=true)
        }
        None => dx12_unsupported(cmd, "draw without a bound render target")
      }
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with command_buffer_draw_instanced(
  self,
  cmd_id,
  vertices,
  instances,
  first_vertex,
  first_instance,
) {
  match self.cmds.get(cmd_id) {
    Some(cmd) =>
      match cmd.target {
        Some(target) => {
          let _ = cmd.commands.draw_instanced(
            target,
            vertices,
            instances~,
            first_vertex~,
            first_instance~,
            flip_y=true,
          )
        }
        None =>
          dx12_unsupported(cmd, "draw_instanced without a bound render target")
      }
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with command_buffer_draw_indexed(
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
pub impl @driver.RhiDriver for Dx12Driver with command_buffer_draw_indexed_full(
  self,
  cmd_id,
  indices,
  instances,
  first_index,
  vertex_offset,
  first_instance,
) {
  match self.cmds.get(cmd_id) {
    Some(cmd) =>
      match cmd.target {
        Some(target) => {
          let _ = cmd.commands.draw_indexed(
            target,
            indices,
            instances~,
            first_index~,
            vertex_offset~,
            first_instance~,
            flip_y=true,
          )
        }
        None =>
          dx12_unsupported(cmd, "draw_indexed without a bound render target")
      }
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with command_buffer_draw_indirect(
  self,
  cmd_id,
  buf_id,
  draw_count,
  offset,
  stride,
) {
  match (self.cmds.get(cmd_id), self.buffers.get(buf_id)) {
    (Some(cmd), Some(buf)) =>
      dx12_indirect(
        cmd,
        buf,
        @d3d12.IndirectKind::Draw,
        draw_count,
        offset,
        stride,
      )
    _ => ()
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with command_buffer_draw_indexed_indirect(
  self,
  cmd_id,
  buf_id,
  draw_count,
  offset,
  stride,
) {
  match (self.cmds.get(cmd_id), self.buffers.get(buf_id)) {
    (Some(cmd), Some(buf)) =>
      dx12_indirect(
        cmd,
        buf,
        @d3d12.IndirectKind::DrawIndexed,
        draw_count,
        offset,
        stride,
      )
    _ => ()
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with command_buffer_draw_indirect_count(
  self,
  cmd_id,
  buf_id,
  cnt_id,
  max_draws,
  offset,
  cnt_off,
  stride,
) {
  match (
    self.cmds.get(cmd_id),
    self.buffers.get(buf_id),
    self.buffers.get(cnt_id),
  ) {
    (Some(cmd), Some(buf), Some(cnt)) =>
      dx12_indirect_counted(
        cmd,
        buf,
        cnt,
        @d3d12.IndirectKind::Draw,
        max_draws,
        offset,
        cnt_off,
        stride,
      )
    _ => ()
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with command_buffer_draw_indexed_indirect_count(
  self,
  cmd_id,
  buf_id,
  cnt_id,
  max_draws,
  offset,
  cnt_off,
  stride,
) {
  match (
    self.cmds.get(cmd_id),
    self.buffers.get(buf_id),
    self.buffers.get(cnt_id),
  ) {
    (Some(cmd), Some(buf), Some(cnt)) =>
      dx12_indirect_counted(
        cmd,
        buf,
        cnt,
        @d3d12.IndirectKind::DrawIndexed,
        max_draws,
        offset,
        cnt_off,
        stride,
      )
    _ => ()
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with command_buffer_draw_mesh_tasks(
  self,
  cmd_id,
  x,
  y,
  z,
) {
  match self.cmds.get(cmd_id) {
    Some(cmd) =>
      match cmd.bound {
        Some(pipe) =>
          match pipe.kind {
            Dx12PipeKind::Mesh(_) =>
              match cmd.target {
                Some(target) => {
                  let _ = cmd.commands.dispatch_mesh(
                    target,
                    x,
                    y~,
                    z~,
                    flip_y=true,
                  )
                }
                None =>
                  dx12_unsupported(cmd, "mesh draw without a bound render target")
              }
            _ => dx12_unsupported(cmd, "mesh draw without a mesh pipeline")
          }
        None => dx12_unsupported(cmd, "mesh draw without a bound pipeline")
      }
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with command_buffer_draw_mesh_tasks_indirect(
  self,
  cmd_id,
  _buf,
  _off,
  _cnt,
  _stride,
) {
  match self.cmds.get(cmd_id) {
    Some(cmd) => dx12_unsupported(cmd, "indirect mesh task draws")
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with command_buffer_dispatch(
  self,
  cmd_id,
  x,
  y,
  z,
) {
  match self.cmds.get(cmd_id) {
    Some(cmd) => {
      let _ = cmd.commands.dispatch(x, y, z~)
    }
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with command_buffer_dispatch_indirect(
  self,
  cmd_id,
  buf_id,
  offset,
) {
  match (self.cmds.get(cmd_id), self.buffers.get(buf_id)) {
    (Some(cmd), Some(buf)) =>
      dx12_indirect(cmd, buf, @d3d12.IndirectKind::Dispatch, 1, offset, 12)
    _ => ()
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with command_buffer_copy_buffer(
  self,
  cmd_id,
  src_id,
  dst_id,
  size,
) {
  match (
    self.cmds.get(cmd_id),
    self.buffers.get(src_id),
    self.buffers.get(dst_id),
  ) {
    (Some(cmd), Some(src), Some(dst)) => {
      let _ = cmd.commands.copy_buffer(src.buffer, dst.buffer, size)
    }
    _ => ()
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with command_buffer_write_timestamp(
  self,
  cmd_id,
  pool_id,
  index,
  _at_start,
) {
  match (self.cmds.get(cmd_id), self.timestamps.get(pool_id)) {
    (Some(cmd), Some(ts)) => {
      let _ = ts.pool.write(cmd.commands, index)
      let mut seen = false
      for p in cmd.ts_pools {
        if p.handle() == ts.pool.handle() {
          seen = true
          break
        }
      }
      if !seen {
        cmd.ts_pools.push(ts.pool)
      }
    }
    _ => ()
  }
}

// ---- Timestamps & Ray Tracing ----

///|
pub impl @driver.RhiDriver for Dx12Driver with device_create_timestamp_pool(
  self,
  dev_id,
  count,
) {
  match self.devices.get(dev_id) {
    Some(state) =>
      match @d3d12.TimestampPool::create(state.device, count) {
        Some(pool) => self.timestamps.insert({ pool, })
        None => {
          self.fail("DX12 timestamp query heap creation failed")
          (0 : UInt64)
        }
      }
    None => {
      self.fail("create_timestamp_pool: unknown DX12 device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with timestamp_pool_destroy(self, id) {
  match self.timestamps.remove(id) {
    Some(ts) => ts.pool.destroy()
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with timestamp_pool_resolve_ns(
  self,
  id,
  out,
) {
  match self.timestamps.get(id) {
    Some(ts) => {
      let n = ts.pool.count()
      let freq = ts.pool.frequency().to_double()
      let ns_per_tick = if freq > 0.0 { 1.0e9 / freq } else { 0.0 }
      let vals = FixedArray::makei(n, fn(i) {
        ts.pool.read(i).to_double() * ns_per_tick
      })
      if out.length() > 0 {
        out[0] = vals
      }
      (0 : Int32)
    }
    None => {
      self.fail("timestamp_pool_resolve_ns: unknown DX12 timestamp pool id")
      (-1 : Int32)
    }
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with timestamp_pool_elapsed_ms(
  self,
  id,
  start_idx,
  end_idx,
  out,
) {
  match self.timestamps.get(id) {
    Some(ts) => {
      let freq = ts.pool.frequency().to_double()
      let ms = if freq > 0.0 {
        let a = ts.pool.read(start_idx).to_double()
        let b = ts.pool.read(end_idx).to_double()
        (b - a) * 1000.0 / freq
      } else {
        0.0
      }
      if out.length() > 0 {
        out[0] = ms
      }
      (0 : Int32)
    }
    None => {
      self.fail("timestamp_pool_elapsed_ms: unknown DX12 timestamp pool id")
      (-1 : Int32)
    }
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with device_create_blas(
  self,
  dev_id,
  geometries,
) {
  match self.devices.get(dev_id) {
    Some(state) => self.create_blas_impl(state, geometries)
    None => {
      self.fail("create_blas: unknown DX12 device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with device_create_tlas(
  self,
  dev_id,
  instances,
) {
  match self.devices.get(dev_id) {
    Some(state) => self.create_tlas_impl(state, instances)
    None => {
      self.fail("create_tlas: unknown DX12 device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for Dx12Driver with accel_struct_destroy(self, id) {
  match self.accels.remove(id) {
    Some(a) => a.accel.destroy()
    None => ()
  }
}
