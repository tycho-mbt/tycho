// Vulkan backend — surface + swapchain batch.
//
// Ports the windowing half of the legacy `vk_backend.mbt`: surface creation from
// a `@tycho_plat.Window`, swapchain/image-view/depth resources, acquire +
// submit + present, readback, resize recreation and the window proxy calls the
// `Swapchain` API exposes.
//
// Deliberately out of scope here (still generated stubs in `impl.mbt`):
// `backend_swapchain_create_pipeline*`, `backend_swapchain_create_mesh_pipeline`
// and `backend_swapchain_present_texture`, which belong to the pipeline and
// texture batches. This file also owns the two command-buffer entry points
// needed to draw into a swapchain image (`begin/end_swapchain_pass`); the rest
// of the command ABI stays with the commands batch.
//
// Memory is allocated straight from `vkAllocateMemory` instead of the
// sub-allocator: the allocator batch is not ported yet, and a swapchain only
// needs one depth image plus one staging buffer.

const MAX_FRAMES : Int = 2

priv enum NativeSwap {
  Vk(VkSwapState)
  Wgpu(WgpuSwapState)
}

let g_swaps : Ref[Array[NativeSwap?]] = Ref([])
priv enum NativeCmd {
  Vk(VkCmdState)
  Wgpu(WgpuCmdState)
}

let g_cmds : Ref[Array[NativeCmd?]] = Ref([])

fn store_swap(state : VkSwapState) -> UInt64 {
  g_swaps.val.push(Some(NativeSwap::Vk(state)))
  g_swaps.val.length().to_uint64()
}

fn store_wgpu_swap(state : WgpuSwapState) -> UInt64 {
  g_swaps.val.push(Some(NativeSwap::Wgpu(state)))
  g_swaps.val.length().to_uint64()
}

fn peek_native_swap(id : UInt64) -> NativeSwap? {
  let index = id.to_int() - 1
  if index < 0 || index >= g_swaps.val.length() {
    None
  } else {
    g_swaps.val[index]
  }
}

fn peek_vk_swap(id : UInt64) -> VkSwapState? {
  match peek_native_swap(id) {
    Some(Vk(state)) => Some(state)
    Some(Wgpu(_)) => {
      set_error(
        "swapchain \{id} belongs to a webgpu device: this entry point is Vulkan-only so far",
      )
      None
    }
    None => None
  }
}

fn store_cmd(state : VkCmdState) -> UInt64 {
  g_cmds.val.push(Some(NativeCmd::Vk(state)))
  g_cmds.val.length().to_uint64()
}

fn store_wgpu_cmd(state : WgpuCmdState) -> UInt64 {
  g_cmds.val.push(Some(NativeCmd::Wgpu(state)))
  g_cmds.val.length().to_uint64()
}

fn peek_native_cmd(id : UInt64) -> NativeCmd? {
  let index = id.to_int() - 1
  if index < 0 || index >= g_cmds.val.length() {
    None
  } else {
    g_cmds.val[index]
  }
}

fn peek_vk_cmd(id : UInt64) -> VkCmdState? {
  match peek_native_cmd(id) {
    Some(Vk(state)) => Some(state)
    Some(Wgpu(_)) => {
      set_error(
        "command \{id} belongs to a webgpu device: this entry point is Vulkan-only so far",
      )
      None
    }
    None => None
  }
}

// ---------------------------------------------------------------- ABI

pub fn backend_device_create_swapchain(
  dev : UInt64,
  title : String,
  width : Int32,
  height : Int32,
) -> UInt64 {
  match peek_vulkan(dev) {
    Some(d) => {
      let desc = @types.SwapchainDesc::new(title, width.to_int(), height.to_int())
      create_swapchain_from_desc(d, desc)
    }
    None => {
      set_error("backend_device_create_swapchain: unknown device id")
      (0 : UInt64)
    }
  }
}

pub fn backend_device_create_swapchain_desc(
  dev : UInt64,
  desc : @types.SwapchainDesc,
) -> UInt64 {
  match peek_native(dev) {
    Some(Vulkan(d)) => create_swapchain_from_desc(d, desc)
    Some(Wgpu(state)) => create_wgpu_swapchain(state, desc)
    None => {
      set_error("backend_device_create_swapchain_desc: unknown device id")
      (0 : UInt64)
    }
  }
}

pub fn backend_swapchain_begin_frame(id : UInt64) -> UInt64 {
  match peek_native_swap(id) {
    Some(Wgpu(sc)) => return begin_wgpu_frame(sc)
    _ => ()
  }
  match peek_vk_swap(id) {
    Some(s) => {
      let cmd = acquire_and_begin(s)
      if cmd == (0 : UInt64) {
        return 0
      }
      match peek_vk_cmd(cmd) {
        Some(c) => {
          begin_swapchain_pass(c, @types.LoadOp::Clear, None)
          cmd
        }
        None => 0
      }
    }
    None => {
      set_error("backend_swapchain_begin_frame: unknown swapchain id")
      (0 : UInt64)
    }
  }
}

pub fn backend_swapchain_begin_frame_commands(id : UInt64) -> UInt64 {
  match peek_native_swap(id) {
    Some(Wgpu(sc)) => return begin_wgpu_frame(sc)
    _ => ()
  }
  match peek_vk_swap(id) {
    Some(s) => acquire_and_begin(s)
    None => {
      set_error("backend_swapchain_begin_frame_commands: unknown swapchain id")
      (0 : UInt64)
    }
  }
}

pub fn backend_swapchain_end_frame(id : UInt64, cmd_id : UInt64) -> Int32 {
  match peek_native_swap(id) {
    Some(Wgpu(sc)) => return end_wgpu_frame(sc, cmd_id)
    _ => ()
  }
  match (peek_vk_swap(id), peek_vk_cmd(cmd_id)) {
    (Some(s), Some(c)) => submit_and_present(s, c)
    _ => {
      set_error("backend_swapchain_end_frame: unknown swapchain or command id")
      (-1 : Int32)
    }
  }
}

pub fn backend_command_buffer_begin_swapchain_pass(
  cmd_id : UInt64,
  _swap_id : UInt64,
  load_op : @types.LoadOp,
  clear_color : @types.ClearColor,
) -> Unit {
  match peek_vk_cmd(cmd_id) {
    Some(c) => begin_swapchain_pass(c, load_op, Some(clear_color))
    None => set_error("begin_swapchain_pass: unknown command id")
  }
}

pub fn backend_command_buffer_end_swapchain_pass(cmd_id : UInt64) -> Unit {
  match peek_vk_cmd(cmd_id) {
    Some(c) => end_swapchain_pass(c)
    None => set_error("end_swapchain_pass: unknown command id")
  }
}

pub fn backend_swapchain_destroy(id : UInt64) -> Unit {
  match peek_native_swap(id) {
    Some(Vk(s)) => swapchain_destroy(s, id)
    Some(Wgpu(s)) => {
      destroy_wgpu_swapchain(s)
      g_swaps.val[id.to_int() - 1] = None
    }
    None => set_error("backend_swapchain_destroy: unknown swapchain id")
  }
}

pub fn backend_swapchain_sync_size(id : UInt64) -> Int32 {
  match peek_native_swap(id) {
    Some(Wgpu(sc)) => return sync_wgpu_swapchain_size(sc)
    _ => ()
  }
  match peek_vk_swap(id) {
    Some(s) => swapchain_sync_size(s)
    None => {
      set_error("backend_swapchain_sync_size: unknown swapchain id")
      (-1 : Int32)
    }
  }
}

pub fn backend_swapchain_readback(id : UInt64) -> FixedArray[Byte] {
  match peek_native_swap(id) {
    Some(Wgpu(sc)) => return readback_wgpu_swapchain(sc)
    _ => ()
  }
  match peek_vk_swap(id) {
    Some(s) => swapchain_readback(s)
    None => {
      set_error("backend_swapchain_readback: unknown swapchain id")
      FixedArray::make(0, (0 : Byte))
    }
  }
}

pub fn backend_swapchain_width(id : UInt64) -> Int32 {
  match peek_native_swap(id) {
    Some(Vk(s)) => s.width
    Some(Wgpu(s)) => s.width
    None => (0 : Int32)
  }
}

pub fn backend_swapchain_height(id : UInt64) -> Int32 {
  match peek_native_swap(id) {
    Some(Vk(s)) => s.height
    Some(Wgpu(s)) => s.height
    None => (0 : Int32)
  }
}

pub fn backend_swapchain_framebuffer_size_a(id : UInt64) -> Int32 {
  backend_swapchain_width(id)
}

pub fn backend_swapchain_framebuffer_size_b(id : UInt64) -> Int32 {
  backend_swapchain_height(id)
}

pub fn backend_swapchain_color_format(id : UInt64) -> @types.TextureFormat {
  match peek_native_swap(id) {
    Some(Wgpu(s)) => s.format
    Some(Vk(s)) =>
      if s.format == @vk.VK_FORMAT_B8G8R8A8_UNORM ||
        s.format == @vk.VK_FORMAT_B8G8R8A8_SRGB {
        @types.TextureFormat::BGRA8
      } else {
        @types.TextureFormat::RGBA8
      }
    None => @types.TextureFormat::BGRA8
  }
}

pub fn backend_swapchain_depth_format(id : UInt64) -> @types.TextureFormat {
  match peek_native_swap(id) {
    Some(Vk(s)) => s.depth_format
    Some(Wgpu(s)) => s.depth_format
    None => @types.TextureFormat::Depth32F
  }
}

pub fn backend_swapchain_has_depth(id : UInt64) -> Bool {
  match peek_native_swap(id) {
    Some(Vk(s)) => s.has_depth
    Some(Wgpu(s)) => s.has_depth
    None => false
  }
}

pub fn backend_swapchain_window(id : UInt64) -> UInt64 {
  match peek_native_swap(id) {
    Some(Vk(s)) => s.window_id
    Some(Wgpu(s)) => s.window_id
    None => (0 : UInt64)
  }
}

pub fn backend_swapchain_content_scale(id : UInt64) -> Double {
  match peek_vk_swap(id) {
    Some(s) => s.win.content_scale()
    None => (1.0 : Double)
  }
}

pub fn backend_swapchain_should_close(id : UInt64) -> Bool {
  match peek_vk_swap(id) {
    Some(s) => s.win.should_close()
    None => true
  }
}

pub fn backend_swapchain_set_title(id : UInt64, title : String) -> Unit {
  match peek_vk_swap(id) {
    Some(s) => s.win.set_title(title)
    None => ()
  }
}

pub fn backend_swapchain_set_fullscreen(id : UInt64, on : Bool) -> Unit {
  match peek_vk_swap(id) {
    Some(s) => {
      s.win.set_fullscreen(on)
      s.fullscreen = on
    }
    None => ()
  }
}

pub fn backend_swapchain_is_fullscreen(id : UInt64) -> Bool {
  match peek_vk_swap(id) {
    Some(s) => s.fullscreen
    None => false
  }
}

pub fn backend_swapchain_mouse_pos_a(id : UInt64) -> Double {
  match peek_vk_swap(id) {
    Some(s) => s.win.mouse_pos().0
    None => (0.0 : Double)
  }
}

pub fn backend_swapchain_mouse_pos_b(id : UInt64) -> Double {
  match peek_vk_swap(id) {
    Some(s) => s.win.mouse_pos().1
    None => (0.0 : Double)
  }
}

pub fn backend_swapchain_is_mouse_down(
  id : UInt64,
  button : @tycho_plat.MouseButton,
) -> Bool {
  match peek_vk_swap(id) {
    Some(s) => s.win.is_mouse_down(button)
    None => false
  }
}

pub fn backend_swapchain_poll_events(id : UInt64) -> Array[@tycho_plat.Event] {
  match peek_vk_swap(id) {
    Some(s) => s.win.poll_events()
    None => []
  }
}

pub fn backend_swapchain_set_cursor_mode(
  id : UInt64,
  mode : @tycho_plat.CursorMode,
) -> Unit {
  match peek_vk_swap(id) {
    Some(s) => s.win.set_cursor_mode(mode)
    None => ()
  }
}

pub fn backend_swapchain_set_cursor_shape(
  id : UInt64,
  shape : @tycho_plat.CursorShape,
) -> Unit {
  match peek_vk_swap(id) {
    Some(s) => s.win.set_cursor_shape(shape)
    None => ()
  }
}

pub fn backend_swapchain_clipboard_text(id : UInt64) -> String {
  match peek_vk_swap(id) {
    Some(s) => s.win.clipboard_text()
    None => ""
  }
}

pub fn backend_swapchain_set_clipboard_text(id : UInt64, text : String) -> Unit {
  match peek_vk_swap(id) {
    Some(s) => s.win.set_clipboard_text(text)
    None => ()
  }
}

pub fn backend_swapchain_wait_events(timeout_ms : Int32) -> Unit {
  @tycho_plat.wait_events(timeout_ms)
}

pub fn backend_swapchain_time() -> Double {
  @win.time()
}
