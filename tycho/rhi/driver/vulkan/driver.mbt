// Isolated Vulkan 1.3 driver implementing `@driver.RhiDriver`.

///|
pub struct VulkanDriver {
  _unit : Unit
}

///|
pub fn VulkanDriver::new() -> VulkanDriver {
  { _unit: () }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with kind(_self) {
  @types.BackendKind::Vulkan
}

///|
pub impl @driver.RhiDriver for VulkanDriver with name(_self) {
  "vulkan"
}

///|
pub impl @driver.RhiDriver for VulkanDriver with last_error(_self) {
  get_error()
}

///|
pub impl @driver.RhiDriver for VulkanDriver with set_error(_self, msg) {
  set_error(msg)
}

// ---- Device ----

///|
pub impl @driver.RhiDriver for VulkanDriver with device_new_desc(_self, desc) {
  match create_device(desc) {
    Some(d) => store_device(d)
    None => (0 : UInt64)
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with device_destroy(_self, dev) {
  match remove_device(dev) {
    Some(d) => {
      let na = @vk.VkAllocationCallbacks::null()
      let _ = (d.dfn.vkDeviceWaitIdle)(d.dev)
      mark_idle(d)
      d.alloc.destroy()
      if d.pipeline_cache.as_ptr() != (0 : UInt64) {
        (d.dfn.vkDestroyPipelineCache)(d.dev, d.pipeline_cache, na)
      }
      (d.dfn.vkDestroyCommandPool)(d.dev, d.pool, na)
      (d.dfn.vkDestroyDevice)(d.dev, na)
      if d.messenger.as_ptr() != (0 : UInt64) {
        @vk.destroy_debug_messenger(d.inst, d.ifn, d.messenger)
      }
      (d.ifn.vkDestroyInstance)(d.inst, na)
    }
    None => set_error("device_destroy: unknown Vulkan device id")
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with device_capabilities(_self, dev) {
  match peek_vulkan(dev) {
    Some(d) => d.caps
    None => @driver.empty_capabilities()
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with device_wait_idle(_self, dev) {
  match peek_vulkan(dev) {
    Some(d) => {
      let _ = (d.dfn.vkDeviceWaitIdle)(d.dev)
      mark_idle(d)
    }
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with device_validation_errors(
  _self,
  dev,
) {
  match peek_vulkan(dev) {
    Some(_) => g_vk_validation_errors.val
    None => (0 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with device_allocator_stats(
  _self,
  dev,
) {
  match peek_vulkan(dev) {
    Some(d) => d.alloc.stats()
    None => ((0 : Int32), (0 : Int32))
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with device_allocator_used_bytes(
  _self,
  dev,
) {
  match peek_vulkan(dev) {
    Some(d) => d.alloc.used_bytes()
    None => (0 : UInt64)
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with device_pipeline_cache_data(
  _self,
  dev,
) {
  match peek_vulkan(dev) {
    None => b""
    Some(d) => {
      if d.pipeline_cache.as_ptr() == (0 : UInt64) {
        return b""
      }
      let size = FixedArray::make(1, (0 : UInt64))
      let r0 = (d.dfn.vkGetPipelineCacheData)(
        d.dev,
        d.pipeline_cache,
        size,
        (0 : UInt64),
      )
      if r0 != 0 || size[0] == (0 : UInt64) {
        return b""
      }
      let out = FixedArray::make(size[0].to_int(), (0 : Byte))
      let r1 = (d.dfn.vkGetPipelineCacheData)(
        d.dev,
        d.pipeline_cache,
        size,
        @vk.byte_ptr(out),
      )
      if r1 != 0 {
        return b""
      }
      Bytes::from_array(out[:])
    }
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with device_raytracing_tier(
  _self,
  _dev,
) {
  (0 : Int32)
}

// ---- Swapchain & Windowing ----

///|
pub impl @driver.RhiDriver for VulkanDriver with device_create_swapchain_desc(
  _self,
  dev,
  desc,
) {
  match peek_vulkan(dev) {
    Some(d) => create_swapchain_from_desc(d, desc)
    None => {
      set_error("create_swapchain_desc: unknown Vulkan device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with swapchain_destroy(_self, sc) {
  match peek_vk_swap(sc) {
    Some(s) => swapchain_destroy(s, sc)
    None => set_error("swapchain_destroy: unknown Vulkan swapchain id")
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with swapchain_width(_self, sc) {
  match peek_vk_swap(sc) {
    Some(s) => s.width
    None => (0 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with swapchain_height(_self, sc) {
  match peek_vk_swap(sc) {
    Some(s) => s.height
    None => (0 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with swapchain_color_format(
  _self,
  sc,
) {
  match peek_vk_swap(sc) {
    Some(s) =>
      if s.format == @vk.VK_FORMAT_B8G8R8A8_UNORM ||
        s.format == @vk.VK_FORMAT_B8G8R8A8_SRGB {
        @types.TextureFormat::BGRA8
      } else {
        @types.TextureFormat::RGBA8
      }
    None => @types.TextureFormat::BGRA8
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with swapchain_depth_format(
  _self,
  sc,
) {
  match peek_vk_swap(sc) {
    Some(s) => s.depth_format
    None => @types.TextureFormat::Depth32F
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with swapchain_has_depth(_self, sc) {
  match peek_vk_swap(sc) {
    Some(s) => s.has_depth
    None => false
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with swapchain_content_scale(
  _self,
  sc,
) {
  match peek_vk_swap(sc) {
    Some(s) => s.win.content_scale()
    None => (1.0 : Double)
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with swapchain_should_close(
  _self,
  sc,
) {
  match peek_vk_swap(sc) {
    Some(s) => s.win.should_close()
    None => true
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with swapchain_is_fullscreen(
  _self,
  sc,
) {
  match peek_vk_swap(sc) {
    Some(s) =>
      if s.window_id != (0 : UInt64) {
        @win.is_fullscreen(s.window_id)
      } else {
        s.fullscreen
      }
    None => false
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with swapchain_set_fullscreen(
  _self,
  sc,
  on,
) {
  match peek_vk_swap(sc) {
    Some(s) => {
      s.win.set_fullscreen(on)
      s.fullscreen = if s.window_id != (0 : UInt64) {
        @win.is_fullscreen(s.window_id)
      } else {
        on
      }
    }
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with swapchain_set_title(
  _self,
  sc,
  title,
) {
  match peek_vk_swap(sc) {
    Some(s) => s.win.set_title(title)
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with swapchain_poll_events(
  _self,
  sc,
) {
  match peek_vk_swap(sc) {
    Some(s) => {
      let events = s.win.poll_events()
      // Host surface lifecycle (Android): drop the swapchain + surface while
      // keeping the device alive, and rebuild on the next begin_frame. The
      // events are still delivered so `tycho/app` can pause/resume the loop.
      for ev in events {
        match ev {
          @tycho_plat.Event::SurfaceDestroyed => handle_surface_destroyed(s)
          @tycho_plat.Event::SurfaceCreated => s.needs_recreate = true
          @tycho_plat.Event::Resized(w, h) =>
            if w > 0 && h > 0 && (w != s.width || h != s.height) {
              s.needs_recreate = true
            }
          _ => ()
        }
      }
      events
    }
    None => []
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with swapchain_mouse_pos(_self, sc) {
  match peek_vk_swap(sc) {
    Some(s) => s.win.mouse_pos()
    None => ((0.0 : Double), (0.0 : Double))
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with swapchain_is_mouse_down(
  _self,
  sc,
  button,
) {
  match peek_vk_swap(sc) {
    Some(s) => s.win.is_mouse_down(button)
    None => false
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with swapchain_set_cursor_mode(
  _self,
  sc,
  mode,
) {
  match peek_vk_swap(sc) {
    Some(s) => s.win.set_cursor_mode(mode)
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with swapchain_set_cursor_shape(
  _self,
  sc,
  shape,
) {
  match peek_vk_swap(sc) {
    Some(s) => s.win.set_cursor_shape(shape)
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with swapchain_clipboard_text(
  _self,
  sc,
) {
  match peek_vk_swap(sc) {
    Some(s) => s.win.clipboard_text()
    None => ""
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with swapchain_set_clipboard_text(
  _self,
  sc,
  text,
) {
  match peek_vk_swap(sc) {
    Some(s) => s.win.set_clipboard_text(text)
    None => ()
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with swapchain_window(_self, sc) {
  match peek_vk_swap(sc) {
    Some(s) => s.window_id
    None => (0 : UInt64)
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with swapchain_sync_size(_self, sc) {
  match peek_vk_swap(sc) {
    Some(s) => swapchain_sync_size(s)
    None => {
      set_error("swapchain_sync_size: unknown Vulkan swapchain id")
      (-1 : Int32)
    }
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with swapchain_begin_frame(
  _self,
  sc,
) {
  match peek_vk_swap(sc) {
    Some(s) => {
      let cmd = acquire_and_begin(s)
      if cmd == (0 : UInt64) {
        return (0 : UInt64)
      }
      match peek_vk_cmd(cmd) {
        Some(c) => {
          begin_swapchain_pass(c, @types.LoadOp::Clear, None)
          cmd
        }
        None => (0 : UInt64)
      }
    }
    None => {
      set_error("swapchain_begin_frame: unknown Vulkan swapchain id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with swapchain_begin_frame_commands(
  _self,
  sc,
) {
  match peek_vk_swap(sc) {
    Some(s) => acquire_and_begin(s)
    None => {
      set_error("swapchain_begin_frame_commands: unknown Vulkan swapchain id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with swapchain_end_frame(
  _self,
  sc,
  cmd_id,
) {
  match (peek_vk_swap(sc), peek_vk_cmd(cmd_id)) {
    (Some(s), Some(c)) => {
      let rc = submit_and_present(s, c)
      let _ = remove_cmd(cmd_id)
      rc
    }
    _ => {
      set_error("swapchain_end_frame: unknown Vulkan swapchain or command id")
      (-1 : Int32)
    }
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with swapchain_present_texture(
  self,
  sc,
  tex,
) {
  let cmd_id = @driver.RhiDriver::swapchain_begin_frame_commands(self, sc)
  if cmd_id == (0 : UInt64) {
    set_error("present_texture: could not begin a frame")
    return (-1 : Int32)
  }
  vk_blit_to_swapchain(cmd_id, tex, sc)
  @driver.RhiDriver::swapchain_end_frame(self, sc, cmd_id)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with swapchain_readback(_self, sc) {
  match peek_vk_swap(sc) {
    Some(s) => swapchain_readback(s)
    None => {
      set_error("swapchain_readback: unknown Vulkan swapchain id")
      FixedArray::make(0, (0 : Byte))
    }
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with swapchain_create_pipeline_desc(
  _self,
  sc,
  desc,
) {
  match peek_vk_swap(sc) {
    Some(s) => create_graphics_pipeline(s.d, desc, s.format)
    None => {
      set_error("swapchain create_pipeline_desc: unknown Vulkan swapchain id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with swapchain_time(_self) {
  @win.time()
}

///|
pub impl @driver.RhiDriver for VulkanDriver with swapchain_wait_events(
  _self,
  timeout_ms,
) {
  @tycho_plat.wait_events(timeout_ms)
}

// ---- Buffers ----

///|
pub impl @driver.RhiDriver for VulkanDriver with device_create_buffer_usage(
  _self,
  dev,
  size,
  usage,
  location,
) {
  match peek_vulkan(dev) {
    Some(d) => create_buffer_impl(d, size, usage, location)
    None => {
      set_error("create_buffer_usage: unknown Vulkan device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with buffer_destroy(_self, id) {
  destroy_buffer_deferred(id)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with buffer_size(_self, id) {
  match peek_vk_buffer(id) {
    Some(b) => b.size
    None => (0 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with buffer_upload_bytes(
  _self,
  id,
  data,
  offset,
  count,
) {
  upload_bytes_impl(id, data, offset, count)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with buffer_upload_floats(
  _self,
  id,
  data,
  offset,
  count,
) {
  let n = if count < 0 { data.length() } else { count }
  upload_ptr(id, @vk.float_ptr(data), n * 4, offset)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with buffer_upload_uint32(
  _self,
  id,
  data,
  offset,
  count,
) {
  let n = if count < 0 { data.length() } else { count }
  upload_ptr(id, @vk.uint32_ptr(data), n * 4, offset)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with buffer_upload_uint16(
  _self,
  id,
  data,
  offset,
  count,
) {
  let n = if count < 0 { data.length() } else { count }
  let packed = uint16_bytes(data, n)
  upload_bytes_impl(id, packed, offset, n * 2)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with buffer_upload_mat4(
  _self,
  id,
  value,
  offset,
) {
  let cols = value.to_cols_array()
  upload_ptr(id, @vk.float_ptr(cols), 64, offset)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with buffer_download(
  _self,
  id,
  out,
) {
  match peek_vk_buffer(id) {
    Some(b) =>
      match read_buffer(b) {
        Some(bytes) => {
          if out.length() > 0 {
            out[0] = bytes
          }
          (0 : Int32)
        }
        None => (-1 : Int32)
      }
    None => {
      set_error("buffer_download: unknown Vulkan buffer id")
      (-1 : Int32)
    }
  }
}

// ---- Textures & Samplers ----

///|
pub impl @driver.RhiDriver for VulkanDriver with device_create_texture_desc(
  _self,
  dev,
  desc,
  data,
) {
  match peek_vulkan(dev) {
    Some(d) => create_texture_from_desc(d, desc, data)
    None => {
      set_error("create_texture_desc: unknown Vulkan device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with device_create_texture_mipmapped(
  _self,
  dev,
  width,
  height,
  format,
  pixels,
) {
  match peek_vulkan(dev) {
    Some(d) => create_texture_mipmapped(d, width, height, format, pixels)
    None => {
      set_error("create_texture_mipmapped: unknown Vulkan device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with device_create_texture_array(
  _self,
  dev,
  width,
  height,
  layers,
  format,
  pixels,
) {
  match peek_vulkan(dev) {
    Some(d) => {
      let desc = @types.TextureDesc::new(
        width,
        height,
        format,
        usage=@types.TextureUsage::sampled()
          .combine(@types.TextureUsage::copy_src())
          .combine(@types.TextureUsage::copy_dst()),
        dimension=@types.TextureDimension::D2Array(layers.to_int()),
      )
      create_texture_from_desc(d, desc, pixels)
    }
    None => {
      set_error("create_texture_array: unknown Vulkan device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with device_create_cubemap(
  self,
  dev,
  size,
  format,
  faces,
) {
  match peek_vulkan(dev) {
    Some(d) => {
      let desc = @types.TextureDesc::new(
        size,
        size,
        format,
        usage=@types.TextureUsage::sampled()
          .combine(@types.TextureUsage::copy_src())
          .combine(@types.TextureUsage::copy_dst()),
        dimension=@types.TextureDimension::Cube,
        mip_levels=1,
      )
      let tex = create_texture_from_desc(d, desc, b"")
      if tex == (0 : UInt64) {
        return (0 : UInt64)
      }
      let mut i = 0
      while i < 6 && i < faces.length() {
        let rc = @driver.RhiDriver::texture_upload_subregion(
          self,
          tex,
          0,
          0,
          size,
          size,
          faces[i],
          i,
          0,
        )
        if rc != (0 : Int32) {
          set_error("create_cubemap: uploading face \{i} failed with rc \{rc}")
          return (0 : UInt64)
        }
        i = i + 1
      }
      tex
    }
    None => {
      set_error("create_cubemap: unknown Vulkan device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with device_create_cubemap_mipmapped(
  self,
  dev,
  size,
  format,
  levels,
) {
  match peek_vulkan(dev) {
    Some(d) => {
      let mips = if levels.length() < 1 { 1 } else { levels.length() }
      let desc = @types.TextureDesc::new(
        size,
        size,
        format,
        usage=@types.TextureUsage::sampled()
          .combine(@types.TextureUsage::copy_src())
          .combine(@types.TextureUsage::copy_dst()),
        dimension=@types.TextureDimension::Cube,
        mip_levels=mips,
      )
      let tex = create_texture_from_desc(d, desc, b"")
      if tex == (0 : UInt64) {
        return (0 : UInt64)
      }
      let mut m = 0
      while m < mips {
        let divisor = 1 << m
        let dim = if size / divisor < 1 { 1 } else { size / divisor }
        let faces = levels[m]
        let mut f = 0
        while f < 6 && f < faces.length() {
          let rc = @driver.RhiDriver::texture_upload_subregion(
            self,
            tex,
            0,
            0,
            dim,
            dim,
            faces[f],
            f,
            m,
          )
          if rc != (0 : Int32) {
            set_error(
              "create_cubemap_mipmapped: uploading mip \{m} face \{f} failed with rc \{rc}",
            )
            return (0 : UInt64)
          }
          f = f + 1
        }
        m = m + 1
      }
      tex
    }
    None => {
      set_error("create_cubemap_mipmapped: unknown Vulkan device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with texture_destroy(_self, id) {
  match remove_texture(id) {
    None => set_error("texture_destroy: unknown Vulkan texture id")
    Some(t) =>
      defer_or_run(t.d, fn() {
        let na = @vk.VkAllocationCallbacks::null()
        match t.sample_view {
          Some(v) => (t.d.dfn.vkDestroyImageView)(t.d.dev, v, na)
          None => ()
        }
        (t.d.dfn.vkDestroyImageView)(t.d.dev, t.view, na)
        (t.d.dfn.vkDestroyImage)(t.d.dev, t.image, na)
        t.d.alloc.free(t.alloc)
      })
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with texture_width(_self, id) {
  match peek_vk_texture(id) {
    Some(t) => t.width
    None => (0 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with texture_height(_self, id) {
  match peek_vk_texture(id) {
    Some(t) => t.height
    None => (0 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with texture_layers(_self, id) {
  match peek_vk_texture(id) {
    Some(t) => t.layers
    None => (0 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with texture_mip_levels(_self, id) {
  match peek_vk_texture(id) {
    Some(t) => t.mip_levels
    None => (0 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with texture_format(_self, id) {
  match peek_vk_texture(id) {
    Some(t) => t.format
    None => @types.TextureFormat::RGBA8
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with texture_upload_subregion(
  _self,
  id,
  x,
  y,
  width,
  height,
  pixels,
  layer,
  mip_level,
) {
  match peek_vk_texture(id) {
    None => {
      set_error("texture upload: unknown Vulkan texture id")
      (-1 : Int32)
    }
    Some(t) => {
      if x < 0 || y < 0 || width <= 0 || height <= 0 {
        set_error("subregion offset/size invalid")
        return (-1 : Int32)
      }
      if layer < 0 ||
        layer >= t.layers ||
        mip_level < 0 ||
        mip_level >= t.mip_levels {
        set_error("subregion layer or mip_level out of range")
        return (-1 : Int32)
      }
      if is_depth_format(t.format) {
        set_error("cannot upload pixels to a depth texture")
        return (-1 : Int32)
      }
      if upload_region(t, x, y, width, height, pixels, layer, mip_level) {
        (0 : Int32)
      } else {
        (-1 : Int32)
      }
    }
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with texture_readback(
  self,
  id,
  out,
) {
  @driver.RhiDriver::texture_readback_mip(self, id, 0, out)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with texture_readback_mip(
  _self,
  id,
  level,
  out,
) {
  match peek_vk_texture(id) {
    None => {
      set_error("texture readback: unknown Vulkan texture id")
      (-1 : Int32)
    }
    Some(t) =>
      match readback_mip(t, level) {
        Some(bytes) => {
          if out.length() > 0 {
            out[0] = FixedArray::makei(bytes.length(), fn(i) { bytes[i] })
          }
          (0 : Int32)
        }
        None => (-1 : Int32)
      }
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with device_create_sampler_desc(
  _self,
  dev,
  desc,
) {
  match peek_vulkan(dev) {
    Some(d) => create_sampler(d, desc)
    None => {
      set_error("create_sampler_desc: unknown Vulkan device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with sampler_destroy(_self, id) {
  match remove_sampler(id) {
    None => set_error("sampler_destroy: unknown Vulkan sampler id")
    Some(s) =>
      (s.d.dfn.vkDestroySampler)(
        s.d.dev,
        s.sampler,
        @vk.VkAllocationCallbacks::null(),
      )
  }
}

// ---- Pipelines ----

///|
pub impl @driver.RhiDriver for VulkanDriver with device_create_graphics_pipeline(
  _self,
  dev,
  desc,
) {
  match peek_vulkan(dev) {
    Some(d) => create_graphics_pipeline(d, desc, @vk.VK_FORMAT_R8G8B8A8_UNORM)
    None => {
      set_error("create_graphics_pipeline: unknown Vulkan device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with device_create_compute_pipeline(
  _self,
  dev,
  spv,
  uniform_slots,
  storage_slots,
  storage_image_slots,
  accel_slots,
  push_constant_size,
) {
  match peek_vulkan(dev) {
    Some(d) => {
      let u_bindings = resolve_slot_bindings(uniform_slots, [], 0)
      let s_bindings = resolve_slot_bindings(storage_slots, [], uniform_slots)
      let si_bindings = resolve_slot_bindings(
        storage_image_slots,
        [],
        uniform_slots + storage_slots,
      )
      let a_bindings = resolve_slot_bindings(
        accel_slots,
        [],
        uniform_slots + storage_slots + storage_image_slots,
      )
      create_compute_pipeline(
        d,
        spv,
        u_bindings,
        FixedArray::make(0, 0),
        s_bindings,
        si_bindings,
        a_bindings,
        push_constant_size,
      )
    }
    None => {
      set_error("create_compute_pipeline: unknown Vulkan device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with device_create_compute_pipeline_auto(
  _self,
  dev,
  spv,
) {
  match peek_vulkan(dev) {
    Some(d) => vk_create_compute_pipeline_auto(d, spv)
    None => {
      set_error("create_compute_pipeline_auto: unknown Vulkan device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with pipeline_destroy(_self, id) {
  match peek_vk_pipeline(id) {
    Some(state) => destroy_pipeline(state, id)
    None => set_error("pipeline_destroy: unknown Vulkan pipeline id")
  }
}

// ---- Commands & Synchronization ----

///|
pub impl @driver.RhiDriver for VulkanDriver with device_begin_commands(
  _self,
  dev,
) {
  vk_begin_commands(dev)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with device_end_commands(
  _self,
  dev,
  cmd,
) {
  vk_end_commands(dev, cmd)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with device_submit_commands(
  _self,
  dev,
  cmd,
  fence,
) {
  vk_submit_commands(dev, cmd, fence)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with device_create_fence(
  _self,
  dev,
  signaled,
) {
  vk_create_fence(dev, signaled)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with fence_destroy(_self, id) {
  vk_fence_destroy(id)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with fence_wait(_self, id) {
  vk_fence_wait(id)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with fence_reset(_self, id) {
  vk_fence_reset(id)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with command_buffer_first_error(
  _self,
  cmd,
) {
  match peek_vk_cmd(cmd) {
    Some(_) => None
    None => Some("unknown command id")
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with command_buffer_frame_slot(
  _self,
  cmd,
) {
  match peek_vk_cmd(cmd) {
    Some(c) => frame_slot(c)
    None => (-1 : Int32)
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with command_buffer_begin_render_pass(
  _self,
  cmd,
  colors,
  depth,
) {
  vk_begin_render_pass(cmd, colors, depth)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with command_buffer_end_render_pass(
  _self,
  cmd,
) {
  vk_end_render_pass(cmd)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with command_buffer_begin_swapchain_pass(
  _self,
  cmd,
  _sc,
  load_op,
  clear_color,
) {
  match peek_vk_cmd(cmd) {
    Some(c) => begin_swapchain_pass(c, load_op, Some(clear_color))
    None => set_error("begin_swapchain_pass: unknown command id")
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with command_buffer_end_swapchain_pass(
  _self,
  cmd,
) {
  match peek_vk_cmd(cmd) {
    Some(c) => end_swapchain_pass(c)
    None => set_error("end_swapchain_pass: unknown command id")
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with command_buffer_bind_pipeline(
  _self,
  cmd,
  pipe,
) {
  vk_cmd_bind_pipeline(cmd, pipe)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with command_buffer_bind_vertex(
  _self,
  cmd,
  slot,
  buf,
  offset,
) {
  vk_cmd_bind_vertex(cmd, slot, buf, offset)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with command_buffer_bind_index(
  _self,
  cmd,
  buf,
  index_type,
  offset,
) {
  vk_cmd_bind_index(cmd, buf, index_type, offset)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with command_buffer_bind_uniform(
  _self,
  cmd,
  pipe,
  slot,
  buf,
  offset,
  size,
) {
  vk_bind_uniform(cmd, pipe, slot, buf, offset, size)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with command_buffer_bind_texture(
  _self,
  cmd,
  pipe,
  slot,
  tex,
  sampler,
) {
  vk_bind_texture(cmd, pipe, slot, tex, sampler)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with command_buffer_bind_storage(
  _self,
  cmd,
  pipe,
  slot,
  buf,
  offset,
  size,
) {
  vk_bind_storage(cmd, pipe, slot, buf, offset, size)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with command_buffer_bind_storage_image(
  _self,
  cmd,
  pipe,
  slot,
  tex,
) {
  vk_bind_storage_image(cmd, pipe, slot, tex)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with command_buffer_bind_bindless_heap(
  _self,
  cmd,
  pipe,
  heap,
  set_index,
) {
  vk_cmd_bind_bindless_heap(cmd, pipe, heap, set_index)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with command_buffer_set_viewport(
  _self,
  cmd,
  x,
  y,
  w,
  h,
) {
  vk_cmd_set_viewport(cmd, x, y, w, h)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with command_buffer_set_scissor(
  _self,
  cmd,
  x,
  y,
  w,
  h,
) {
  vk_cmd_set_scissor(cmd, x, y, w, h)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with command_buffer_set_stencil_reference(
  _self,
  cmd,
  reference,
) {
  vk_cmd_set_stencil_reference(cmd, reference)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with command_buffer_push_constants_bytes(
  _self,
  cmd,
  pipe,
  data,
  offset,
) {
  push_constants(cmd, pipe, @vk.bytes_ptr(data), data.length(), offset)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with command_buffer_push_constants_floats(
  _self,
  cmd,
  pipe,
  data,
  offset,
) {
  push_constants(cmd, pipe, @vk.float_ptr(data), data.length() * 4, offset)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with command_buffer_push_constants_mat4(
  _self,
  cmd,
  pipe,
  value,
  offset,
) {
  let cols = value.to_cols_array()
  push_constants(cmd, pipe, @vk.float_ptr(cols), 64, offset)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with command_buffer_draw(
  _self,
  cmd,
  vertices,
  instances,
) {
  vk_cmd_draw(cmd, vertices, instances)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with command_buffer_draw_instanced(
  _self,
  cmd,
  vertices,
  instances,
  first_vertex,
  first_instance,
) {
  vk_cmd_draw_instanced(cmd, vertices, instances, first_vertex, first_instance)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with command_buffer_draw_indexed(
  _self,
  cmd,
  indices,
  instances,
) {
  vk_cmd_draw_indexed_full(cmd, indices, instances, 0, 0, 0)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with command_buffer_draw_indexed_full(
  _self,
  cmd,
  indices,
  instances,
  first_index,
  vertex_offset,
  first_instance,
) {
  vk_cmd_draw_indexed_full(
    cmd,
    indices,
    instances,
    first_index,
    vertex_offset,
    first_instance,
  )
}

///|
pub impl @driver.RhiDriver for VulkanDriver with command_buffer_draw_indirect(
  _self,
  cmd,
  buf,
  draw_count,
  offset,
  stride,
) {
  vk_cmd_draw_indirect(cmd, buf, draw_count, offset, stride)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with command_buffer_draw_indexed_indirect(
  _self,
  cmd,
  buf,
  draw_count,
  offset,
  stride,
) {
  vk_cmd_draw_indexed_indirect(cmd, buf, draw_count, offset, stride)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with command_buffer_draw_indirect_count(
  _self,
  cmd,
  buf,
  count_buf,
  max_draw_count,
  offset,
  count_offset,
  stride,
) {
  vk_cmd_draw_indirect_count(
    cmd,
    buf,
    count_buf,
    max_draw_count,
    offset,
    count_offset,
    stride,
  )
}

///|
pub impl @driver.RhiDriver for VulkanDriver with command_buffer_draw_indexed_indirect_count(
  _self,
  cmd,
  buf,
  count_buf,
  max_draw_count,
  offset,
  count_offset,
  stride,
) {
  vk_cmd_draw_indexed_indirect_count(
    cmd,
    buf,
    count_buf,
    max_draw_count,
    offset,
    count_offset,
    stride,
  )
}

///|
pub impl @driver.RhiDriver for VulkanDriver with command_buffer_dispatch(
  _self,
  cmd,
  x,
  y,
  z,
) {
  vk_cmd_dispatch(cmd, x, y, z)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with command_buffer_dispatch_indirect(
  _self,
  cmd,
  buf,
  offset,
) {
  vk_cmd_dispatch_indirect(cmd, buf, offset)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with command_buffer_copy_buffer(
  _self,
  cmd,
  src,
  dst,
  size,
) {
  vk_cmd_copy_buffer(cmd, src, dst, size)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with command_buffer_blit_texture(
  _self,
  cmd,
  src,
  dst,
  filter,
) {
  vk_blit_texture(cmd, src, dst, filter)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with command_buffer_blit_to_swapchain(
  _self,
  cmd,
  src,
  sc,
) {
  vk_blit_to_swapchain(cmd, src, sc)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with command_buffer_transition_for_sampling(
  _self,
  cmd,
  tex,
) {
  vk_cmd_transition_for_sampling(cmd, tex)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with command_buffer_transition_for_compute(
  _self,
  cmd,
  tex,
) {
  vk_cmd_transition_for_compute(cmd, tex)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with command_buffer_barrier(
  _self,
  cmd,
) {
  vk_cmd_barrier(cmd)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with command_buffer_reset_timestamps(
  _self,
  cmd,
  pool,
) {
  vk_cmd_reset_timestamps(cmd, pool)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with command_buffer_write_timestamp(
  _self,
  cmd,
  pool,
  index,
  at_start,
) {
  vk_cmd_write_timestamp(cmd, pool, index, at_start)
}

// ---- Timestamps & Bindless ----

///|
pub impl @driver.RhiDriver for VulkanDriver with device_create_timestamp_pool(
  _self,
  dev,
  count,
) {
  match peek_vulkan(dev) {
    Some(d) => vk_create_timestamp_pool(d, count)
    None => {
      set_error("create_timestamp_pool: unknown Vulkan device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with timestamp_pool_destroy(
  _self,
  id,
) {
  vk_destroy_timestamp_pool(id)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with timestamp_pool_resolve_ns(
  _self,
  id,
  out,
) {
  match g_timestamps.get(id) {
    Some(tp) =>
      match vk_timestamp_pool_resolve(tp) {
        Some(vals) => {
          if out.length() > 0 {
            out[0] = vals
          }
          (0 : Int32)
        }
        None => (-1 : Int32)
      }
    None => {
      set_error("timestamp_pool_resolve_ns: unknown timestamp pool id")
      (-1 : Int32)
    }
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with timestamp_pool_elapsed_ms(
  _self,
  id,
  start_idx,
  end_idx,
  out,
) {
  match g_timestamps.get(id) {
    Some(tp) =>
      match vk_timestamp_pool_resolve(tp) {
        Some(vals) =>
          if start_idx >= 0 &&
            end_idx >= 0 &&
            start_idx < vals.length() &&
            end_idx < vals.length() {
            let ms = (vals[end_idx] - vals[start_idx]) / 1_000_000.0
            if out.length() > 0 {
              out[0] = ms
            }
            (0 : Int32)
          } else {
            set_error("timestamp_pool_elapsed_ms: index out of range")
            (-1 : Int32)
          }
        None => (-1 : Int32)
      }
    None => {
      set_error("timestamp_pool_elapsed_ms: unknown timestamp pool id")
      (-1 : Int32)
    }
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with device_create_bindless_heap(
  _self,
  dev,
  capacity,
) {
  match peek_vulkan(dev) {
    Some(d) => vk_create_bindless_heap(d, capacity)
    None => {
      set_error("create_bindless_heap: unknown Vulkan device id")
      (0 : UInt64)
    }
  }
}

///|
pub impl @driver.RhiDriver for VulkanDriver with bindless_heap_destroy(
  _self,
  id,
) {
  vk_destroy_bindless_heap(id)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with bindless_heap_register_texture(
  _self,
  heap,
  tex,
  sampler,
  out_idx,
) {
  vk_bindless_register(heap, tex, sampler, out_idx)
}

///|
pub impl @driver.RhiDriver for VulkanDriver with bindless_heap_unregister_texture(
  _self,
  heap,
  idx,
) {
  vk_bindless_unregister(heap, idx)
}
