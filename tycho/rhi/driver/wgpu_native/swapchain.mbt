// Native WebGPU driver — swapchain, external-surface seam, and frame loop.

fn WgpuNativeDriver::create_swapchain_impl(
  self : WgpuNativeDriver,
  dev : WgpuDeviceState,
  desc : @types.SwapchainDesc,
) -> UInt64 {
  let (window, surface) = match desc.external_surface {
    Some(ext) => {
      let (plat, is_wl) = match ext.kind {
        @types.ExternalSurfaceKind::Win32 => (@wgpu.Platform::Windows, false)
        @types.ExternalSurfaceKind::MetalLayer => (@wgpu.Platform::MacOS, false)
        @types.ExternalSurfaceKind::Wayland => (@wgpu.Platform::Linux, true)
        @types.ExternalSurfaceKind::Xlib | @types.ExternalSurfaceKind::Xcb =>
          (@wgpu.Platform::Linux, false)
        _ => {
          self.fail("wgpu-native cannot wrap this external surface kind")
          return (0 : UInt64)
        }
      }
      let surf = try {
        @wgpu.Surface::create(dev.device, plat, is_wl, ext.display, ext.handle)
      } catch {
        e => {
          self.fail(wgpu_error_text("creating the WebGPU external surface", e))
          return (0 : UInt64)
        }
      }
      ((0 : UInt64), surf)
    }
    None => {
      let win = @win.create(desc.width, desc.height, desc.title)
      if win == (0 : UInt64) {
        self.fail("no native window for the WebGPU surface")
        return (0 : UInt64)
      }
      let surf = try {
        @wgpu.Surface::create(
          dev.device,
          wgpu_platform(),
          @win.is_wayland(),
          @win.native_display(win),
          @win.native_handle(win),
        )
      } catch {
        e => {
          @win.destroy(win)
          self.fail(wgpu_error_text("creating the WebGPU surface", e))
          return (0 : UInt64)
        }
      }
      (win, surf)
    }
  }
  let format = @wgpu_common.from_wgpu_format(
    surface.preferred_format(@wgpu.TextureFormat::RGBA8),
  )
  let present_mode = @wgpu_common.to_wgpu_present_mode(desc.present_mode)
  try {
    surface.configure(
      dev.device,
      desc.width,
      desc.height,
      @wgpu_common.to_wgpu_format(format),
      present_mode~,
      copy_src=desc.enable_readback,
    )
  } catch {
    e => {
      surface.destroy()
      if window != (0 : UInt64) {
        @win.destroy(window)
      }
      self.fail(wgpu_error_text("configuring the WebGPU surface", e))
      return (0 : UInt64)
    }
  }
  self.swaps.insert(
    {
      device: dev,
      surface,
      window,
      width: desc.width,
      height: desc.height,
      format,
      present_mode,
      clear_color: desc.clear_color,
      depth_format: if desc.depth { Some(desc.depth_format) } else { None },
      depth: None,
      enable_readback: desc.enable_readback,
      pixels: None,
    },
  )
}

fn WgpuNativeDriver::destroy_swapchain_impl(
  self : WgpuNativeDriver,
  id : UInt64,
) -> Unit {
  match self.swaps.remove(id) {
    Some(sc) => {
      let _ = sc.device.device.wait_idle()
      match sc.depth {
        Some(tex) => tex.destroy()
        None => ()
      }
      sc.surface.destroy()
      if sc.window != (0 : UInt64) {
        @win.destroy(sc.window)
      }
    }
    None => ()
  }
}

fn WgpuNativeDriver::ensure_swapchain_depth(
  self : WgpuNativeDriver,
  sc : WgpuSwapState,
) -> (Bool, @wgpu.Texture?) {
  let format = match sc.depth_format {
    Some(fmt) => fmt
    None => return (true, None)
  }
  match sc.depth {
    Some(tex) =>
      if tex.width() == sc.width && tex.height() == sc.height {
        return (true, Some(tex))
      } else {
        tex.destroy()
        sc.depth = None
      }
    None => ()
  }
  let tex = try {
    sc.device.device.create_texture(
      sc.width,
      sc.height,
      format=@wgpu_common.to_wgpu_format(format),
      usage=@wgpu.TextureUsage::render_attachment(),
    )
  } catch {
    e => {
      self.fail(wgpu_error_text("creating the WebGPU swapchain depth texture", e))
      return (false, None)
    }
  }
  sc.depth = Some(tex)
  (true, Some(tex))
}

fn WgpuNativeDriver::begin_frame_commands_impl(
  self : WgpuNativeDriver,
  sc : WgpuSwapState,
) -> UInt64 {
  let list = try {
    sc.device.device.create_command_list()
  } catch {
    e => {
      self.fail(wgpu_error_text("creating a WebGPU command list", e))
      return (0 : UInt64)
    }
  }
  let target = try {
    sc.surface.acquire(sc.device.device)
  } catch {
    e => {
      list.destroy()
      self.fail(wgpu_error_text("acquiring the WebGPU back buffer", e))
      return (0 : UInt64)
    }
  }
  self.cmds.insert(
    {
      device: sc.device.device,
      list: Some(list),
      bound: None,
      in_pass: false,
      pending_uniforms: [],
      pending_textures: [],
      transient_buffers: [],
      bind_group: None,
      target: Some(target),
      error: None,
    },
  )
}

fn WgpuNativeDriver::begin_frame_impl(
  self : WgpuNativeDriver,
  sc : WgpuSwapState,
) -> UInt64 {
  let cmd_id = self.begin_frame_commands_impl(sc)
  if cmd_id == (0 : UInt64) {
    return (0 : UInt64)
  }
  let (ok, depth_tex) = self.ensure_swapchain_depth(sc)
  if !ok {
    match self.cmds.remove(cmd_id) {
      Some(c) => {
        match c.list {
          Some(l) => l.destroy()
          None => ()
        }
        match c.target {
          Some(t) => t.destroy()
          None => ()
        }
      }
      None => ()
    }
    return (0 : UInt64)
  }
  match self.cmds.get(cmd_id) {
    Some(c) =>
      match c.target {
        Some(target) => {
          let depth_att = match depth_tex {
            Some(dt) => Some((dt, @types.LoadOp::Clear, (1.0 : Float)))
            None => None
          }
          if !self.begin_pass_on(
            c,
            target,
            @types.LoadOp::Clear,
            sc.clear_color,
            depth_att,
            None,
          ) {
            return (0 : UInt64)
          }
        }
        None => ()
      }
    None => ()
  }
  cmd_id
}

fn WgpuNativeDriver::end_frame_impl(
  self : WgpuNativeDriver,
  sc : WgpuSwapState,
  cmd_id : UInt64,
) -> Int32 {
  let c = match self.cmds.remove(cmd_id) {
    Some(c) => c
    None => {
      self.fail("end_frame: unknown WebGPU command id")
      return (-1 : Int32)
    }
  }
  let target = match c.target {
    Some(t) => {
      c.target = None
      t
    }
    None => {
      self.fail("no WebGPU back buffer is acquired for this frame")
      return (-1 : Int32)
    }
  }
  let code = self.finish_commands_impl(c)
  if code != 0 {
    target.destroy()
    return code
  }
  if sc.enable_readback {
    let px = self.readback_texture_impl(
      {
        tex: target,
        device: sc.device.device,
        width: sc.width,
        height: sc.height,
        format: sc.format,
        is_depth: false,
        samples: 1,
      },
    )
    sc.pixels = px
  }
  target.destroy()
  try {
    sc.surface.present()
    (0 : Int32)
  } catch {
    e => {
      self.fail(wgpu_error_text("presenting the WebGPU frame", e))
      (-1 : Int32)
    }
  }
}

fn WgpuNativeDriver::sync_size_impl(
  self : WgpuNativeDriver,
  sc : WgpuSwapState,
) -> Int32 {
  if sc.window == (0 : UInt64) {
    return (0 : Int32)
  }
  let (width, height) = @win.framebuffer_size(sc.window)
  if width <= 0 || height <= 0 || (width == sc.width && height == sc.height) {
    return (0 : Int32)
  }
  try {
    sc.surface.configure(
      sc.device.device,
      width,
      height,
      @wgpu_common.to_wgpu_format(sc.format),
      present_mode=sc.present_mode,
      copy_src=sc.enable_readback,
    )
  } catch {
    e => {
      self.fail(wgpu_error_text("reconfiguring the WebGPU surface", e))
      return (-1 : Int32)
    }
  }
  sc.width = width
  sc.height = height
  (0 : Int32)
}

fn poll_win_events(window : UInt64) -> Array[@tycho_plat.Event] {
  @win.poll()
  let out : Array[@tycho_plat.Event] = []
  let buf : FixedArray[Int32] = FixedArray::make(4, (0 : Int32))
  while @win.next_event_raw(window, buf) {
    out.push(
      @tycho_plat.event_from_code(
        buf[0].to_int(),
        buf[1].to_int(),
        buf[2].to_int(),
        buf[3].to_int(),
      ),
    )
  }
  out
}
