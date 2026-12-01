// Native WebGPU driver — command recording, bind groups, push constants, and draws.

fn cmd_record_error(c : WgpuCmdState, msg : String) -> Unit {
  if c.error is None {
    c.error = Some(msg)
  }
}

fn release_bind_group(c : WgpuCmdState) -> Unit {
  match c.bind_group {
    Some(group) => {
      group.destroy()
      c.bind_group = None
    }
    None => ()
  }
}

fn release_transients(c : WgpuCmdState) -> Unit {
  for buf in c.transient_buffers {
    buf.destroy()
  }
  c.transient_buffers.clear()
}

fn WgpuNativeDriver::begin_commands_impl(
  self : WgpuNativeDriver,
  dev : WgpuDeviceState,
) -> UInt64 {
  let list = try {
    dev.device.create_command_list()
  } catch {
    e => {
      self.fail(wgpu_error_text("creating a WebGPU command list", e))
      return (0 : UInt64)
    }
  }
  self.cmds.insert(
    {
      device: dev.device,
      list: Some(list),
      bound: None,
      in_pass: false,
      pending_uniforms: [],
      pending_textures: [],
      transient_buffers: [],
      bind_group: None,
      target: None,
      error: None,
    },
  )
}

fn WgpuNativeDriver::begin_pass_on(
  self : WgpuNativeDriver,
  c : WgpuCmdState,
  target : @wgpu.Texture,
  load_op : @types.LoadOp,
  clear : @types.ClearColor,
  depth : (@wgpu.Texture, @types.LoadOp, Float)?,
  resolve : @wgpu.Texture?,
) -> Bool {
  let list = match c.list {
    Some(l) => l
    None => {
      self.fail("this WebGPU command list was already submitted")
      return false
    }
  }
  let webgpu_load_op = match load_op {
    @types.LoadOp::Clear => @wgpu.LoadOp::Clear
    @types.LoadOp::Load => @wgpu.LoadOp::Load
    @types.LoadOp::DontCare => {
      self.fail("DontCare load operations have no WebGPU equivalent")
      return false
    }
  }
  try {
    match depth {
      Some((dtex, dload, dclear)) => {
        let wd = match dload {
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
          depth=Some(dtex),
          depth_load_op=wd,
          depth_clear=dclear.to_double(),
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
    c.in_pass = true
    true
  } catch {
    e => {
      self.fail(wgpu_error_text("beginning the WebGPU render pass", e))
      false
    }
  }
}

fn end_pass_impl(c : WgpuCmdState) -> Unit {
  if !c.in_pass {
    return
  }
  c.in_pass = false
  match c.list {
    Some(list) =>
      try {
        list.end_pass()
      } catch {
        e => cmd_record_error(c, wgpu_error_text("ending the WebGPU render pass", e))
      }
    None => ()
  }
  release_bind_group(c)
}

fn WgpuNativeDriver::finish_commands_impl(
  self : WgpuNativeDriver,
  c : WgpuCmdState,
) -> Int32 {
  let list = match c.list {
    Some(l) => l
    None => {
      self.fail("this WebGPU command list was already submitted")
      return (-1 : Int32)
    }
  }
  c.list = None
  end_pass_impl(c)
  match c.error {
    Some(msg) => {
      release_transients(c)
      list.destroy()
      self.fail(msg)
      return (-1 : Int32)
    }
    None => ()
  }
  try {
    c.device.submit(list)
    release_transients(c)
    (0 : Int32)
  } catch {
    e => {
      release_transients(c)
      self.fail(wgpu_error_text("submitting the WebGPU command list", e))
      (-1 : Int32)
    }
  }
}

fn flush_bindings(c : WgpuCmdState) -> Unit {
  if c.pending_uniforms.length() == 0 && c.pending_textures.length() == 0 {
    return
  }
  let pipe = match c.bound {
    Some(p) => p
    None => {
      cmd_record_error(c, "drawing with bindings but no bound pipeline")
      return
    }
  }
  let list = match c.list {
    Some(l) => l
    None => {
      cmd_record_error(c, "drawing after command submission")
      return
    }
  }
  let entries : Array[@wgpu.BindEntry] = []
  for entry in c.pending_uniforms {
    let (binding, buf, offset, size) = entry
    entries.push(
      @wgpu.BindEntry::uniform(
        binding,
        buf,
        offset~,
        size=if size > 0 { size } else { 0 },
      ),
    )
  }
  for entry in c.pending_textures {
    let (tex_binding, tex, samp_binding, samp) = entry
    entries.push(@wgpu.BindEntry::texture(tex_binding, tex))
    entries.push(@wgpu.BindEntry::sampler(samp_binding, samp))
  }
  let group = try {
    pipe.pipe.create_bind_group(entries)
  } catch {
    e => {
      cmd_record_error(c, wgpu_error_text("creating the WebGPU bind group", e))
      return
    }
  }
  c.pending_uniforms.clear()
  c.pending_textures.clear()
  release_bind_group(c)
  c.bind_group = Some(group)
  try {
    list.set_bind_group(0, group)
  } catch {
    e => cmd_record_error(c, wgpu_error_text("setting the WebGPU bind group", e))
  }
}

fn push_constants_impl(
  c : WgpuCmdState,
  pipe : WgpuPipelineState,
  data : Bytes,
  floats : FixedArray[Float]?,
) -> Unit {
  if pipe.push_bytes <= 0 {
    cmd_record_error(c, "push constants on a pipeline that declares none")
    return
  }
  let size = match floats {
    Some(values) => values.length() * 4
    None => data.length()
  }
  if size != pipe.push_bytes {
    cmd_record_error(
      c,
      "a \{size}-byte push constant block for a \{pipe.push_bytes}-byte pipeline block",
    )
    return
  }
  let buf = try {
    c.device.create_buffer(size, usage=@wgpu.BufferUsage::uniform())
  } catch {
    e => {
      cmd_record_error(c, wgpu_error_text("allocating push constant buffer", e))
      return
    }
  }
  let ok = try {
    match floats {
      Some(values) => {
        buf.write_floats(values)
        true
      }
      None => {
        buf.write(data)
        true
      }
    }
  } catch {
    e => {
      cmd_record_error(c, wgpu_error_text("uploading push constants", e))
      false
    }
  }
  if !ok {
    buf.destroy()
    return
  }
  c.transient_buffers.push(buf)
  c.pending_uniforms.push((pipe.push_binding, buf, 0, size))
  release_bind_group(c)
}
