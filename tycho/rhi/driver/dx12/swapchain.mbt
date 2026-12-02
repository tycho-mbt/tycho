// Isolated Direct3D 12 driver — DXGI swapchain, Win32/external HWND, and frame loop.

fn Dx12Driver::create_swapchain_impl(
  self : Dx12Driver,
  state : Dx12DeviceState,
  desc : @types.SwapchainDesc,
) -> UInt64 {
  let (window, hwnd) = match desc.external_surface {
    Some(ext) =>
      match ext.kind {
        @types.ExternalSurfaceKind::Win32 => ((0 : UInt64), ext.handle)
        _ => {
          self.fail("DX12 swapchain requires a Win32 HWND external surface")
          return (0 : UInt64)
        }
      }
    None => {
      let win = @win.create(desc.width, desc.height, desc.title)
      if win == (0 : UInt64) {
        self.fail("no Win32 window for the DX12 swapchain")
        return (0 : UInt64)
      }
      (win, @win.native_handle(win))
    }
  }
  let swapchain = match @d3d12.Swapchain::create(
    state.device,
    hwnd,
    desc.width,
    desc.height,
  ) {
    Some(s) => s
    None => {
      if window != (0 : UInt64) {
        @win.destroy(window)
      }
      self.fail("DXGI CreateSwapChainForHwnd failed")
      return (0 : UInt64)
    }
  }
  let readback = match @d3d12.Readback::create(
    state.device,
    desc.width,
    desc.height,
  ) {
    Some(r) => r
    None => {
      swapchain.destroy()
      if window != (0 : UInt64) {
        @win.destroy(window)
      }
      self.fail("DX12 readback buffer allocation failed")
      return (0 : UInt64)
    }
  }
  let depth_tex : @d3d12.Texture? = if desc.depth {
    match @d3d12.Texture::create_depth(
      state.device,
      desc.width,
      desc.height,
      format=dx12_format_code(desc.depth_format),
    ) {
      Some(dt) => Some(dt)
      None => {
        readback.destroy()
        swapchain.destroy()
        if window != (0 : UInt64) {
          @win.destroy(window)
        }
        self.fail("DX12 swapchain depth buffer allocation failed")
        return (0 : UInt64)
      }
    }
  } else {
    None
  }
  let commands = match @d3d12.CommandList::create(state.device) {
    Some(c) => c
    None => {
      match depth_tex {
        Some(dt) => dt.destroy()
        None => ()
      }
      readback.destroy()
      swapchain.destroy()
      if window != (0 : UInt64) {
        @win.destroy(window)
      }
      self.fail("DX12 swapchain command list creation failed")
      return (0 : UInt64)
    }
  }
  self.swaps.insert(
    {
      device: state.device,
      swapchain,
      commands,
      readback,
      depth: depth_tex,
      has_depth: desc.depth,
      depth_format: desc.depth_format,
      window,
      width: desc.width,
      height: desc.height,
      clear: desc.clear_color,
      enable_readback: desc.enable_readback,
    },
  )
}

fn Dx12Driver::begin_frame_commands_impl(
  self : Dx12Driver,
  sc : Dx12SwapchainState,
) -> UInt64 {
  let target = match sc.swapchain.target(sc.swapchain.current_index()) {
    Some(t) => t
    None => {
      self.fail("DX12 back buffer unavailable")
      return (0 : UInt64)
    }
  }
  let mut ok = sc.commands.begin()
  ok = ok && sc.commands.transition(target, @d3d12.ResourceState::RenderTarget)
  if !ok {
    target.destroy()
    self.fail("DX12 begin frame failed")
    return (0 : UInt64)
  }
  self.cmds.insert(
    {
      device: sc.device,
      commands: sc.commands,
      target: Some(target),
      swapchain_target: Some(target),
      depth_active: false,
      resolves: [],
      bound: None,
      vbufs: FixedArray::make(8, None),
      vbufs_dirty: false,
      error: None,
      ts_pools: [],
      owned_target: true,
    },
  )
}

fn Dx12Driver::end_frame_impl(
  self : Dx12Driver,
  sc : Dx12SwapchainState,
  cmd_id : UInt64,
) -> Int32 {
  let cmd = match self.cmds.remove(cmd_id) {
    Some(c) => c
    None => {
      self.fail("end_frame: unknown DX12 command id")
      return (-1 : Int32)
    }
  }
  let back_buf = match cmd.swapchain_target {
    Some(t) => Some(t)
    None => cmd.target
  }
  match cmd.error {
    Some(msg) => {
      match back_buf {
        Some(t) => if cmd.owned_target { t.destroy() }
        None => ()
      }
      self.fail(msg)
      return (-1 : Int32)
    }
    None => ()
  }
  let mut ok = true
  match back_buf {
    Some(target) => {
      if sc.enable_readback {
        ok = ok &&
          cmd.commands.transition(target, @d3d12.ResourceState::CopySource)
        ok = ok && cmd.commands.copy_to_readback(target, sc.readback)
      }
      ok = ok && cmd.commands.transition(target, @d3d12.ResourceState::Present)
    }
    None => ok = false
  }
  for pool in cmd.ts_pools {
    let _ = pool.resolve(cmd.commands)
  }
  ok = ok && cmd.commands.execute_wait(sc.device)
  match back_buf {
    Some(target) => if cmd.owned_target { target.destroy() }
    None => ()
  }
  if !ok {
    self.fail("DX12 end frame failed")
    return (-1 : Int32)
  }
  match sc.swapchain.present() {
    @d3d12.PresentResult::Failed => {
      self.fail("DX12 Present failed")
      (-1 : Int32)
    }
    _ => (0 : Int32)
  }
}

fn Dx12Driver::present_texture_impl(
  self : Dx12Driver,
  sc : Dx12SwapchainState,
  tex : Dx12TextureState,
) -> Int32 {
  let target = match sc.swapchain.target(sc.swapchain.current_index()) {
    Some(t) => t
    None => {
      self.fail("present_texture: DX12 back buffer unavailable")
      return (-1 : Int32)
    }
  }
  let mut ok = sc.commands.begin()
  ok = ok && sc.commands.blit(tex.tex, target, linear=true)
  if sc.enable_readback {
    ok = ok && sc.commands.transition(target, @d3d12.ResourceState::CopySource)
    ok = ok && sc.commands.copy_to_readback(target, sc.readback)
  }
  ok = ok && sc.commands.transition(target, @d3d12.ResourceState::Present)
  ok = ok && sc.commands.execute_wait(sc.device)
  target.destroy()
  if !ok {
    self.fail("DX12 present_texture failed")
    return (-1 : Int32)
  }
  match sc.swapchain.present() {
    @d3d12.PresentResult::Failed => {
      self.fail("DX12 Present failed")
      (-1 : Int32)
    }
    _ => (0 : Int32)
  }
}

fn Dx12Driver::sync_size_impl(
  self : Dx12Driver,
  sc : Dx12SwapchainState,
) -> Int32 {
  if sc.window == (0 : UInt64) {
    return (0 : Int32)
  }
  let (w, h) = @win.framebuffer_size(sc.window)
  if w <= 0 || h <= 0 || (w == sc.width && h == sc.height) {
    return (0 : Int32)
  }
  let _ = sc.device.wait_idle()
  if !sc.swapchain.resize(sc.device, w, h) {
    self.fail("DX12 swapchain resize failed")
    return (-1 : Int32)
  }
  match @d3d12.Readback::create(sc.device, w, h) {
    Some(new_rb) => {
      sc.readback.destroy()
      sc.readback = new_rb
    }
    None => {
      self.fail("DX12 readback resize allocation failed")
      return (-1 : Int32)
    }
  }
  if sc.has_depth {
    match @d3d12.Texture::create_depth(
      sc.device,
      w,
      h,
      format=dx12_format_code(sc.depth_format),
    ) {
      Some(new_dt) => {
        match sc.depth {
          Some(old_dt) => old_dt.destroy()
          None => ()
        }
        sc.depth = Some(new_dt)
      }
      None => {
        self.fail("DX12 depth resize allocation failed")
        return (-1 : Int32)
      }
    }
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
