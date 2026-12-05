// Browser WebGPU RHI driver — command recording, render/compute passes,
// push-constant emulation, resampling blits, and queue submission.

fn slot_nonneg(slot : Int32) -> Int {
  if slot < 0 { 0 } else { slot.to_int() }
}

fn WgpuJsDriver::begin_encoder_impl(
  self : WgpuJsDriver,
  dev : JsDevState,
  swap : JsSwapState?,
) -> UInt64 {
  self.retire_transient_buffers()
  match dev.device.create_command_encoder() {
    Some(encoder) =>
      self.cmds.insert(
        {
          dev,
          swap,
          encoder,
          rpass: None,
          cpass: None,
          rpipe: None,
          rpipe_id: (0 : UInt64),
          cpipe: None,
          indexed: false,
          rbinds: {},
          rbinds_dirty: false,
          cbinds: {},
          cbinds_dirty: false,
          tmp_bufs: [],
        },
      )
    None => {
      let _ = self.take_device_error(
        dev,
        "begin_commands: the device is not ready yet",
      )
      (0 : UInt64)
    }
  }
}

fn WgpuJsDriver::begin_swapchain_pass_impl(
  self : WgpuJsDriver,
  cmd_id : UInt64,
  load_op : @types.LoadOp,
  clear : @types.ClearColor,
) -> Unit {
  let c = match self.cmds.get(cmd_id) {
    Some(c) => c
    None => {
      self.fail_log("begin_swapchain_pass: unknown command id")
      return
    }
  }
  if c.rpass is Some(_) {
    self.fail_log("begin_swapchain_pass: a render pass is already open")
    return
  }
  let sc = match c.swap {
    Some(s) => s
    None => {
      self.fail_log("begin_swapchain_pass: command buffer has no swapchain")
      return
    }
  }
  c.rbinds.clear()
  c.rbinds_dirty = false
  c.rpipe = None
  c.rpipe_id = (0 : UInt64)
  let view = match sc.surface.current_texture_view() {
    Some(v) => v
    None => {
      let msg = self.take_device_error(
        c.dev,
        "begin_swapchain_pass: getCurrentTexture failed",
      )
      self.fail_log(msg)
      return
    }
  }
  let att : @wgpu.ColorAttachmentDesc = {
    view,
    load_op: @wgpu_common.to_wgpu_load_op(load_op),
    store_op: @wgpu_types.StoreOp::Store,
    r: clear.r.to_double(),
    g: clear.g.to_double(),
    b: clear.b.to_double(),
    a: clear.a.to_double(),
    resolve_view: None,
  }
  match c.encoder.begin_render_pass([att]) {
    Some(pass) => c.rpass = Some(pass)
    None => {
      let msg = self.take_device_error(
        c.dev,
        "begin_swapchain_pass: beginRenderPass failed",
      )
      self.fail_log(msg)
    }
  }
}

fn WgpuJsDriver::begin_render_pass_impl(
  self : WgpuJsDriver,
  cmd_id : UInt64,
  targets : Array[@types.RenderTargetDesc],
  depth : @types.DepthTargetDesc,
) -> Int32 {
  let c = match self.cmds.get(cmd_id) {
    Some(c) => c
    None => {
      self.fail_log("begin_render_pass: unknown command id")
      return (-1 : Int32)
    }
  }
  if c.rpass is Some(_) {
    self.fail_log("begin_render_pass: a render pass is already open")
    return (-2 : Int32)
  }
  let colors : Array[@wgpu.ColorAttachmentDesc] = []
  for target in targets {
    let t = match self.textures.get(target.texture) {
      Some(t) => t
      None => {
        self.fail_log("begin_render_pass: unknown colour texture id")
        return (-3 : Int32)
      }
    }
    t.tex.mark_rendered()
    let resolve_view : @wgpu.TextureView? = match target.resolve_texture {
      Some(rid) =>
        match self.textures.get(rid) {
          Some(rt) => {
            rt.tex.mark_rendered()
            Some(rt.tex.create_view())
          }
          None => {
            self.fail_log("begin_render_pass: unknown resolve texture id")
            return (-7 : Int32)
          }
        }
      None => None
    }
    colors.push(
      {
        view: t.tex.create_view(),
        load_op: @wgpu_common.to_wgpu_load_op(target.load_op),
        store_op: @wgpu_common.to_wgpu_store_op(target.store_op),
        r: target.clear_color.r.to_double(),
        g: target.clear_color.g.to_double(),
        b: target.clear_color.b.to_double(),
        a: target.clear_color.a.to_double(),
        resolve_view,
      },
    )
  }
  if colors.length() == 0 {
    self.fail_log("begin_render_pass: at least one colour target is required")
    return (-4 : Int32)
  }
  let ds_att : @wgpu.DepthStencilAttachmentDesc? = if depth.texture == (0 : UInt64) {
    None
  } else {
    match self.textures.get(depth.texture) {
      Some(dt) => {
        dt.tex.mark_rendered()
        Some(
          {
            view: dt.tex.create_view(),
            depth_load_op: @wgpu_common.to_wgpu_load_op(depth.load_op),
            depth_store_op: @wgpu_common.to_wgpu_store_op(depth.store_op),
            depth_clear: depth.clear_depth.to_double(),
            has_stencil: dt.tex.format() ==
            @wgpu_types.TextureFormat::Depth24Stencil8,
            stencil_load_op: @wgpu_common.to_wgpu_load_op(depth.stencil_load_op),
            stencil_store_op: @wgpu_common.to_wgpu_store_op(
              depth.stencil_store_op,
            ),
            stencil_clear: depth.clear_stencil,
          },
        )
      }
      None => {
        self.fail_log("begin_render_pass: unknown depth texture id")
        return (-6 : Int32)
      }
    }
  }
  c.rbinds.clear()
  c.rbinds_dirty = false
  c.rpipe = None
  c.rpipe_id = (0 : UInt64)
  match c.encoder.begin_render_pass(colors, depth=ds_att) {
    Some(pass) => {
      c.rpass = Some(pass)
      (0 : Int32)
    }
    None => {
      let msg = self.take_device_error(
        c.dev,
        "begin_render_pass: beginRenderPass failed",
      )
      self.fail_log(msg)
      (-5 : Int32)
    }
  }
}

fn WgpuJsDriver::end_render_pass_impl(
  self : WgpuJsDriver,
  cmd_id : UInt64,
) -> Unit {
  match self.cmds.get(cmd_id) {
    Some(c) =>
      match c.rpass {
        Some(pass) => {
          c.rpass = None
          c.rpipe = None
          c.rpipe_id = (0 : UInt64)
          if !pass.end() {
            let msg = self.take_device_error(c.dev, "end_render_pass failed")
            self.fail_log(msg)
          }
        }
        None => ()
      }
    None => self.fail_log("end_render_pass: unknown command id")
  }
}

fn WgpuJsDriver::flush_render_bindings(
  self : WgpuJsDriver,
  c : JsCmdState,
  pass : @wgpu.RenderPass,
  pipe : JsPipeState,
) -> Bool {
  if !c.rbinds_dirty || c.rbinds.is_empty() {
    return true
  }
  let rpipe = match pipe.render {
    Some(p) => p
    None => return false
  }
  let entries : Array[@wgpu.BindEntry] = []
  c.rbinds.each(fn(_k, entry) { entries.push(entry) })
  match c.dev.device.create_bind_group(rpipe.bind_group_layout(0), entries) {
    Some(bg) => {
      pass.set_bind_group(0, bg)
      c.rbinds_dirty = false
      true
    }
    None => {
      let msg = self.take_device_error(c.dev, "draw: createBindGroup failed")
      self.fail_log(msg)
      false
    }
  }
}

fn WgpuJsDriver::bind_pipeline_impl(
  self : WgpuJsDriver,
  cmd_id : UInt64,
  pipe_id : UInt64,
) -> Unit {
  match (self.cmds.get(cmd_id), self.pipelines.get(pipe_id)) {
    (Some(c), Some(p)) =>
      match p.compute {
        Some(cp) => {
          c.cbinds.clear()
          c.cbinds_dirty = false
          c.cpipe = Some(p)
          // A multi-stage compute frame binds several pipelines into one
          // encoder; re-set the pipeline on the open pass so each dispatch
          // runs its own stage (WebGPU orders draws within a pass).
          match c.cpass {
            Some(pass) => pass.set_pipeline(cp)
            None => ()
          }
        }
        None =>
          match (c.rpass, p.render) {
            (Some(pass), Some(rp)) => {
              if c.rpipe_id != pipe_id {
                c.rbinds.clear()
                c.rbinds_dirty = false
              }
              pass.set_pipeline(rp)
              c.rpipe = Some(p)
              c.rpipe_id = pipe_id
            }
            _ => self.fail_log("bind_pipeline: no active render pass")
          }
      }
    _ => self.fail_log("bind_pipeline: unknown command or pipeline id")
  }
}

fn WgpuJsDriver::bind_uniform_impl(
  self : WgpuJsDriver,
  cmd_id : UInt64,
  pipe_id : UInt64,
  slot : Int32,
  buf_id : UInt64,
  offset : Int32,
  size : Int32,
) -> Unit {
  match (self.cmds.get(cmd_id), self.pipelines.get(pipe_id), self.buffers.get(buf_id)) {
    (Some(c), Some(p), Some(b)) =>
      match p.compute {
        Some(_) => {
          let binding = slot_nonneg(slot)
          c.cbinds[binding] = @wgpu.BindEntry::Buffer(
            binding,
            b.buffer,
            offset.to_int(),
            size.to_int(),
          )
          c.cbinds_dirty = true
        }
        None => {
          // Same slot-index convention as wgpu_native and Vulkan: the slot
          // indexes the pipeline's resolved uniform bindings (runtime-effect
          // bundles put the instance UBO at binding 4, not 0).
          let s_idx = slot_nonneg(slot)
          let binding = if s_idx < p.plan.uniform_bindings.length() {
            p.plan.uniform_bindings[s_idx]
          } else {
            s_idx
          }
          c.rbinds[binding] = @wgpu.BindEntry::Buffer(
            binding,
            b.buffer,
            offset.to_int(),
            size.to_int(),
          )
          c.rbinds_dirty = true
        }
      }
    _ => self.fail_log("bind_uniform: unknown command, pipeline or buffer id")
  }
}

fn WgpuJsDriver::bind_storage_impl(
  self : WgpuJsDriver,
  cmd_id : UInt64,
  pipe_id : UInt64,
  slot : Int32,
  buf_id : UInt64,
  offset : Int32,
  size : Int32,
) -> Unit {
  match (self.cmds.get(cmd_id), self.pipelines.get(pipe_id), self.buffers.get(buf_id)) {
    (Some(c), Some(p), Some(b)) =>
      match p.compute {
        Some(_) => {
          let binding = slot_nonneg(slot)
          c.cbinds[binding] = @wgpu.BindEntry::Buffer(
            binding,
            b.buffer,
            offset.to_int(),
            size.to_int(),
          )
          c.cbinds_dirty = true
        }
        None => {
          let binding = p.plan.storage_base + slot_nonneg(slot)
          c.rbinds[binding] = @wgpu.BindEntry::Buffer(
            binding,
            b.buffer,
            offset.to_int(),
            size.to_int(),
          )
          c.rbinds_dirty = true
        }
      }
    _ => self.fail_log("bind_storage: unknown command, pipeline or buffer id")
  }
}

fn WgpuJsDriver::bind_texture_impl(
  self : WgpuJsDriver,
  cmd_id : UInt64,
  pipe_id : UInt64,
  slot : Int32,
  tex_id : UInt64,
  sampler_id : UInt64,
) -> Unit {
  match (self.cmds.get(cmd_id), self.pipelines.get(pipe_id), self.textures.get(tex_id)) {
    (Some(c), Some(p), Some(t)) => {
      let s_idx = slot_nonneg(slot)
      // Resolve through the pipeline's reflected texture bindings: sparse
      // layouts (filter_arithmetic puts its two textures at 0 and 2 with a
      // storage buffer at 1) are not contiguous from texture_base. Samplers
      // stay contiguous from sampler_base.
      let tex_binding = if s_idx < p.plan.texture_bindings.length() {
        p.plan.texture_bindings[s_idx]
      } else {
        p.plan.texture_base + s_idx
      }
      let sampler_binding = p.plan.sampler_base + s_idx
      c.rbinds[tex_binding] = @wgpu.BindEntry::TextureView(
        tex_binding,
        t.tex.create_view(),
      )
      let samp = match self.samplers.get(sampler_id) {
        Some(s) => Some(s.sampler)
        None => self.ensure_default_sampler(c.dev)
      }
      match samp {
        Some(s) => {
          c.rbinds[sampler_binding] = @wgpu.BindEntry::Sampler(
            sampler_binding,
            s,
          )
          c.rbinds_dirty = true
        }
        None => self.fail_log("bind_texture: could not obtain sampler")
      }
    }
    _ => self.fail_log("bind_texture: unknown command, pipeline or texture id")
  }
}

fn WgpuJsDriver::bind_storage_image_impl(
  self : WgpuJsDriver,
  cmd_id : UInt64,
  slot : Int32,
  tex_id : UInt64,
) -> Unit {
  match (self.cmds.get(cmd_id), self.textures.get(tex_id)) {
    (Some(c), Some(t)) => {
      let binding = slot_nonneg(slot)
      c.cbinds[binding] = @wgpu.BindEntry::TextureView(
        binding,
        t.tex.create_view(),
      )
      c.cbinds_dirty = true
    }
    _ => self.fail_log("bind_storage_image: unknown command or texture id")
  }
}

fn WgpuJsDriver::push_constants_bytes_impl(
  self : WgpuJsDriver,
  cmd_id : UInt64,
  pipe_id : UInt64,
  data : Bytes,
  offset : Int32,
) -> Unit {
  match (self.cmds.get(cmd_id), self.pipelines.get(pipe_id)) {
    (Some(c), Some(p)) => {
      if c.rpass is None && p.compute is None {
        self.fail_log("push_constants_bytes: no active render pass")
        return
      }
      match
        c.dev.device.create_uniform_bytes(
          256,
          data,
          offset.to_int(),
          data.length(),
        ) {
        Some(buf) => {
          c.tmp_bufs.push(buf)
          let binding = p.plan.push_binding
          c.rbinds[binding] = @wgpu.BindEntry::Buffer(
            binding,
            buf,
            0,
            256,
          )
          c.rbinds_dirty = true
        }
        None => {
          let msg = self.take_device_error(
            c.dev,
            "push_constants_bytes: uniform buffer creation failed",
          )
          self.fail_log(msg)
        }
      }
    }
    _ => self.fail_log("push_constants_bytes: unknown command or pipeline id")
  }
}

fn WgpuJsDriver::push_constants_floats_impl(
  self : WgpuJsDriver,
  cmd_id : UInt64,
  pipe_id : UInt64,
  data : FixedArray[Float],
  offset : Int32,
) -> Unit {
  match (self.cmds.get(cmd_id), self.pipelines.get(pipe_id)) {
    (Some(c), Some(p)) => {
      if c.rpass is None && p.compute is None {
        self.fail_log("push_constants_floats: no active render pass")
        return
      }
      match
        c.dev.device.create_uniform_floats(
          256,
          data,
          offset.to_int(),
          data.length(),
        ) {
        Some(buf) => {
          c.tmp_bufs.push(buf)
          let binding = p.plan.push_binding
          c.rbinds[binding] = @wgpu.BindEntry::Buffer(
            binding,
            buf,
            0,
            256,
          )
          c.rbinds_dirty = true
        }
        None => {
          let msg = self.take_device_error(
            c.dev,
            "push_constants_floats: uniform buffer creation failed",
          )
          self.fail_log(msg)
        }
      }
    }
    _ => self.fail_log("push_constants_floats: unknown command or pipeline id")
  }
}

fn WgpuJsDriver::draw_impl(
  self : WgpuJsDriver,
  cmd_id : UInt64,
  count : Int32,
  instances : Int32,
  indexed : Bool,
  first : Int32,
  base_vertex : Int32,
  first_instance : Int32,
) -> Unit {
  let c = match self.cmds.get(cmd_id) {
    Some(c) => c
    None => {
      self.fail_log("draw: unknown command id")
      return
    }
  }
  match (c.rpass, c.rpipe) {
    (Some(pass), Some(pipe)) => {
      if !self.flush_render_bindings(c, pass, pipe) {
        return
      }
      if indexed {
        if !c.indexed {
          self.fail_log("draw_indexed: no index buffer bound")
          return
        }
        pass.draw_indexed(
          count.to_int(),
          instances=instances.to_int(),
          first_index=first.to_int(),
          base_vertex=base_vertex.to_int(),
          first_instance=first_instance.to_int(),
        )
      } else {
        pass.draw(
          count.to_int(),
          instances=instances.to_int(),
          first_vertex=first.to_int(),
          first_instance=first_instance.to_int(),
        )
      }
    }
    _ => self.fail_log("draw: requires an active render pass and bound pipeline")
  }
}

fn WgpuJsDriver::draw_indirect_impl(
  self : WgpuJsDriver,
  cmd_id : UInt64,
  buf_id : UInt64,
  offset : Int32,
  indexed : Bool,
) -> Unit {
  match (self.cmds.get(cmd_id), self.buffers.get(buf_id)) {
    (Some(c), Some(b)) =>
      match (c.rpass, c.rpipe) {
        (Some(pass), Some(pipe)) => {
          if !self.flush_render_bindings(c, pass, pipe) {
            return
          }
          if indexed {
            if !c.indexed {
              self.fail_log("draw_indexed_indirect: no index buffer bound")
              return
            }
            pass.draw_indexed_indirect(b.buffer, offset.to_int())
          } else {
            pass.draw_indirect(b.buffer, offset.to_int())
          }
        }
        _ =>
          self.fail_log(
            "draw_indirect: requires an active render pass and bound pipeline",
          )
      }
    _ => self.fail_log("draw_indirect: unknown command or buffer id")
  }
}

fn WgpuJsDriver::dispatch_impl(
  self : WgpuJsDriver,
  cmd_id : UInt64,
  x : Int32,
  y : Int32,
  z : Int32,
  indirect_buf : UInt64,
  indirect_offset : Int32,
) -> Unit {
  let c = match self.cmds.get(cmd_id) {
    Some(c) => c
    None => {
      self.fail_log("dispatch: unknown command id")
      return
    }
  }
  if c.rpass is Some(_) {
    self.fail_log("dispatch: cannot dispatch while a render pass is open")
    return
  }
  let cpipe = match c.cpipe {
    Some(p) =>
      match p.compute {
        Some(cp) => cp
        None => {
          self.fail_log("dispatch: bound pipeline is not a compute pipeline")
          return
        }
      }
    None => {
      self.fail_log("dispatch: no compute pipeline bound")
      return
    }
  }
  let pass = match c.cpass {
    Some(p) => p
    None =>
      match c.encoder.begin_compute_pass() {
        Some(p) => {
          p.set_pipeline(cpipe)
          c.cpass = Some(p)
          p
        }
        None => {
          let msg = self.take_device_error(
            c.dev,
            "dispatch: beginComputePass failed",
          )
          self.fail_log(msg)
          return
        }
      }
  }
  if c.cbinds_dirty && !c.cbinds.is_empty() {
    let entries : Array[@wgpu.BindEntry] = []
    c.cbinds.each(fn(_k, entry) { entries.push(entry) })
    match c.dev.device.create_bind_group(cpipe.bind_group_layout(0), entries) {
      Some(bg) => {
        pass.set_bind_group(0, bg)
        c.cbinds_dirty = false
      }
      None => {
        let msg = self.take_device_error(
          c.dev,
          "dispatch: createBindGroup failed",
        )
        self.fail_log(msg)
        return
      }
    }
  }
  if indirect_buf != (0 : UInt64) {
    match self.buffers.get(indirect_buf) {
      Some(b) => pass.dispatch_workgroups_indirect(b.buffer, indirect_offset.to_int())
      None => self.fail_log("dispatch_indirect: unknown buffer id")
    }
  } else {
    pass.dispatch_workgroups(x.to_int(), y.to_int(), z.to_int())
  }
}

fn WgpuJsDriver::get_or_create_blit_pipeline(
  self : WgpuJsDriver,
  dev : JsDevState,
  dst_format : @wgpu_types.TextureFormat,
  filter : @wgpu_types.Filter,
) -> (@wgpu.RenderPipeline, @wgpu.Sampler)? {
  let key = dst_format.wgpu_name() + "|" + filter.wgpu_name()
  match self.blit_cache.get(key) {
    Some(pair) => Some(pair)
    None => {
      let shader = match dev.device.create_shader_module(@wgpu_common.BLIT_WGSL) {
        Some(m) => m
        None => return None
      }
      let pipe = match
        dev.device.create_render_pipeline(
          shader,
          Some(shader),
          vs_entry="vs_main",
          fs_entry="fs_main",
          color_format=dst_format,
          topology=@wgpu_types.Topology::TriangleList,
        ) {
        Some(p) => p
        None => return None
      }
      let sdesc = @wgpu_types.SamplerDesc::new(
        mag=filter,
        min=filter,
        address=@wgpu_types.AddressMode::ClampToEdge,
      )
      let sampler = match dev.device.create_sampler(desc=sdesc) {
        Some(s) => s
        None => return None
      }
      self.blit_cache[key] = (pipe, sampler)
      Some((pipe, sampler))
    }
  }
}

fn WgpuJsDriver::blit_resample_impl(
  self : WgpuJsDriver,
  cmd_id : UInt64,
  src_id : UInt64,
  dst_id : UInt64,
  filter : @types.Filter,
) -> Unit {
  let c = match self.cmds.get(cmd_id) {
    Some(c) => c
    None => {
      self.fail_log("blit: unknown command id")
      return
    }
  }
  if c.rpass is Some(_) || c.cpass is Some(_) {
    self.fail("blit: cannot blit while a render or compute pass is open")
    return
  }
  let src = match self.textures.get(src_id) {
    Some(t) => t
    None => {
      self.fail_log("blit: unknown source texture id")
      return
    }
  }
  let (dst_view, dst_fmt) = if dst_id != (0 : UInt64) {
    match self.textures.get(dst_id) {
      Some(t) => {
        t.tex.mark_rendered()
        (t.tex.create_view(), t.tex.format())
      }
      None => {
        self.fail_log("blit: unknown destination texture id")
        return
      }
    }
  } else {
    match c.swap {
      Some(sc) =>
        match sc.surface.current_texture_view() {
          Some(v) => (v, sc.surface.format())
          None => {
            let msg = self.take_device_error(
              c.dev,
              "blit_to_swapchain: getCurrentTexture failed",
            )
            self.fail_log(msg)
            return
          }
        }
      None => {
        self.fail_log("blit_to_swapchain: command buffer has no swapchain")
        return
      }
    }
  }
  let wfilter = @wgpu_common.to_wgpu_filter(filter)
  let (pipe, sampler) = match
    self.get_or_create_blit_pipeline(c.dev, dst_fmt, wfilter) {
    Some(pair) => pair
    None => {
      let msg = self.take_device_error(c.dev, "blit: pipeline creation failed")
      self.fail_log(msg)
      return
    }
  }
  let att : @wgpu.ColorAttachmentDesc = {
    view: dst_view,
    load_op: @wgpu_types.LoadOp::Clear,
    store_op: @wgpu_types.StoreOp::Store,
    r: 0.0,
    g: 0.0,
    b: 0.0,
    a: 1.0,
    resolve_view: None,
  }
  let pass = match c.encoder.begin_render_pass([att]) {
    Some(p) => p
    None => {
      let msg = self.take_device_error(c.dev, "blit: beginRenderPass failed")
      self.fail_log(msg)
      return
    }
  }
  pass.set_pipeline(pipe)
  match
    c.dev.device.create_bind_group(
      pipe.bind_group_layout(0),
      [
        @wgpu.BindEntry::Sampler(0, sampler),
        @wgpu.BindEntry::TextureView(1, src.tex.create_view()),
      ],
    ) {
    Some(bg) => {
      pass.set_bind_group(0, bg)
      pass.draw(3)
    }
    None => {
      let msg = self.take_device_error(c.dev, "blit: createBindGroup failed")
      self.fail_log(msg)
    }
  }
  let _ = pass.end()
}

fn WgpuJsDriver::finish_and_submit_impl(
  self : WgpuJsDriver,
  cmd_id : UInt64,
) -> Int32 {
  let c = match self.cmds.remove(cmd_id) {
    Some(c) => c
    None => {
      self.fail_log("submit: unknown command id")
      return (-1 : Int32)
    }
  }
  match c.rpass {
    Some(pass) => {
      let _ = pass.end()
      c.rpass = None
    }
    None => ()
  }
  match c.cpass {
    Some(pass) => {
      pass.end()
      c.cpass = None
    }
    None => ()
  }
  self.flush_all_buffers()
  let cmd_buf = match c.encoder.finish() {
    Some(cb) => cb
    None => {
      let msg = self.take_device_error(c.dev, "encoder.finish failed")
      self.fail_log(msg)
      for b in c.tmp_bufs {
        self.retired_bufs.push(b)
      }
      return (-2 : Int32)
    }
  }
  let ok = c.dev.device.submit(cmd_buf)
  for b in c.tmp_bufs {
    self.retired_bufs.push(b)
  }
  if !ok {
    let msg = self.take_device_error(c.dev, "queue.submit failed")
    self.fail_log(msg)
    return (-3 : Int32)
  }
  (0 : Int32)
}
