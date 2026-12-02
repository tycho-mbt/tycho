// Complete `@driver.RhiDriver` implementation for `MetalDriver` (macOS & iOS).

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

// ---- Device ----

///|
pub impl @driver.RhiDriver for MetalDriver with device_new_desc(self, desc) {
  self.create_device(desc)
}

///|
pub impl @driver.RhiDriver for MetalDriver with device_destroy(self, id) {
  match self.devices.remove(id) {
    Some(state) => {
      state.device.wait_idle()
      state.device.destroy()
    }
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with device_capabilities(self, id) {
  match self.devices.get(id) {
    Some(state) => metal_capabilities(state)
    None => @driver.empty_capabilities()
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with device_wait_idle(self, id) {
  match self.devices.get(id) {
    Some(state) => state.device.wait_idle()
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with device_validation_errors(
  self,
  id,
) {
  match self.devices.get(id) {
    Some(state) => state.device.validation_errors()
    None => (0 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with device_allocator_stats(self, id) {
  match self.devices.get(id) {
    Some(state) => ((1 : Int32), state.device.active_allocs())
    None => ((0 : Int32), (0 : Int32))
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with device_allocator_used_bytes(
  self,
  id,
) {
  match self.devices.get(id) {
    Some(state) => state.device.used_bytes()
    None => (0 : UInt64)
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with device_raytracing_tier(
  _self,
  _id,
) {
  (0 : Int32)
}

// ---- Swapchain ----

///|
pub impl @driver.RhiDriver for MetalDriver with device_create_swapchain_desc(
  self,
  dev_id,
  desc,
) {
  match self.devices.get(dev_id) {
    Some(state) => self.create_swapchain_impl(state, desc)
    None => {
      self.fail("create_swapchain_desc: unknown Metal device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with swapchain_destroy(self, id) {
  match self.swaps.remove(id) {
    Some(sc) => {
      sc.device.wait_idle()
      sc.swapchain.destroy()
      if sc.window != (0 : UInt64) {
        @win.destroy(sc.window)
      }
    }
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with swapchain_width(self, id) {
  match self.swaps.get(id) {
    Some(sc) => sc.width
    None => (0 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with swapchain_height(self, id) {
  match self.swaps.get(id) {
    Some(sc) => sc.height
    None => (0 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with swapchain_framebuffer_size(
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
pub impl @driver.RhiDriver for MetalDriver with swapchain_color_format(
  _self,
  _id,
) {
  @types.TextureFormat::BGRA8
}

///|
pub impl @driver.RhiDriver for MetalDriver with swapchain_depth_format(self, id) {
  match self.swaps.get(id) {
    Some(sc) => sc.depth_format
    None => @types.TextureFormat::Depth32F
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with swapchain_has_depth(self, id) {
  match self.swaps.get(id) {
    Some(sc) => sc.has_depth
    None => false
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with swapchain_content_scale(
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
pub impl @driver.RhiDriver for MetalDriver with swapchain_should_close(self, id) {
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
pub impl @driver.RhiDriver for MetalDriver with swapchain_is_fullscreen(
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
pub impl @driver.RhiDriver for MetalDriver with swapchain_set_fullscreen(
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
pub impl @driver.RhiDriver for MetalDriver with swapchain_set_title(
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
pub impl @driver.RhiDriver for MetalDriver with swapchain_poll_events(self, id) {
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
pub impl @driver.RhiDriver for MetalDriver with swapchain_mouse_pos(self, id) {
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
pub impl @driver.RhiDriver for MetalDriver with swapchain_is_mouse_down(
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
pub impl @driver.RhiDriver for MetalDriver with swapchain_set_cursor_mode(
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
pub impl @driver.RhiDriver for MetalDriver with swapchain_set_cursor_shape(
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
pub impl @driver.RhiDriver for MetalDriver with swapchain_clipboard_text(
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
pub impl @driver.RhiDriver for MetalDriver with swapchain_set_clipboard_text(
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
pub impl @driver.RhiDriver for MetalDriver with swapchain_window(self, id) {
  match self.swaps.get(id) {
    Some(sc) => sc.window
    None => (0 : UInt64)
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with swapchain_sync_size(self, id) {
  match self.swaps.get(id) {
    Some(sc) => self.sync_size_impl(sc)
    None => (0 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with swapchain_begin_frame(self, id) {
  match self.swaps.get(id) {
    Some(sc) =>
      match sc.swapchain.begin_frame(
        true,
        sc.clear.r,
        sc.clear.g,
        sc.clear.b,
        sc.clear.a,
      ) {
        Some(cmd) =>
          self.cmds.insert({ device: sc.device, cmd, bound: None, error: None })
        None => {
          self.fail("Metal swapchain begin_frame failed")
          (0 : UInt64)
        }
      }
    None => {
      self.fail("swapchain_begin_frame: unknown Metal swapchain id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with swapchain_begin_frame_commands(
  self,
  id,
) {
  match self.swaps.get(id) {
    Some(sc) =>
      match sc.swapchain.begin_frame(
        false,
        sc.clear.r,
        sc.clear.g,
        sc.clear.b,
        sc.clear.a,
      ) {
        Some(cmd) =>
          self.cmds.insert({ device: sc.device, cmd, bound: None, error: None })
        None => {
          self.fail("Metal swapchain begin_frame_commands failed")
          (0 : UInt64)
        }
      }
    None => {
      self.fail("swapchain_begin_frame_commands: unknown Metal swapchain id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with swapchain_end_frame(
  self,
  sc_id,
  cmd_id,
) {
  match (self.swaps.get(sc_id), self.cmds.remove(cmd_id)) {
    (Some(sc), Some(c)) =>
      if sc.swapchain.end_frame(c.cmd) {
        (0 : Int32)
      } else {
        self.fail("Metal swapchain end_frame failed")
        (-1 : Int32)
      }
    _ => {
      self.fail("swapchain_end_frame: unknown Metal swapchain or command id")
      (-1 : Int32)
    }
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with swapchain_present_texture(
  self,
  sc_id,
  tex_id,
) {
  match (self.swaps.get(sc_id), self.textures.get(tex_id)) {
    (Some(sc), Some(tex)) =>
      if sc.swapchain.present_texture(tex.tex) {
        (0 : Int32)
      } else {
        self.fail("Metal swapchain present_texture failed")
        (-1 : Int32)
      }
    _ => {
      self.fail("swapchain_present_texture: unknown Metal swapchain or texture")
      (-1 : Int32)
    }
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with swapchain_readback(self, id) {
  match self.swaps.get(id) {
    Some(sc) => {
      let out = FixedArray::make(sc.width * sc.height * 4, (0 : Byte))
      if sc.swapchain.readback(out) {
        out
      } else {
        FixedArray::make(0, (0 : Byte))
      }
    }
    None => FixedArray::make(0, (0 : Byte))
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with swapchain_create_pipeline_desc(
  self,
  sc_id,
  desc,
) {
  match self.swaps.get(sc_id) {
    Some(sc) => {
      let d2 = if sc.has_depth && desc.depth_stencil is None {
        {
          ..desc,
          depth_stencil: Some(
            @types.DepthStencilState::new(
              depth_test=true,
              write=true,
              format=sc.depth_format,
            ),
          ),
        }
      } else {
        desc
      }
      self.create_graphics_pipeline_impl(
        sc.device,
        d2,
        default_color_format=@types.TextureFormat::BGRA8,
      )
    }
    None => {
      self.fail("swapchain_create_pipeline_desc: unknown Metal swapchain id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with swapchain_time(_self) {
  @win.time()
}

///|
pub impl @driver.RhiDriver for MetalDriver with swapchain_wait_events(
  _self,
  timeout_ms,
) {
  @win.wait_events(timeout_ms)
}

// ---- Buffers ----

///|
pub impl @driver.RhiDriver for MetalDriver with device_create_buffer_usage(
  self,
  dev_id,
  size,
  usage,
  location,
) {
  match self.devices.get(dev_id) {
    Some(state) => self.create_buffer_impl(state, size, usage, location)
    None => {
      self.fail("device_create_buffer_usage: unknown Metal device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with buffer_destroy(self, id) {
  match self.buffers.remove(id) {
    Some(b) => b.buffer.destroy()
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with buffer_size(self, id) {
  match self.buffers.get(id) {
    Some(b) => b.size
    None => (0 : Int32)
  }
}

fn MetalDriver::upload_bytes_impl(
  self : MetalDriver,
  id : UInt64,
  data : Bytes,
  offset : Int32,
  count : Int32,
) -> Int32 {
  match self.buffers.get(id) {
    Some(b) => {
      let n = if count < 0 || count > data.length() {
        data.length()
      } else {
        count
      }
      if b.buffer.upload(data, offset, n) {
        (0 : Int32)
      } else {
        self.fail("Metal buffer upload_bytes failed")
        (-1 : Int32)
      }
    }
    None => {
      self.fail("buffer_upload_bytes: unknown Metal buffer id")
      (-1 : Int32)
    }
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with buffer_upload_bytes(
  self,
  id,
  data,
  offset,
  count,
) {
  self.upload_bytes_impl(id, data, offset, count)
}

///|
pub impl @driver.RhiDriver for MetalDriver with buffer_upload_floats(
  self,
  id,
  data,
  offset,
  count,
) {
  match self.buffers.get(id) {
    Some(b) => {
      let n = if count < 0 || count > data.length() {
        data.length()
      } else {
        count
      }
      if b.buffer.upload_floats(data, offset, n) {
        (0 : Int32)
      } else {
        self.fail("Metal buffer upload_floats failed")
        (-1 : Int32)
      }
    }
    None => {
      self.fail("buffer_upload_floats: unknown Metal buffer id")
      (-1 : Int32)
    }
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with buffer_upload_uint32(
  self,
  id,
  data,
  offset,
  count,
) {
  let n = if count < 0 || count > data.length() { data.length() } else { count }
  let bytes = pack_uint32_le(data, n)
  self.upload_bytes_impl(id, bytes, offset, bytes.length())
}

///|
pub impl @driver.RhiDriver for MetalDriver with buffer_upload_uint16(
  self,
  id,
  data,
  offset,
  count,
) {
  let n = if count < 0 || count > data.length() { data.length() } else { count }
  let bytes = pack_uint16_le(data, n)
  self.upload_bytes_impl(id, bytes, offset, bytes.length())
}

///|
pub impl @driver.RhiDriver for MetalDriver with buffer_download(self, id, out) {
  match self.buffers.get(id) {
    Some(b) => {
      let buf = FixedArray::make(b.size, (0 : Byte))
      if b.buffer.download(buf, b.size) {
        if out.length() > 0 {
          out[0] = Bytes::from_array(buf[:])
        }
        (0 : Int32)
      } else {
        self.fail("Metal buffer download failed")
        (-1 : Int32)
      }
    }
    None => {
      self.fail("buffer_download: unknown Metal buffer id")
      (-1 : Int32)
    }
  }
}

// ---- Textures & Samplers ----

///|
pub impl @driver.RhiDriver for MetalDriver with device_create_texture_desc(
  self,
  dev_id,
  desc,
  data,
) {
  match self.devices.get(dev_id) {
    Some(state) => self.create_texture_impl(state, desc, data)
    None => {
      self.fail("device_create_texture_desc: unknown Metal device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with device_create_texture_mipmapped(
  self,
  dev_id,
  w,
  h,
  format,
  pixels,
) {
  match self.devices.get(dev_id) {
    Some(state) => self.create_texture_mipmapped_impl(state, w, h, format, pixels)
    None => {
      self.fail("device_create_texture_mipmapped: unknown Metal device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with device_create_texture_array(
  self,
  dev_id,
  w,
  h,
  layers,
  format,
  pixels,
) {
  match self.devices.get(dev_id) {
    Some(state) =>
      self.create_texture_array_impl(state, w, h, layers, format, pixels)
    None => {
      self.fail("device_create_texture_array: unknown Metal device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with device_create_cubemap(
  self,
  dev_id,
  size,
  format,
  faces,
) {
  match self.devices.get(dev_id) {
    Some(state) => self.create_cubemap_impl(state, size, format, faces)
    None => {
      self.fail("device_create_cubemap: unknown Metal device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with device_create_cubemap_mipmapped(
  self,
  dev_id,
  size,
  format,
  levels,
) {
  match self.devices.get(dev_id) {
    Some(state) => self.create_cubemap_mipmapped_impl(state, size, format, levels)
    None => {
      self.fail("device_create_cubemap_mipmapped: unknown Metal device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with texture_destroy(self, id) {
  match self.textures.remove(id) {
    Some(t) => t.tex.destroy()
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with texture_width(self, id) {
  match self.textures.get(id) {
    Some(t) => t.width
    None => (0 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with texture_height(self, id) {
  match self.textures.get(id) {
    Some(t) => t.height
    None => (0 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with texture_layers(self, id) {
  match self.textures.get(id) {
    Some(t) => t.layers
    None => (1 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with texture_mip_levels(self, id) {
  match self.textures.get(id) {
    Some(t) => t.mip_levels
    None => (1 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with texture_format(self, id) {
  match self.textures.get(id) {
    Some(t) => t.format
    None => @types.TextureFormat::RGBA8
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with texture_upload_subregion(
  self,
  tex_id,
  x,
  y,
  w,
  h,
  pixels,
  layer,
  mip,
) {
  match self.textures.get(tex_id) {
    Some(t) =>
      if t.tex.upload_region(x, y, w, h, layer, mip, pixels) {
        (0 : Int32)
      } else {
        self.fail("Metal texture_upload_subregion failed")
        (-1 : Int32)
      }
    None => {
      self.fail("texture_upload_subregion: unknown Metal texture id")
      (-1 : Int32)
    }
  }
}

fn MetalDriver::readback_mip_impl(
  self : MetalDriver,
  tex_id : UInt64,
  mip : Int32,
  out : FixedArray[FixedArray[Byte]],
) -> Int32 {
  match self.textures.get(tex_id) {
    Some(t) => {
      let mw = if (t.width >> mip) > 0 { t.width >> mip } else { 1 }
      let mh = if (t.height >> mip) > 0 { t.height >> mip } else { 1 }
      let bpp = mtl_format_bpp(t.format)
      let buf = FixedArray::make(mw * mh * bpp, (0 : Byte))
      if t.tex.readback(mip, 0, buf) {
        if out.length() > 0 {
          out[0] = buf
        }
        (0 : Int32)
      } else {
        self.fail("Metal texture readback failed")
        (-1 : Int32)
      }
    }
    None => {
      self.fail("texture_readback_mip: unknown Metal texture id")
      (-1 : Int32)
    }
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with texture_readback(
  self,
  tex_id,
  out,
) {
  self.readback_mip_impl(tex_id, 0, out)
}

///|
pub impl @driver.RhiDriver for MetalDriver with texture_readback_mip(
  self,
  tex_id,
  mip,
  out,
) {
  self.readback_mip_impl(tex_id, mip, out)
}

///|
pub impl @driver.RhiDriver for MetalDriver with device_create_sampler_desc(
  self,
  dev_id,
  desc,
) {
  match self.devices.get(dev_id) {
    Some(state) => self.create_sampler_impl(state, desc)
    None => {
      self.fail("device_create_sampler_desc: unknown Metal device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with sampler_destroy(self, id) {
  match self.samplers.remove(id) {
    Some(s) => s.sampler.destroy()
    None => ()
  }
}

// ---- Pipelines ----

///|
pub impl @driver.RhiDriver for MetalDriver with device_create_graphics_pipeline(
  self,
  dev_id,
  desc,
) {
  match self.devices.get(dev_id) {
    Some(state) => self.create_graphics_pipeline_impl(state.device, desc)
    None => {
      self.fail("device_create_graphics_pipeline: unknown Metal device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with device_create_compute_pipeline(
  self,
  dev_id,
  cs,
  uniform_slots,
  storage_slots,
  storage_image_slots,
  _accel_slots,
  _push_bytes,
) {
  match self.devices.get(dev_id) {
    Some(state) =>
      self.create_compute_pipeline_impl(
        state,
        cs,
        uniform_slots,
        storage_slots,
        storage_image_slots,
      )
    None => {
      self.fail("device_create_compute_pipeline: unknown Metal device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with device_create_compute_pipeline_auto(
  self,
  dev_id,
  cs,
) {
  match self.devices.get(dev_id) {
    Some(state) => self.create_compute_pipeline_impl(state, cs, 0, 0, 0)
    None => {
      self.fail("device_create_compute_pipeline_auto: unknown Metal device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with pipeline_destroy(self, id) {
  match self.pipelines.remove(id) {
    Some(p) =>
      match p.kind {
        MtlPipeKind::Graphics(rp, _, _, _, _, _) => rp.destroy()
        MtlPipeKind::Compute(cp, _, _, _) => cp.destroy()
      }
    None => ()
  }
}

// ---- Commands & Synchronization ----

///|
pub impl @driver.RhiDriver for MetalDriver with device_begin_commands(
  self,
  dev_id,
) {
  match self.devices.get(dev_id) {
    Some(state) =>
      match @mtl.CommandBuffer::begin(state.device) {
        Some(cmd) =>
          self.cmds.insert({ device: state.device, cmd, bound: None, error: None })
        None => {
          self.fail("Metal begin_commands failed")
          (0 : UInt64)
        }
      }
    None => {
      self.fail("device_begin_commands: unknown Metal device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with device_end_commands(
  self,
  _dev_id,
  cmd_id,
) {
  match self.cmds.remove(cmd_id) {
    Some(c) =>
      if c.cmd.end_wait() {
        (0 : Int32)
      } else {
        self.fail("Metal end_commands failed")
        (-1 : Int32)
      }
    None => {
      self.fail("device_end_commands: unknown Metal command buffer id")
      (-1 : Int32)
    }
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with device_submit_commands(
  self,
  _dev_id,
  cmd_id,
  fence_id,
) {
  match (self.cmds.remove(cmd_id), self.fences.get(fence_id)) {
    (Some(c), Some(f)) =>
      if c.cmd.submit_async(f.fence) {
        (0 : Int32)
      } else {
        self.fail("Metal submit_commands failed")
        (-1 : Int32)
      }
    (Some(c), None) =>
      if c.cmd.end_wait() {
        (0 : Int32)
      } else {
        self.fail("Metal submit_commands (sync fallback) failed")
        (-1 : Int32)
      }
    _ => {
      self.fail("device_submit_commands: unknown Metal command buffer id")
      (-1 : Int32)
    }
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with device_create_fence(
  self,
  _dev_id,
  signaled,
) {
  match @mtl.Fence::create(signaled) {
    Some(fence) => self.fences.insert({ fence, })
    None => {
      self.fail("Metal fence creation failed")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with fence_destroy(self, id) {
  match self.fences.remove(id) {
    Some(f) => f.fence.destroy()
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with fence_wait(self, id) {
  match self.fences.get(id) {
    Some(f) => f.fence.wait()
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with fence_reset(self, id) {
  match self.fences.get(id) {
    Some(f) => f.fence.reset()
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with command_buffer_first_error(
  self,
  id,
) {
  match self.cmds.get(id) {
    Some(c) => c.error
    None => None
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with command_buffer_frame_slot(
  _self,
  _id,
) {
  (0 : Int32)
}

///|
pub impl @driver.RhiDriver for MetalDriver with command_buffer_begin_render_pass(
  self,
  cmd_id,
  colors,
  depth,
) {
  let c = match self.cmds.get(cmd_id) {
    Some(x) => x
    None => {
      self.fail("begin_render_pass: unknown Metal command buffer id")
      return (-1 : Int32)
    }
  }
  let n = colors.length()
  let arr_n = if n > 0 { n } else { 1 }
  let c_texs = FixedArray::make(arr_n, (0 : UInt64))
  let r_texs = FixedArray::make(arr_n, (0 : UInt64))
  let c_loads = FixedArray::make(arr_n, (0 : Int32))
  let c_stores = FixedArray::make(arr_n, (0 : Int32))
  let c_rgba = FixedArray::make(arr_n * 4, (0.0 : Float))
  let c_layers = FixedArray::make(arr_n, (0 : Int32))
  let c_mips = FixedArray::make(arr_n, (0 : Int32))
  for i = 0; i < n; i = i + 1 {
    let rt = colors[i]
    let tex_raw = match self.textures.get(rt.texture) {
      Some(t) => t.tex.raw
      None => {
        self.fail("begin_render_pass: unknown color texture id")
        return (-1 : Int32)
      }
    }
    c_texs[i] = tex_raw
    r_texs[i] = match rt.resolve_texture {
      Some(rid) =>
        match self.textures.get(rid) {
          Some(t) => t.tex.raw
          None => (0 : UInt64)
        }
      None => (0 : UInt64)
    }
    c_loads[i] = mtl_load_op_code(rt.load_op)
    c_stores[i] = mtl_store_op_code(rt.store_op)
    c_rgba[i * 4 + 0] = rt.clear_color.r
    c_rgba[i * 4 + 1] = rt.clear_color.g
    c_rgba[i * 4 + 2] = rt.clear_color.b
    c_rgba[i * 4 + 3] = rt.clear_color.a
    c_layers[i] = (0 : Int32)
    c_mips[i] = (0 : Int32)
  }
  let depth_raw = if depth.texture != (0 : UInt64) {
    match self.textures.get(depth.texture) {
      Some(dt) => dt.tex.raw
      None => (0 : UInt64)
    }
  } else {
    (0 : UInt64)
  }
  if c.cmd.begin_render_pass(
    c_texs,
    r_texs,
    c_loads,
    c_stores,
    c_rgba,
    c_layers,
    c_mips,
    n,
    depth_raw,
    mtl_load_op_code(depth.load_op),
    mtl_store_op_code(depth.store_op),
    depth.clear_depth,
    mtl_load_op_code(depth.stencil_load_op),
    mtl_store_op_code(depth.stencil_store_op),
    depth.clear_stencil.reinterpret_as_uint(),
    0,
    0,
  ) {
    (0 : Int32)
  } else {
    self.fail("Metal begin_render_pass failed")
    (-1 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with command_buffer_end_render_pass(
  self,
  cmd_id,
) {
  match self.cmds.get(cmd_id) {
    Some(c) => c.cmd.end_render_pass()
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with command_buffer_begin_swapchain_pass(
  self,
  cmd_id,
  sc_id,
  load_op,
  clear,
) {
  match (self.cmds.get(cmd_id), self.swaps.get(sc_id)) {
    (Some(c), Some(sc)) => {
      let _ = c.cmd.begin_swapchain_pass(
        sc.swapchain,
        mtl_load_op_code(load_op),
        clear.r,
        clear.g,
        clear.b,
        clear.a,
      )
    }
    _ => ()
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with command_buffer_end_swapchain_pass(
  self,
  cmd_id,
) {
  match self.cmds.get(cmd_id) {
    Some(c) => c.cmd.end_render_pass()
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with command_buffer_bind_pipeline(
  self,
  cmd_id,
  pipe_id,
) {
  match (self.cmds.get(cmd_id), self.pipelines.get(pipe_id)) {
    (Some(c), Some(p)) => {
      c.bound = Some(p)
      match p.kind {
        MtlPipeKind::Graphics(rp, _, _, _, _, _) =>
          c.cmd.bind_render_pipeline(rp)
        MtlPipeKind::Compute(cp, _, _, _) => c.cmd.bind_compute_pipeline(cp)
      }
    }
    _ => ()
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with command_buffer_bind_vertex(
  self,
  cmd_id,
  slot,
  buf_id,
  offset,
) {
  match (self.cmds.get(cmd_id), self.buffers.get(buf_id)) {
    (Some(c), Some(b)) => c.cmd.bind_vertex(slot, b.buffer, offset)
    _ => ()
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with command_buffer_bind_index(
  self,
  cmd_id,
  buf_id,
  idx_type,
  offset,
) {
  match (self.cmds.get(cmd_id), self.buffers.get(buf_id)) {
    (Some(c), Some(b)) =>
      c.cmd.bind_index(
        b.buffer,
        idx_type == @types.IndexType::Uint32,
        offset,
      )
    _ => ()
  }
}

fn resolve_binding(regs : Array[Int], slot : Int) -> Int {
  if slot >= 0 && slot < regs.length() {
    regs[slot]
  } else {
    slot
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with command_buffer_bind_uniform(
  self,
  cmd_id,
  pipe_id,
  slot,
  buf_id,
  offset,
  _size,
) {
  match (self.cmds.get(cmd_id), self.pipelines.get(pipe_id), self.buffers.get(buf_id)) {
    (Some(c), Some(p), Some(b)) =>
      match p.kind {
        MtlPipeKind::Graphics(_, ubo_regs, _, _, _, _) =>
          c.cmd.bind_buffer(resolve_binding(ubo_regs, slot), b.buffer, offset, false)
        MtlPipeKind::Compute(_, ubo_regs, _, _) =>
          c.cmd.bind_buffer(resolve_binding(ubo_regs, slot), b.buffer, offset, true)
      }
    _ => ()
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with command_buffer_bind_texture(
  self,
  cmd_id,
  pipe_id,
  slot,
  tex_id,
  smp_id,
) {
  match (self.cmds.get(cmd_id), self.pipelines.get(pipe_id), self.textures.get(tex_id)) {
    (Some(c), Some(p), Some(t)) => {
      let smp_raw = match self.samplers.get(smp_id) {
        Some(s) => s.sampler.raw
        None => (0 : UInt64)
      }
      match p.kind {
        MtlPipeKind::Graphics(_, _, tex_regs, _, _, _) =>
          c.cmd.bind_texture(resolve_binding(tex_regs, slot), t.tex, smp_raw, false)
        MtlPipeKind::Compute(_, _, _, _) =>
          c.cmd.bind_texture(slot, t.tex, smp_raw, true)
      }
    }
    _ => ()
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with command_buffer_bind_storage(
  self,
  cmd_id,
  pipe_id,
  slot,
  buf_id,
  offset,
  _size,
) {
  match (self.cmds.get(cmd_id), self.pipelines.get(pipe_id), self.buffers.get(buf_id)) {
    (Some(c), Some(p), Some(b)) =>
      match p.kind {
        MtlPipeKind::Graphics(_, _, _, storage_regs, _, _) =>
          c.cmd.bind_buffer(
            resolve_binding(storage_regs, slot),
            b.buffer,
            offset,
            false,
          )
        MtlPipeKind::Compute(_, _, storage_regs, _) =>
          c.cmd.bind_buffer(
            resolve_binding(storage_regs, slot),
            b.buffer,
            offset,
            true,
          )
      }
    _ => ()
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with command_buffer_bind_storage_image(
  self,
  cmd_id,
  pipe_id,
  slot,
  tex_id,
) {
  match (self.cmds.get(cmd_id), self.pipelines.get(pipe_id), self.textures.get(tex_id)) {
    (Some(c), Some(p), Some(t)) =>
      match p.kind {
        MtlPipeKind::Graphics(_, _, _, _, rwtex_regs, _) =>
          c.cmd.bind_texture(
            resolve_binding(rwtex_regs, slot),
            t.tex,
            (0 : UInt64),
            false,
          )
        MtlPipeKind::Compute(_, _, _, rwtex_regs) =>
          c.cmd.bind_texture(
            resolve_binding(rwtex_regs, slot),
            t.tex,
            (0 : UInt64),
            true,
          )
      }
    _ => ()
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with command_buffer_bind_bindless_heap(
  self,
  cmd_id,
  pipe_id,
  heap_id,
  _set_index,
) {
  match (self.cmds.get(cmd_id), self.pipelines.get(pipe_id), self.bindless.get(heap_id)) {
    (Some(c), Some(p), Some(h)) => {
      let is_comp = match p.kind {
        MtlPipeKind::Compute(_, _, _, _) => true
        MtlPipeKind::Graphics(_, _, _, _, _, _) => false
      }
      c.cmd.bind_bindless(h.heap, is_comp)
    }
    _ => ()
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with command_buffer_set_viewport(
  self,
  cmd_id,
  x,
  y,
  w,
  h,
) {
  match self.cmds.get(cmd_id) {
    Some(c) => c.cmd.set_viewport(x, y, w, h)
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with command_buffer_set_scissor(
  self,
  cmd_id,
  x,
  y,
  w,
  h,
) {
  match self.cmds.get(cmd_id) {
    Some(c) => c.cmd.set_scissor(x, y, w, h)
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with command_buffer_set_stencil_reference(
  self,
  cmd_id,
  ref_val,
) {
  match self.cmds.get(cmd_id) {
    Some(c) => c.cmd.set_stencil_reference(ref_val)
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with command_buffer_push_constants_bytes(
  self,
  cmd_id,
  pipe_id,
  data,
  size,
) {
  match (self.cmds.get(cmd_id), self.pipelines.get(pipe_id)) {
    (Some(c), Some(p)) => {
      let is_comp = match p.kind {
        MtlPipeKind::Compute(_, _, _, _) => true
        MtlPipeKind::Graphics(_, _, _, _, _, _) => false
      }
      let n = if size > 0 && size <= data.length() { size } else { data.length() }
      c.cmd.push_constants(data, n, is_comp)
    }
    _ => ()
  }
}

fn MetalDriver::push_constants_floats_impl(
  self : MetalDriver,
  cmd_id : UInt64,
  pipe_id : UInt64,
  data : FixedArray[Float],
  count : Int32,
) -> Unit {
  match (self.cmds.get(cmd_id), self.pipelines.get(pipe_id)) {
    (Some(c), Some(p)) => {
      let is_comp = match p.kind {
        MtlPipeKind::Compute(_, _, _, _) => true
        MtlPipeKind::Graphics(_, _, _, _, _, _) => false
      }
      let n = if count > 0 && count <= data.length() {
        count
      } else {
        data.length()
      }
      c.cmd.push_constants_floats(data, n, is_comp)
    }
    _ => ()
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with command_buffer_push_constants_floats(
  self,
  cmd_id,
  pipe_id,
  data,
  count,
) {
  self.push_constants_floats_impl(cmd_id, pipe_id, data, count)
}

///|
pub impl @driver.RhiDriver for MetalDriver with command_buffer_push_constants_mat4(
  self,
  cmd_id,
  pipe_id,
  mat,
  _size,
) {
  self.push_constants_floats_impl(cmd_id, pipe_id, mat.to_cols_array(), 16)
}

///|
pub impl @driver.RhiDriver for MetalDriver with command_buffer_draw(
  self,
  cmd_id,
  vertex_count,
  instance_count,
) {
  match self.cmds.get(cmd_id) {
    Some(c) => c.cmd.draw(vertex_count, instance_count, 0, 0)
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with command_buffer_draw_instanced(
  self,
  cmd_id,
  vertex_count,
  instance_count,
  first_vertex,
  first_instance,
) {
  match self.cmds.get(cmd_id) {
    Some(c) => c.cmd.draw(vertex_count, instance_count, first_vertex, first_instance)
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with command_buffer_draw_indexed(
  self,
  cmd_id,
  index_count,
  instance_count,
) {
  match self.cmds.get(cmd_id) {
    Some(c) => c.cmd.draw_indexed(index_count, instance_count, 0, 0, 0)
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with command_buffer_draw_indexed_full(
  self,
  cmd_id,
  index_count,
  instance_count,
  first_index,
  vertex_offset,
  first_instance,
) {
  match self.cmds.get(cmd_id) {
    Some(c) =>
      c.cmd.draw_indexed(
        index_count,
        instance_count,
        first_index,
        vertex_offset,
        first_instance,
      )
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with command_buffer_draw_indirect(
  self,
  cmd_id,
  buf_id,
  offset,
  draw_count,
  stride,
) {
  match (self.cmds.get(cmd_id), self.buffers.get(buf_id)) {
    (Some(c), Some(b)) => c.cmd.draw_indirect(b.buffer, offset, draw_count, stride)
    _ => ()
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with command_buffer_draw_indexed_indirect(
  self,
  cmd_id,
  buf_id,
  offset,
  draw_count,
  stride,
) {
  match (self.cmds.get(cmd_id), self.buffers.get(buf_id)) {
    (Some(c), Some(b)) =>
      c.cmd.draw_indexed_indirect(b.buffer, offset, draw_count, stride)
    _ => ()
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with command_buffer_draw_indirect_count(
  self,
  cmd_id,
  buf_id,
  count_buf_id,
  max_draws,
  offset,
  count_offset,
  stride,
) {
  match (self.cmds.get(cmd_id), self.buffers.get(buf_id), self.buffers.get(count_buf_id)) {
    (Some(c), Some(b), Some(cb)) =>
      c.cmd.draw_indirect_count(
        b.buffer,
        cb.buffer,
        offset,
        count_offset,
        max_draws,
        stride,
      )
    _ => ()
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with command_buffer_draw_indexed_indirect_count(
  self,
  cmd_id,
  buf_id,
  count_buf_id,
  max_draws,
  offset,
  count_offset,
  stride,
) {
  match (self.cmds.get(cmd_id), self.buffers.get(buf_id), self.buffers.get(count_buf_id)) {
    (Some(c), Some(b), Some(cb)) =>
      c.cmd.draw_indexed_indirect_count(
        b.buffer,
        cb.buffer,
        offset,
        count_offset,
        max_draws,
        stride,
      )
    _ => ()
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with command_buffer_dispatch(
  self,
  cmd_id,
  gx,
  gy,
  gz,
) {
  match self.cmds.get(cmd_id) {
    Some(c) => c.cmd.dispatch(gx, gy, gz)
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with command_buffer_dispatch_indirect(
  self,
  cmd_id,
  buf_id,
  offset,
) {
  match (self.cmds.get(cmd_id), self.buffers.get(buf_id)) {
    (Some(c), Some(b)) => c.cmd.dispatch_indirect(b.buffer, offset)
    _ => ()
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with command_buffer_copy_buffer(
  self,
  cmd_id,
  src_id,
  dst_id,
  bytes,
) {
  match (self.cmds.get(cmd_id), self.buffers.get(src_id), self.buffers.get(dst_id)) {
    (Some(c), Some(s), Some(d)) => c.cmd.copy_buffer(s.buffer, d.buffer, bytes)
    _ => ()
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with command_buffer_blit_texture(
  self,
  cmd_id,
  src_id,
  dst_id,
  filter,
) {
  match (self.cmds.get(cmd_id), self.textures.get(src_id), self.textures.get(dst_id)) {
    (Some(c), Some(s), Some(d)) => {
      let _ = c.cmd.blit_texture(s.tex, d.tex, filter == @types.Filter::Linear)
    }
    _ => ()
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with command_buffer_blit_to_swapchain(
  self,
  cmd_id,
  src_id,
  sc_id,
) {
  match (self.cmds.get(cmd_id), self.textures.get(src_id), self.swaps.get(sc_id)) {
    (Some(c), Some(s), Some(sc)) => {
      let _ = c.cmd.blit_to_swapchain(s.tex, sc.swapchain)
    }
    _ => ()
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with command_buffer_transition_for_sampling(
  _self,
  _cmd_id,
  _tex_id,
) {
  ()
}

///|
pub impl @driver.RhiDriver for MetalDriver with command_buffer_transition_for_compute(
  _self,
  _cmd_id,
  _tex_id,
) {
  ()
}

///|
pub impl @driver.RhiDriver for MetalDriver with command_buffer_barrier(
  self,
  cmd_id,
) {
  match self.cmds.get(cmd_id) {
    Some(c) => c.cmd.barrier()
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with command_buffer_reset_timestamps(
  _self,
  _cmd_id,
  _pool_id,
) {
  ()
}

///|
pub impl @driver.RhiDriver for MetalDriver with command_buffer_write_timestamp(
  self,
  cmd_id,
  pool_id,
  index,
  is_end,
) {
  match (self.cmds.get(cmd_id), self.timestamps.get(pool_id)) {
    (Some(c), Some(tp)) => c.cmd.write_timestamp(tp.pool, index, is_end)
    _ => ()
  }
}

// ---- Timestamps & Bindless ----

///|
pub impl @driver.RhiDriver for MetalDriver with device_create_timestamp_pool(
  self,
  _dev_id,
  count,
) {
  match @mtl.TimestampPool::create(count) {
    Some(pool) => self.timestamps.insert({ pool, count })
    None => {
      self.fail("Metal timestamp pool creation failed")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with timestamp_pool_destroy(self, id) {
  match self.timestamps.remove(id) {
    Some(tp) => tp.pool.destroy()
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with timestamp_pool_resolve_ns(
  self,
  id,
  out,
) {
  match self.timestamps.get(id) {
    Some(tp) => {
      let arr = FixedArray::make(tp.count, 0.0)
      tp.pool.read(arr)
      if out.length() > 0 {
        out[0] = arr
      }
      (0 : Int32)
    }
    None => (-1 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with timestamp_pool_elapsed_ms(
  self,
  id,
  start_idx,
  end_idx,
  out,
) {
  match self.timestamps.get(id) {
    Some(tp) => {
      let arr = FixedArray::make(tp.count, 0.0)
      tp.pool.read(arr)
      let t0 = if start_idx >= 0 && start_idx < tp.count { arr[start_idx] } else { 0.0 }
      let t1 = if end_idx >= 0 && end_idx < tp.count { arr[end_idx] } else { 0.0 }
      let ms = if t1 > t0 { (t1 - t0) / 1000000.0 } else { 0.0 }
      if out.length() > 0 {
        out[0] = ms
      }
      (0 : Int32)
    }
    None => (-1 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with device_create_bindless_heap(
  self,
  dev_id,
  capacity,
) {
  match self.devices.get(dev_id) {
    Some(state) =>
      match @mtl.BindlessHeap::create(state.device, capacity) {
        Some(heap) => self.bindless.insert({ heap, })
        None => {
          self.fail("Metal bindless heap creation failed")
          (0 : UInt64)
        }
      }
    None => {
      self.fail("device_create_bindless_heap: unknown Metal device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with bindless_heap_destroy(self, id) {
  match self.bindless.remove(id) {
    Some(h) => h.heap.destroy()
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with bindless_heap_register_texture(
  self,
  heap_id,
  tex_id,
  smp_id,
  out_slot,
) {
  match (self.bindless.get(heap_id), self.textures.get(tex_id), self.samplers.get(smp_id)) {
    (Some(h), Some(t), Some(s)) => {
      let slot = h.heap.register_texture(t.tex, s.sampler)
      if slot < 0 {
        self.fail("Metal bindless heap is full")
        return (-1 : Int32)
      }
      if out_slot.length() > 0 {
        out_slot[0] = slot
      }
      (0 : Int32)
    }
    _ => {
      self.fail("bindless_heap_register_texture: unknown Metal heap/texture/sampler")
      (-1 : Int32)
    }
  }
}

///|
pub impl @driver.RhiDriver for MetalDriver with bindless_heap_unregister_texture(
  self,
  heap_id,
  slot,
) {
  match self.bindless.get(heap_id) {
    Some(h) => h.heap.unregister_texture(slot)
    None => ()
  }
}
