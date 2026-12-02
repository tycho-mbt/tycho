// Native WebGPU driver — command recording, render/compute passes,
// persistent bind groups, push-constant emulation, resampling blits, and sync.

fn cmd_record_error(c : WgpuCmdState, msg : String) -> Unit {
  if c.error is None {
    c.error = Some(msg)
  }
}

fn release_transients(c : WgpuCmdState) -> Unit {
  for group in c.transient_groups {
    group.destroy()
  }
  c.transient_groups.clear()
  for buf in c.transient_buffers {
    buf.destroy()
  }
  c.transient_buffers.clear()
}

fn new_cmd_state(
  dev : WgpuDeviceState,
  list : @wgpu.CommandList,
  target : @wgpu.Texture?,
) -> WgpuCmdState {
  {
    dev,
    list: Some(list),
    bound: None,
    bound_id: (0 : UInt64),
    cbound: None,
    cbound_id: (0 : UInt64),
    in_pass: false,
    in_compute: false,
    rbinds: Map([]),
    rbinds_dirty: false,
    cbinds: Map([]),
    cbinds_dirty: false,
    pending_bindless: None,
    push_shadow: FixedArray::make(256, (0 : Byte)),
    transient_buffers: [],
    transient_groups: [],
    target,
    error: None,
  }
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
  self.cmds.insert(new_cmd_state(dev, list, None))
}

fn close_compute_pass(c : WgpuCmdState) -> Unit {
  if !c.in_compute {
    return
  }
  c.in_compute = false
  match c.list {
    Some(list) => list.end_compute_pass()
    None => ()
  }
}

fn WgpuNativeDriver::begin_pass_ex_impl(
  self : WgpuNativeDriver,
  c : WgpuCmdState,
  colors : Array[@wgpu.ColorAttachmentDesc],
  depth : @wgpu.DepthAttachmentDesc?,
) -> Bool {
  let list = match c.list {
    Some(l) => l
    None => {
      self.fail("this WebGPU command list was already submitted")
      return false
    }
  }
  close_compute_pass(c)
  c.rbinds.clear()
  c.rbinds_dirty = false
  c.bound = None
  c.bound_id = (0 : UInt64)
  c.pending_bindless = None
  try {
    list.begin_pass_ex(colors, depth?)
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
  c.bound = None
  c.bound_id = (0 : UInt64)
  c.rbinds.clear()
  c.rbinds_dirty = false
  c.pending_bindless = None
  match c.list {
    Some(list) =>
      try {
        list.end_pass()
      } catch {
        e => cmd_record_error(c, wgpu_error_text("ending the WebGPU render pass", e))
      }
    None => ()
  }
}

fn WgpuNativeDriver::finish_commands_impl(
  self : WgpuNativeDriver,
  c : WgpuCmdState,
  fence_id : UInt64,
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
  close_compute_pass(c)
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
    c.dev.device.submit(list)
    release_transients(c)
    if fence_id != (0 : UInt64) {
      match self.fences.get(fence_id) {
        Some(f) => f.signaled = false
        None => ()
      }
    }
    (0 : Int32)
  } catch {
    e => {
      release_transients(c)
      self.fail(wgpu_error_text("submitting the WebGPU command list", e))
      (-1 : Int32)
    }
  }
}

fn flush_render_bindings(c : WgpuCmdState) -> Unit {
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
  if pipe.has_bindless {
    match c.pending_bindless {
      Some((heap, _grp)) =>
        try {
          list.set_bindless(1, heap)
        } catch {
          e =>
            cmd_record_error(
              c,
              wgpu_error_text("binding the WebGPU bindless heap", e),
            )
        }
      None => ()
    }
  }
  if !c.rbinds_dirty {
    return
  }
  c.rbinds_dirty = false
  if pipe.declared_bindings.is_empty() {
    return
  }
  let entries : Array[@wgpu.BindEntry] = []
  c.rbinds.each(fn(k, entry) {
    if pipe.declared_bindings.contains(k) {
      entries.push(entry)
    }
  })
  let group = try {
    pipe.pipe.create_bind_group(entries)
  } catch {
    e => {
      cmd_record_error(c, wgpu_error_text("creating the WebGPU bind group", e))
      return
    }
  }
  c.transient_groups.push(group)
  try {
    list.set_bind_group(0, group)
  } catch {
    e => cmd_record_error(c, wgpu_error_text("setting the WebGPU bind group", e))
  }
}

fn flush_compute_bindings(c : WgpuCmdState) -> Bool {
  let pipe = match c.cbound {
    Some(p) => p
    None => {
      cmd_record_error(c, "dispatch: no compute pipeline is bound")
      return false
    }
  }
  let list = match c.list {
    Some(l) => l
    None => {
      cmd_record_error(c, "dispatch after command submission")
      return false
    }
  }
  if !c.in_compute {
    try {
      list.begin_compute_pass()
      c.in_compute = true
      list.set_compute_pipeline(pipe.pipe)
      c.cbinds_dirty = true
    } catch {
      e => {
        cmd_record_error(
          c,
          wgpu_error_text("beginning the WebGPU compute pass", e),
        )
        return false
      }
    }
  }
  if !c.cbinds_dirty {
    return true
  }
  c.cbinds_dirty = false
  if pipe.declared_bindings.is_empty() {
    return true
  }
  let entries : Array[@wgpu.BindEntry] = []
  c.cbinds.each(fn(k, entry) {
    if pipe.declared_bindings.contains(k) {
      entries.push(entry)
    }
  })
  let group = try {
    pipe.pipe.create_bind_group(entries)
  } catch {
    e => {
      cmd_record_error(
        c,
        wgpu_error_text("creating the WebGPU compute bind group", e),
      )
      return false
    }
  }
  c.transient_groups.push(group)
  try {
    list.set_compute_bind_group(0, group)
    true
  } catch {
    e => {
      cmd_record_error(
        c,
        wgpu_error_text("setting the WebGPU compute bind group", e),
      )
      false
    }
  }
}

fn push_constants_impl(
  c : WgpuCmdState,
  pipe : WgpuPipelineState,
  data : Bytes,
  floats : FixedArray[Float]?,
  offset : Int,
) -> Unit {
  if !pipe.declared_bindings.contains(pipe.plan.push_binding) {
    // Pipeline shader does not declare a push-constant UBO; ignore cleanly.
    return
  }
  let off = if offset < 0 { 0 } else { offset }
  match floats {
    Some(values) => {
      let n = values.length()
      for i = 0; i < n; i = i + 1 {
        let pos = off + i * 4
        if pos + 4 <= 256 {
          let bits = values[i].reinterpret_as_uint()
          c.push_shadow[pos] = (bits & (0xFF : UInt)).to_byte()
          c.push_shadow[pos + 1] = ((bits >> 8) & (0xFF : UInt)).to_byte()
          c.push_shadow[pos + 2] = ((bits >> 16) & (0xFF : UInt)).to_byte()
          c.push_shadow[pos + 3] = ((bits >> 24) & (0xFF : UInt)).to_byte()
        }
      }
    }
    None => {
      let n = data.length()
      for i = 0; i < n; i = i + 1 {
        if off + i < 256 {
          c.push_shadow[off + i] = data[i]
        }
      }
    }
  }
  let alloc_size = 256
  let buf = try {
    c.dev.device.create_buffer(alloc_size, usage=@wgpu.BufferUsage::uniform())
  } catch {
    e => {
      cmd_record_error(c, wgpu_error_text("allocating push constant buffer", e))
      return
    }
  }
  let payload = Bytes::from_array(c.push_shadow[:])
  let ok = try {
    buf.write(payload)
    true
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
  let binding = pipe.plan.push_binding
  let entry = @wgpu.BindEntry::uniform(binding, buf, offset=0, size=alloc_size)
  if pipe.is_compute {
    c.cbinds[binding] = entry
    c.cbinds_dirty = true
  } else {
    c.rbinds[binding] = entry
    c.rbinds_dirty = true
  }
}

fn WgpuNativeDriver::get_or_create_blit_pipeline(
  self : WgpuNativeDriver,
  dev : WgpuDeviceState,
  dst_format : @wgpu.TextureFormat,
  filter : @wgpu.Filter,
) -> (@wgpu.Pipeline, @wgpu.Sampler)? {
  let key = dst_format.wgpu_name() + "|" + filter.wgpu_name()
  match dev.blit_cache.get(key) {
    Some(pair) => Some(pair)
    None =>
      try {
        let shader = dev.device.create_shader(@wgpu_common.BLIT_WGSL)
        let pipe = dev.device.create_render_pipeline(
          shader,
          Some(shader),
          vs_entry="vs_main",
          fs_entry="fs_main",
          format=dst_format,
          topology=@wgpu.Topology::TriangleList,
        )
        shader.destroy()
        let sdesc = @wgpu.SamplerDesc::new(
          mag=filter,
          min=filter,
          address=@wgpu.AddressMode::ClampToEdge,
        )
        let sampler = dev.device.create_sampler(desc=sdesc)
        dev.blit_cache[key] = (pipe, sampler)
        Some((pipe, sampler))
      } catch {
        e => {
          self.fail(wgpu_error_text("creating WebGPU blit pipeline", e))
          None
        }
      }
  }
}

fn WgpuNativeDriver::blit_resample_impl(
  self : WgpuNativeDriver,
  c : WgpuCmdState,
  src : @wgpu.Texture,
  dst : @wgpu.Texture,
  dst_fmt : @types.TextureFormat,
  filter : @types.Filter,
) -> Unit {
  if c.in_pass {
    cmd_record_error(c, "blit: cannot blit while a render pass is open")
    return
  }
  close_compute_pass(c)
  let wfmt = @wgpu_common.to_wgpu_format(dst_fmt)
  let wfilter = @wgpu_common.to_wgpu_filter(filter)
  let (pipe, sampler) = match
    self.get_or_create_blit_pipeline(c.dev, wfmt, wfilter) {
    Some(pair) => pair
    None => {
      cmd_record_error(c, self.err)
      return
    }
  }
  let list = match c.list {
    Some(l) => l
    None => {
      cmd_record_error(c, "blit: command list already submitted")
      return
    }
  }
  let att : @wgpu.ColorAttachmentDesc = {
    texture: dst,
    resolve: None,
    load_op: @wgpu.LoadOp::Clear,
    store_op: @wgpu.StoreOp::Store,
    r: 0.0,
    g: 0.0,
    b: 0.0,
    a: 1.0,
    mip_level: 0,
    array_layer: 0,
  }
  try {
    list.begin_pass_ex([att])
    list.set_pipeline(pipe)
    let group = pipe.create_bind_group(
      [@wgpu.BindEntry::sampler(0, sampler), @wgpu.BindEntry::texture(1, src)],
    )
    c.transient_groups.push(group)
    list.set_bind_group(0, group)
    list.draw(3)
    list.end_pass()
  } catch {
    e => cmd_record_error(c, wgpu_error_text("blitting WebGPU texture", e))
  }
}
