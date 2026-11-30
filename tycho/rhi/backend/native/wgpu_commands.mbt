// Native backend — WebGPU command batch.
//
// Mirrors the Vulkan offscreen path: `begin_commands` opens a command list,
// `begin_render_pass` starts exactly one colour attachment, and `end_commands`
// closes whatever is still open, submits once and waits. Keeping the same shape
// means the shared smoke assertions read the same way for both kinds.
//
// Anything the wgpu model cannot express (multiple colour targets, DontCare load
// ops) records a first error instead of being dropped, and `end_commands` fails
// with it -- silently skipping a command would render the wrong frame.

priv struct WgpuCmdState {
  device : @wgpu.Device
  mut list : @wgpu.CommandList?
  mut in_pass : Bool
  mut error : String?
  // Set for swapchain frames: the acquired back buffer, handed over on submit.
  mut target : @wgpu.Texture?
  // Pipeline bound by `bind_pipeline`, plus how many bind-group slots it wants.
  mut bound : UInt64?
  mut bound_slots : Int
}

fn wgpu_cmd_error(c : WgpuCmdState, what : String) -> Unit {
  if c.error is None {
    c.error = Some(what)
  }
}

fn create_wgpu_commands(state : WgpuDeviceState) -> UInt64 {
  let list = try {
    state.device.create_command_list()
  } catch {
    e => {
      set_error(wgpu_error_text("creating a WebGPU command list", e))
      return (0 : UInt64)
    }
  }
  store_wgpu_cmd(
    {
      device: state.device,
      list: Some(list),
      in_pass: false,
      error: None,
      target: None,
      bound: None,
      bound_slots: 0,
    },
  )
}

fn wgpu_begin_pass_on(
  c : WgpuCmdState,
  target : @wgpu.Texture,
  load_op : @types.LoadOp,
  clear : @types.ClearColor,
  depth : (@wgpu.Texture, @types.LoadOp, Float)?,
  resolve : @wgpu.Texture?,
) -> Unit {
  let list = match c.list {
    Some(list) => list
    None => {
      set_error("this WebGPU command list was already submitted")
      return
    }
  }
  let webgpu_load_op = match load_op {
    @types.LoadOp::Clear => @wgpu.LoadOp::Clear
    @types.LoadOp::Load => @wgpu.LoadOp::Load
    @types.LoadOp::DontCare => {
      set_error("DontCare load operations have no WebGPU equivalent")
      return
    }
  }
  try {
    match depth {
      Some((texture, depth_load_op, clear_depth)) => {
        // A depth attachment is loaded or cleared on its own terms; the colour
        // load op says nothing about it.
        let webgpu_depth_load_op = match depth_load_op {
          @types.LoadOp::Load => @wgpu.LoadOp::Load
          _ => @wgpu.LoadOp::Clear
        }
        list.begin_pass(
          target,
          load_op=webgpu_load_op,
          r=clear.r.to_double(),
          g=clear.g.to_double(),
          b=clear.b.to_double(),
          a=clear.a.to_double(),
          depth=Some(texture),
          depth_load_op=webgpu_depth_load_op,
          depth_clear=clear_depth.to_double(),
          resolve~,
        )
      }
      None =>
        list.begin_pass(
          target,
          load_op=webgpu_load_op,
          r=clear.r.to_double(),
          g=clear.g.to_double(),
          b=clear.b.to_double(),
          a=clear.a.to_double(),
          resolve~,
        )
    }
  } catch {
    e => {
      set_error(wgpu_error_text("beginning the WebGPU render pass", e))
      return
    }
  }
  c.in_pass = true
}

fn wgpu_end_pass(c : WgpuCmdState) -> Unit {
  if c.in_pass {
    c.in_pass = false
    match c.list {
      Some(list) =>
        try {
          list.end_pass()
        } catch {
          e => set_error(wgpu_error_text("ending the WebGPU render pass", e))
        }
      None => ()
    }
  }
}

fn finish_wgpu_commands(c : WgpuCmdState) -> Int32 {
  let list = match c.list {
    Some(list) => list
    None => {
      set_error("this WebGPU command list was already submitted")
      return (-1 : Int32)
    }
  }
  c.list = None
  // Close a pass the caller left open before reporting recorded errors.
  wgpu_end_pass(c)
  match c.error {
    Some(message) => {
      list.destroy()
      set_error(message)
      return (-1 : Int32)
    }
    None => ()
  }
  try {
    c.device.submit(list)
  } catch {
    e => {
      set_error(wgpu_error_text("submitting the WebGPU command list", e))
      return (-1 : Int32)
    }
  }
  (0 : Int32)
}

fn store_wgpu_frame_cmd(
  device : @wgpu.Device,
  list : @wgpu.CommandList,
  target : @wgpu.Texture,
) -> UInt64 {
  store_wgpu_cmd(
    {
      device,
      list: Some(list),
      in_pass: false,
      error: None,
      target: Some(target),
      bound: None,
      bound_slots: 0,
    },
  )
}

fn take_wgpu_frame_target(c : WgpuCmdState) -> @wgpu.Texture? {
  let target = c.target
  c.target = None
  target
}
