// Isolated Apple Metal driver — CAMetalLayer swapchain (Cocoa window or
// ExternalSurfaceKind::MetalLayer), resize, readback, and window event polling.

fn MetalDriver::create_swapchain_impl(
  self : MetalDriver,
  state : MtlDeviceState,
  desc : @types.SwapchainDesc,
) -> UInt64 {
  let (window, layer) = match desc.external_surface {
    Some(ext) =>
      match ext.kind {
        @types.ExternalSurfaceKind::MetalLayer => ((0 : UInt64), ext.handle)
        _ => {
          self.fail("Metal swapchain requires a CAMetalLayer external surface")
          return (0 : UInt64)
        }
      }
    None => {
      let win = @win.create(desc.width, desc.height, desc.title)
      if win == (0 : UInt64) {
        self.fail("failed to create macOS Cocoa window for Metal swapchain")
        return (0 : UInt64)
      }
      (win, @win.native_handle(win))
    }
  }
  let (w, h) = if window != (0 : UInt64) {
    let (fw, fh) = @win.framebuffer_size(window)
    if fw > 0 && fh > 0 { (fw, fh) } else { (desc.width, desc.height) }
  } else {
    (desc.width, desc.height)
  }
  let vsync = desc.present_mode == @types.PresentMode::Fifo
  match @mtl.Swapchain::create(
    state.device,
    layer,
    w,
    h,
    desc.depth,
    mtl_format_code(desc.depth_format),
    desc.enable_readback,
    vsync,
  ) {
    Some(swapchain) =>
      self.swaps.insert(
        {
          device: state.device,
          swapchain,
          window,
          width: w,
          height: h,
          has_depth: desc.depth,
          depth_format: desc.depth_format,
          clear: desc.clear_color,
          enable_readback: desc.enable_readback,
        },
      )
    None => {
      if window != (0 : UInt64) {
        @win.destroy(window)
      }
      self.fail("Metal CAMetalLayer swapchain creation failed")
      (0 : UInt64)
    }
  }
}

fn MetalDriver::sync_size_impl(
  self : MetalDriver,
  sc : MtlSwapchainState,
) -> Int32 {
  if sc.window == (0 : UInt64) {
    return (0 : Int32)
  }
  let (w, h) = @win.framebuffer_size(sc.window)
  if w <= 0 || h <= 0 || (w == sc.width && h == sc.height) {
    return (0 : Int32)
  }
  sc.device.wait_idle()
  if !sc.swapchain.resize(w, h) {
    self.fail("Metal swapchain resize failed")
    return (-1 : Int32)
  }
  sc.width = w
  sc.height = h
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
