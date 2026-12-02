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
  self.destroy_device_impl(id)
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

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with device_raytracing_tier(
  _self,
  _id,
) {
  // WebGPU core does not standardize hardware ray queries.
  (0 : Int32)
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
pub impl @driver.RhiDriver for WgpuNativeDriver with swapchain_present_texture(
  self,
  sc_id,
  tex_id,
) {
  match (self.swaps.get(sc_id), self.textures.get(tex_id)) {
    (Some(sc), Some(tex)) => self.present_texture_impl(sc, tex)
    _ => {
      self.fail("swapchain_present_texture: unknown WebGPU swapchain or texture id")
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

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with buffer_upload_mat4(
  self,
  id,
  value,
  offset,
) {
  @driver.RhiDriver::buffer_upload_floats(
    self,
    id,
    value.to_cols_array(),
    offset,
    16,
  )
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with buffer_download(
  self,
  id,
  out,
) {
  match self.buffers.get(id) {
    Some(b) => self.download_buffer_impl(b, out)
    None => {
      self.fail("buffer_download: unknown WebGPU buffer id")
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
pub impl @driver.RhiDriver for WgpuNativeDriver with device_create_texture_mipmapped(
  self,
  dev_id,
  width,
  height,
  format,
  pixels,
) {
  match self.devices.get(dev_id) {
    Some(dev) => {
      let desc = @types.TextureDesc::new(
        width,
        height,
        format,
        usage=@types.TextureUsage::sampled()
          .combine(@types.TextureUsage::copy_dst())
          .combine(@types.TextureUsage::copy_src()),
        mip_levels=0,
      )
      self.create_texture_impl(dev, desc, pixels)
    }
    None => {
      self.fail("create_texture_mipmapped: unknown WebGPU device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with device_create_texture_array(
  self,
  dev_id,
  width,
  height,
  layers,
  format,
  pixels,
) {
  match self.devices.get(dev_id) {
    Some(dev) => {
      let desc = @types.TextureDesc::new(
        width,
        height,
        format,
        usage=@types.TextureUsage::sampled()
          .combine(@types.TextureUsage::copy_dst())
          .combine(@types.TextureUsage::copy_src()),
        dimension=@types.TextureDimension::D2Array(layers),
      )
      self.create_texture_impl(dev, desc, pixels)
    }
    None => {
      self.fail("create_texture_array: unknown WebGPU device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with device_create_cubemap(
  self,
  dev_id,
  size,
  format,
  faces,
) {
  match self.devices.get(dev_id) {
    Some(dev) => self.create_cubemap_impl(dev, size, format, faces)
    None => {
      self.fail("create_cubemap: unknown WebGPU device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with device_create_cubemap_mipmapped(
  self,
  dev_id,
  size,
  format,
  levels,
) {
  match self.devices.get(dev_id) {
    Some(dev) => self.create_cubemap_mipmapped_impl(dev, size, format, levels)
    None => {
      self.fail("create_cubemap_mipmapped: unknown WebGPU device id")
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
pub impl @driver.RhiDriver for WgpuNativeDriver with texture_layers(self, id) {
  match self.textures.get(id) {
    Some(t) => t.layers
    None => (1 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with texture_mip_levels(
  self,
  id,
) {
  match self.textures.get(id) {
    Some(t) => t.mip_levels
    None => (1 : Int32)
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
pub impl @driver.RhiDriver for WgpuNativeDriver with texture_upload_subregion(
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
    Some(t) =>
      try {
        t.tex.write_subregion(
          x,
          y,
          w,
          h,
          pixels,
          mip_level=mip,
          array_layer=layer,
        )
        (0 : Int32)
      } catch {
        e => {
          self.fail(wgpu_error_text("uploading WebGPU texture subregion", e))
          (-1 : Int32)
        }
      }
    None => {
      self.fail("texture_upload_subregion: unknown WebGPU texture id")
      (-1 : Int32)
    }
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
      match self.readback_texture_mip_impl(t, 0) {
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
pub impl @driver.RhiDriver for WgpuNativeDriver with texture_readback_mip(
  self,
  id,
  mip,
  out,
) {
  match self.textures.get(id) {
    Some(t) =>
      match self.readback_texture_mip_impl(t, mip) {
        Some(px) => {
          if out.length() > 0 {
            out[0] = px
          }
          (0 : Int32)
        }
        None => (-1 : Int32)
      }
    None => {
      self.fail("texture_readback_mip: unknown WebGPU texture id")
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
pub impl @driver.RhiDriver for WgpuNativeDriver with device_create_compute_pipeline(
  self,
  dev_id,
  code,
  _u,
  _s,
  _si,
  _a,
  push_size,
) {
  match self.devices.get(dev_id) {
    Some(dev) => self.create_compute_pipeline_impl(dev, code, push_size)
    None => {
      self.fail("create_compute_pipeline: unknown WebGPU device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with device_create_compute_pipeline_auto(
  self,
  dev_id,
  code,
) {
  match self.devices.get(dev_id) {
    Some(dev) => self.create_compute_pipeline_impl(dev, code, 0)
    None => {
      self.fail("create_compute_pipeline_auto: unknown WebGPU device id")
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

// ---- Commands & Synchronization ----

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
    Some(c) => self.finish_commands_impl(c, (0 : UInt64))
    None => {
      self.fail("end_commands: unknown WebGPU command id")
      (-1 : Int32)
    }
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with device_submit_commands(
  self,
  _dev_id,
  cmd_id,
  fence_id,
) {
  match self.cmds.remove(cmd_id) {
    Some(c) => self.finish_commands_impl(c, fence_id)
    None => {
      self.fail("submit_commands: unknown WebGPU command id")
      (-1 : Int32)
    }
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with device_create_fence(
  self,
  dev_id,
  signaled,
) {
  match self.devices.get(dev_id) {
    Some(dev) => self.fences.insert({ device: dev.device, signaled })
    None => {
      self.fail("create_fence: unknown WebGPU device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with fence_destroy(self, id) {
  let _ = self.fences.remove(id)
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with fence_wait(self, id) {
  match self.fences.get(id) {
    Some(f) =>
      if !f.signaled {
        let _ = f.device.wait_idle()
        f.signaled = true
      }
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with fence_reset(self, id) {
  match self.fences.get(id) {
    Some(f) => f.signaled = false
    None => ()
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
  if colors.length() == 0 && depth.texture == (0 : UInt64) {
    self.fail("begin_render_pass: at least one colour or depth target is required")
    return (-1 : Int32)
  }
  let color_atts : Array[@wgpu.ColorAttachmentDesc] = []
  for color in colors {
    let target = match self.textures.get(color.texture) {
      Some(t) => t.tex
      None => {
        self.fail("begin_render_pass: unknown WebGPU colour texture")
        return (-1 : Int32)
      }
    }
    let resolve : @wgpu.Texture? = match color.resolve_texture {
      Some(rid) =>
        match self.textures.get(rid) {
          Some(t) => Some(t.tex)
          None => None
        }
      None => None
    }
    color_atts.push(
      {
        texture: target,
        resolve,
        load_op: @wgpu_common.to_wgpu_load_op(color.load_op),
        store_op: @wgpu_common.to_wgpu_store_op(color.store_op),
        r: color.clear_color.r.to_double(),
        g: color.clear_color.g.to_double(),
        b: color.clear_color.b.to_double(),
        a: color.clear_color.a.to_double(),
        mip_level: 0,
        array_layer: 0,
      },
    )
  }
  let depth_att : @wgpu.DepthAttachmentDesc? = if depth.texture == (0 : UInt64) {
    None
  } else {
    match self.textures.get(depth.texture) {
      Some(t) =>
        Some(
          {
            texture: t.tex,
            depth_load_op: @wgpu_common.to_wgpu_load_op(depth.load_op),
            depth_store_op: @wgpu_common.to_wgpu_store_op(depth.store_op),
            depth_clear: depth.clear_depth.to_double(),
            stencil_load_op: @wgpu_common.to_wgpu_load_op(depth.stencil_load_op),
            stencil_store_op: @wgpu_common.to_wgpu_store_op(
              depth.stencil_store_op,
            ),
            stencil_clear: depth.clear_stencil,
            mip_level: 0,
          },
        )
      None => {
        self.fail("begin_render_pass: unknown WebGPU depth texture")
        return (-1 : Int32)
      }
    }
  }
  if self.begin_pass_ex_impl(c, color_atts, depth_att) {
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
      let att : @wgpu.ColorAttachmentDesc = {
        texture: target,
        resolve: None,
        load_op: @wgpu_common.to_wgpu_load_op(load_op),
        store_op: @wgpu.StoreOp::Store,
        r: clear_color.r.to_double(),
        g: clear_color.g.to_double(),
        b: clear_color.b.to_double(),
        a: clear_color.a.to_double(),
        mip_level: 0,
        array_layer: 0,
      }
      let depth_att : @wgpu.DepthAttachmentDesc? = match depth_tex {
        Some(dt) =>
          Some(
            {
              texture: dt,
              depth_load_op: @wgpu.LoadOp::Clear,
              depth_store_op: @wgpu.StoreOp::Store,
              depth_clear: 1.0,
              stencil_load_op: @wgpu.LoadOp::Clear,
              stencil_store_op: @wgpu.StoreOp::Discard,
              stencil_clear: 0,
              mip_level: 0,
            },
          )
        None => None
      }
      if !self.begin_pass_ex_impl(c, [att], depth_att) {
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
    (Some(c), Some(pipe)) =>
      if pipe.is_compute {
        if c.in_pass {
          cmd_record_error(c, "cannot bind a compute pipeline inside a render pass")
          return
        }
        c.cbound = Some(pipe)
        if c.cbound_id != pipe_id {
          c.cbound_id = pipe_id
          c.cbinds_dirty = true
        }
        if c.in_compute {
          match c.list {
            Some(list) => list.set_compute_pipeline(pipe.pipe)
            None => cmd_record_error(c, "binding a compute pipeline after submission")
          }
        }
      } else {
        match c.list {
          Some(list) => list.set_pipeline(pipe.pipe)
          None => cmd_record_error(c, "binding a pipeline after submission")
        }
        c.bound = Some(pipe)
        if c.bound_id != pipe_id {
          c.bound_id = pipe_id
          c.rbinds_dirty = true
        }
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
      if slot < 0 {
        cmd_record_error(c, "binding a vertex buffer to a negative slot")
        return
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
      let fmt = @wgpu_common.to_wgpu_index_format(index_type)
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
      let binding = if slot >= 0 && slot < pipe.plan.uniform_bindings.length() {
        pipe.plan.uniform_bindings[slot]
      } else if pipe.is_compute && pipe.declared_bindings.contains(slot) {
        slot
      } else {
        cmd_record_error(
          c,
          "binding a uniform to a slot (\{slot}) the pipeline does not declare",
        )
        return
      }
      let entry = @wgpu.BindEntry::uniform(binding, buf.buffer, offset~, size~)
      if pipe.is_compute {
        c.cbinds[binding] = entry
        c.cbinds_dirty = true
      } else {
        c.rbinds[binding] = entry
        c.rbinds_dirty = true
      }
    }
    _ => self.fail("bind_uniform: unknown WebGPU command, pipeline or buffer id")
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with command_buffer_bind_storage(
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
      let binding = if slot >= 0 && slot < pipe.storage_bindings.length() {
        pipe.storage_bindings[slot]
      } else if pipe.is_compute && pipe.declared_bindings.contains(slot) {
        slot
      } else {
        cmd_record_error(
          c,
          "binding a storage buffer to a slot (\{slot}) the pipeline does not declare",
        )
        return
      }
      let entry = @wgpu.BindEntry::uniform(binding, buf.buffer, offset~, size~)
      if pipe.is_compute {
        c.cbinds[binding] = entry
        c.cbinds_dirty = true
      } else {
        c.rbinds[binding] = entry
        c.rbinds_dirty = true
      }
    }
    _ => self.fail("bind_storage: unknown WebGPU command, pipeline or buffer id")
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with command_buffer_bind_storage_image(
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
    (Some(c), Some(pipe), Some(tex)) => {
      let binding = if slot >= 0 && slot < pipe.storage_image_bindings.length() {
        pipe.storage_image_bindings[slot]
      } else if pipe.is_compute && pipe.declared_bindings.contains(slot) {
        slot
      } else {
        cmd_record_error(
          c,
          "binding a storage image to a slot (\{slot}) the pipeline does not declare",
        )
        return
      }
      let entry = @wgpu.BindEntry::texture(binding, tex.tex)
      if pipe.is_compute {
        c.cbinds[binding] = entry
        c.cbinds_dirty = true
      } else {
        c.rbinds[binding] = entry
        c.rbinds_dirty = true
      }
    }
    _ =>
      self.fail(
        "bind_storage_image: unknown WebGPU command, pipeline or texture id",
      )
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
  ) {
    (Some(c), Some(pipe), Some(tex)) => {
      let tex_binding = if slot >= 0 &&
        slot < pipe.plan.texture_bindings.length() {
        pipe.plan.texture_bindings[slot]
      } else if pipe.is_compute && pipe.declared_bindings.contains(slot) {
        slot
      } else {
        cmd_record_error(
          c,
          "binding a texture to a slot (\{slot}) the pipeline does not declare",
        )
        return
      }
      let samp : @wgpu.Sampler? = if samp_id != (0 : UInt64) {
        match self.samplers.get(samp_id) {
          Some(s) => Some(s.sampler)
          None => {
            cmd_record_error(c, "bind_texture: unknown WebGPU sampler id")
            return
          }
        }
      } else {
        self.ensure_default_sampler(c.dev)
      }
      let samp_binding = @wgpu_common.resolve_sampler_binding(
        pipe.plan,
        tex_binding,
      )
      if pipe.is_compute {
        c.cbinds[tex_binding] = @wgpu.BindEntry::texture(tex_binding, tex.tex)
        match samp {
          Some(s) =>
            if pipe.declared_bindings.contains(samp_binding) {
              c.cbinds[samp_binding] = @wgpu.BindEntry::sampler(samp_binding, s)
            }
          None => ()
        }
        c.cbinds_dirty = true
      } else {
        c.rbinds[tex_binding] = @wgpu.BindEntry::texture(tex_binding, tex.tex)
        match samp {
          Some(s) =>
            if pipe.declared_bindings.contains(samp_binding) {
              c.rbinds[samp_binding] = @wgpu.BindEntry::sampler(samp_binding, s)
            }
          None => ()
        }
        c.rbinds_dirty = true
      }
    }
    _ =>
      self.fail(
        "bind_texture: unknown WebGPU command, pipeline or texture id",
      )
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with command_buffer_bind_bindless_heap(
  self,
  cmd_id,
  _pipe_id,
  heap_id,
  _set_index,
) {
  match (self.cmds.get(cmd_id), self.bindless.get(heap_id)) {
    (Some(c), Some(bh)) => {
      // Ignore `set_index` (2d passes 1, 3d passes 0); WebGPU bindless heap
      // always lives at `@group(1)` on pipelines that declare it.
      c.pending_bindless = Some((bh.heap, 1))
    }
    _ => self.fail("bind_bindless_heap: unknown WebGPU command or heap id")
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with command_buffer_set_viewport(
  self,
  cmd_id,
  x,
  y,
  w,
  h,
) {
  match self.cmds.get(cmd_id) {
    Some(c) =>
      match c.list {
        Some(list) => list.set_viewport(x, y, w, h)
        None => ()
      }
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with command_buffer_set_scissor(
  self,
  cmd_id,
  x,
  y,
  w,
  h,
) {
  match self.cmds.get(cmd_id) {
    Some(c) =>
      match c.list {
        Some(list) => list.set_scissor(x, y, w, h)
        None => ()
      }
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with command_buffer_set_stencil_reference(
  self,
  cmd_id,
  reference,
) {
  match self.cmds.get(cmd_id) {
    Some(c) =>
      match c.list {
        Some(list) => list.set_stencil_reference(reference)
        None => ()
      }
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with command_buffer_push_constants_bytes(
  self,
  cmd_id,
  pipe_id,
  data,
  offset,
) {
  match (self.cmds.get(cmd_id), self.pipelines.get(pipe_id)) {
    (Some(c), Some(pipe)) => push_constants_impl(c, pipe, data, None, offset)
    _ => self.fail("push_constants_bytes: unknown WebGPU command or pipeline id")
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with command_buffer_push_constants_floats(
  self,
  cmd_id,
  pipe_id,
  data,
  offset,
) {
  match (self.cmds.get(cmd_id), self.pipelines.get(pipe_id)) {
    (Some(c), Some(pipe)) =>
      push_constants_impl(c, pipe, b"", Some(data), offset)
    _ =>
      self.fail("push_constants_floats: unknown WebGPU command or pipeline id")
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with command_buffer_push_constants_mat4(
  self,
  cmd_id,
  pipe_id,
  value,
  offset,
) {
  @driver.RhiDriver::command_buffer_push_constants_floats(
    self,
    cmd_id,
    pipe_id,
    value.to_cols_array(),
    offset,
  )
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
      flush_render_bindings(c)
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
  first_vertex,
  first_instance,
) {
  match self.cmds.get(cmd_id) {
    Some(c) => {
      if c.bound is None {
        cmd_record_error(c, "draw_instanced: no pipeline is bound")
        return
      }
      flush_render_bindings(c)
      match c.list {
        Some(list) =>
          list.draw(vertices, instances~, first_vertex~, first_instance~)
        None => cmd_record_error(c, "draw_instanced after submission")
      }
    }
    None => self.fail("draw_instanced: unknown WebGPU command id")
  }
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
      flush_render_bindings(c)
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

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with command_buffer_draw_indirect(
  self,
  cmd_id,
  buf_id,
  draw_count,
  offset,
  stride,
) {
  match (self.cmds.get(cmd_id), self.buffers.get(buf_id)) {
    (Some(c), Some(buf)) => {
      if c.bound is None {
        cmd_record_error(c, "draw_indirect: no pipeline is bound")
        return
      }
      flush_render_bindings(c)
      match c.list {
        Some(list) => list.draw_indirect(buf.buffer, offset, draw_count~, stride~)
        None => cmd_record_error(c, "draw_indirect after submission")
      }
    }
    _ => self.fail("draw_indirect: unknown WebGPU command or buffer id")
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with command_buffer_draw_indexed_indirect(
  self,
  cmd_id,
  buf_id,
  draw_count,
  offset,
  stride,
) {
  match (self.cmds.get(cmd_id), self.buffers.get(buf_id)) {
    (Some(c), Some(buf)) => {
      if c.bound is None {
        cmd_record_error(c, "draw_indexed_indirect: no pipeline is bound")
        return
      }
      flush_render_bindings(c)
      match c.list {
        Some(list) =>
          list.draw_indexed_indirect(buf.buffer, offset, draw_count~, stride~)
        None => cmd_record_error(c, "draw_indexed_indirect after submission")
      }
    }
    _ => self.fail("draw_indexed_indirect: unknown WebGPU command or buffer id")
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with command_buffer_draw_indirect_count(
  self,
  cmd_id,
  buf_id,
  count_buf_id,
  max_count,
  offset,
  count_offset,
  stride,
) {
  match (
    self.cmds.get(cmd_id),
    self.buffers.get(buf_id),
    self.buffers.get(count_buf_id),
  ) {
    (Some(c), Some(buf), Some(cbuf)) => {
      if c.bound is None {
        cmd_record_error(c, "draw_indirect_count: no pipeline is bound")
        return
      }
      flush_render_bindings(c)
      match c.list {
        Some(list) =>
          list.draw_indirect_count(
            buf.buffer,
            offset,
            cbuf.buffer,
            count_offset,
            max_count,
            stride~,
          )
        None => cmd_record_error(c, "draw_indirect_count after submission")
      }
    }
    _ => self.fail("draw_indirect_count: unknown WebGPU command or buffer id")
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with command_buffer_draw_indexed_indirect_count(
  self,
  cmd_id,
  buf_id,
  count_buf_id,
  max_count,
  offset,
  count_offset,
  stride,
) {
  match (
    self.cmds.get(cmd_id),
    self.buffers.get(buf_id),
    self.buffers.get(count_buf_id),
  ) {
    (Some(c), Some(buf), Some(cbuf)) => {
      if c.bound is None {
        cmd_record_error(c, "draw_indexed_indirect_count: no pipeline is bound")
        return
      }
      flush_render_bindings(c)
      match c.list {
        Some(list) =>
          list.draw_indexed_indirect_count(
            buf.buffer,
            offset,
            cbuf.buffer,
            count_offset,
            max_count,
            stride~,
          )
        None =>
          cmd_record_error(c, "draw_indexed_indirect_count after submission")
      }
    }
    _ =>
      self.fail(
        "draw_indexed_indirect_count: unknown WebGPU command or buffer id",
      )
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with command_buffer_dispatch(
  self,
  cmd_id,
  x,
  y,
  z,
) {
  match self.cmds.get(cmd_id) {
    Some(c) => {
      if !flush_compute_bindings(c) {
        return
      }
      match c.list {
        Some(list) => list.dispatch(x, y, z)
        None => cmd_record_error(c, "dispatch after submission")
      }
    }
    None => self.fail("dispatch: unknown WebGPU command id")
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with command_buffer_dispatch_indirect(
  self,
  cmd_id,
  buf_id,
  offset,
) {
  match (self.cmds.get(cmd_id), self.buffers.get(buf_id)) {
    (Some(c), Some(buf)) => {
      if !flush_compute_bindings(c) {
        return
      }
      match c.list {
        Some(list) => list.dispatch_indirect(buf.buffer, offset)
        None => cmd_record_error(c, "dispatch_indirect after submission")
      }
    }
    _ => self.fail("dispatch_indirect: unknown WebGPU command or buffer id")
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with command_buffer_copy_buffer(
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
    (Some(c), Some(src), Some(dst)) => {
      if c.in_pass {
        cmd_record_error(c, "copy_buffer: cannot copy while a render pass is open")
        return
      }
      close_compute_pass(c)
      match c.list {
        Some(list) =>
          try {
            list.copy_buffer(src.buffer, dst.buffer, size)
          } catch {
            e =>
              cmd_record_error(
                c,
                wgpu_error_text("copying WebGPU buffer", e),
              )
          }
        None => cmd_record_error(c, "copy_buffer after submission")
      }
    }
    _ => self.fail("copy_buffer: unknown WebGPU command or buffer id")
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with command_buffer_blit_texture(
  self,
  cmd_id,
  src_id,
  dst_id,
  filter,
) {
  match (
    self.cmds.get(cmd_id),
    self.textures.get(src_id),
    self.textures.get(dst_id),
  ) {
    (Some(c), Some(src), Some(dst)) =>
      self.blit_resample_impl(c, src.tex, dst.tex, dst.format, filter)
    _ => self.fail("blit_texture: unknown WebGPU command or texture id")
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with command_buffer_blit_to_swapchain(
  self,
  cmd_id,
  src_id,
  sc_id,
) {
  match (
    self.cmds.get(cmd_id),
    self.textures.get(src_id),
    self.swaps.get(sc_id),
  ) {
    (Some(c), Some(src), Some(sc)) =>
      match c.target {
        Some(target) =>
          self.blit_resample_impl(
            c,
            src.tex,
            target,
            sc.format,
            @types.Filter::Linear,
          )
        None =>
          cmd_record_error(c, "blit_to_swapchain: no back buffer acquired")
      }
    _ =>
      self.fail(
        "blit_to_swapchain: unknown WebGPU command, texture or swapchain id",
      )
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with command_buffer_transition_for_sampling(
  self,
  cmd_id,
  _tex_id,
) {
  match self.cmds.get(cmd_id) {
    Some(c) => close_compute_pass(c)
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with command_buffer_transition_for_compute(
  self,
  cmd_id,
  _tex_id,
) {
  match self.cmds.get(cmd_id) {
    Some(c) => close_compute_pass(c)
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with command_buffer_barrier(
  self,
  cmd_id,
) {
  match self.cmds.get(cmd_id) {
    Some(c) => close_compute_pass(c)
    None => ()
  }
}

// ---- Optional Extensions: Timestamps & Bindless ----

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with device_create_timestamp_pool(
  self,
  dev_id,
  count,
) {
  match self.devices.get(dev_id) {
    Some(dev) => {
      let pool = try {
        dev.device.create_query_pool(count)
      } catch {
        e => {
          self.fail(wgpu_error_text("creating WebGPU timestamp pool", e))
          return (0 : UInt64)
        }
      }
      self.timestamps.insert({ pool, count })
    }
    None => {
      self.fail("create_timestamp_pool: unknown WebGPU device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with timestamp_pool_destroy(
  self,
  id,
) {
  match self.timestamps.remove(id) {
    Some(tp) => tp.pool.destroy()
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with command_buffer_reset_timestamps(
  _self,
  _cmd_id,
  _pool_id,
) {
  // WebGPU query sets do not require explicit reset commands.
  ()
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with command_buffer_write_timestamp(
  self,
  cmd_id,
  pool_id,
  index,
  _after,
) {
  match (self.cmds.get(cmd_id), self.timestamps.get(pool_id)) {
    (Some(c), Some(tp)) => {
      if index < 0 || index >= tp.count {
        return
      }
      match c.list {
        Some(list) => {
          let _ = list.write_timestamp(tp.pool, index)
        }
        None => ()
      }
    }
    _ => ()
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with timestamp_pool_resolve_ns(
  self,
  pool_id,
  out,
) {
  match self.timestamps.get(pool_id) {
    Some(tp) =>
      try {
        let ns = tp.pool.resolve_ns()
        if out.length() > 0 {
          out[0] = ns
        }
        (0 : Int32)
      } catch {
        e => {
          self.fail(wgpu_error_text("resolving WebGPU timestamps", e))
          (-1 : Int32)
        }
      }
    None => {
      self.fail("timestamp_pool_resolve_ns: unknown WebGPU timestamp pool id")
      (-1 : Int32)
    }
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with timestamp_pool_elapsed_ms(
  self,
  pool_id,
  start_idx,
  end_idx,
  out,
) {
  match self.timestamps.get(pool_id) {
    Some(tp) => {
      if start_idx < 0 ||
        end_idx < 0 ||
        start_idx >= tp.count ||
        end_idx >= tp.count {
        self.fail("timestamp_pool_elapsed_ms: query index out of range")
        return (-1 : Int32)
      }
      try {
        let ns = tp.pool.resolve_ns()
        if out.length() > 0 {
          out[0] = (ns[end_idx] - ns[start_idx]) / 1_000_000.0
        }
        (0 : Int32)
      } catch {
        e => {
          self.fail(wgpu_error_text("computing WebGPU elapsed timestamp", e))
          (-1 : Int32)
        }
      }
    }
    None => {
      self.fail("timestamp_pool_elapsed_ms: unknown WebGPU timestamp pool id")
      (-1 : Int32)
    }
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with device_create_bindless_heap(
  self,
  dev_id,
  capacity,
) {
  match self.devices.get(dev_id) {
    Some(dev) => {
      if !dev.caps.supports_bindless {
        self.fail("WebGPU adapter does not support bindless texture arrays")
        return (0 : UInt64)
      }
      let heap = try {
        dev.device.create_bindless_heap(capacity)
      } catch {
        e => {
          self.fail(wgpu_error_text("creating WebGPU bindless heap", e))
          return (0 : UInt64)
        }
      }
      self.bindless.insert({ heap, })
    }
    None => {
      self.fail("create_bindless_heap: unknown WebGPU device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with bindless_heap_destroy(
  self,
  id,
) {
  match self.bindless.remove(id) {
    Some(bh) => bh.heap.destroy()
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with bindless_heap_register_texture(
  self,
  heap_id,
  tex_id,
  samp_id,
  out_slot,
) {
  match (
    self.bindless.get(heap_id),
    self.textures.get(tex_id),
    self.samplers.get(samp_id),
  ) {
    (Some(bh), Some(tex), Some(samp)) =>
      try {
        let slot = bh.heap.register(tex.tex, samp.sampler)
        if out_slot.length() > 0 {
          out_slot[0] = slot
        }
        (0 : Int32)
      } catch {
        e => {
          self.fail(wgpu_error_text("registering bindless WebGPU texture", e))
          (-1 : Int32)
        }
      }
    _ => {
      self.fail(
        "bindless_heap_register_texture: unknown WebGPU heap, texture or sampler id",
      )
      (-1 : Int32)
    }
  }
}

///|
pub impl @driver.RhiDriver for WgpuNativeDriver with bindless_heap_unregister_texture(
  self,
  heap_id,
  slot,
) {
  match self.bindless.get(heap_id) {
    Some(bh) => bh.heap.unregister(slot)
    None => ()
  }
}
