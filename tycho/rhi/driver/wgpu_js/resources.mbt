// Browser WebGPU RHI driver — device, swapchain, buffers, textures, samplers,
// and graphics/compute pipelines (built on `tycho_webgpu/js` + `wgpu_common`).

fn js_empty_caps() -> @types.DeviceCapabilities {
  {
    device_name: "",
    is_discrete: false,
    api_version: (0 : UInt32),
    driver_version: (0 : UInt32),
    max_image_dimension_2d: 0,
    max_framebuffer_samples: 4,
    max_sampler_anisotropy: (1.0 : Float),
    min_uniform_buffer_offset_alignment: 256,
    supports_anisotropy: false,
    supports_indirect_draw: false,
    supports_bindless: false,
    supports_mesh_shader: false,
    supports_ray_query: false,
  }
}

fn WgpuJsDriver::create_device_impl(
  self : WgpuJsDriver,
  desc : @types.DeviceDesc,
) -> UInt64 {
  if !@wgpu.available() {
    self.fail("this browser has no navigator.gpu")
    return (0 : UInt64)
  }
  let device = @wgpu.Device::request(desc.app_name)
  self.devices.insert({ device, default_sampler: None })
}

fn WgpuJsDriver::device_capabilities_impl(
  self : WgpuJsDriver,
  dev_id : UInt64,
) -> @types.DeviceCapabilities {
  match self.devices.get(dev_id) {
    None => js_empty_caps()
    Some(d) =>
      match d.device.state() {
        @wgpu.DeviceState::Pending => js_empty_caps()
        @wgpu.DeviceState::Failed => {
          let _ = self.take_device_error(
            d,
            "WebGPU adapter or device request failed",
          )
          js_empty_caps()
        }
        @wgpu.DeviceState::Ready =>
          {
            ..js_empty_caps(),
            device_name: d.device.adapter_name(),
            max_image_dimension_2d: d.device.max_texture_dimension_2d(),
            min_uniform_buffer_offset_alignment: d.device.min_uniform_buffer_offset_alignment(),
          }
      }
  }
}

fn WgpuJsDriver::create_swapchain_impl(
  self : WgpuJsDriver,
  dev_id : UInt64,
  desc : @types.SwapchainDesc,
) -> UInt64 {
  let d = match self.devices.get(dev_id) {
    Some(d) => d
    None => {
      self.fail("create_swapchain: unknown WebGPU-js device id")
      return (0 : UInt64)
    }
  }
  if !d.device.is_ready() {
    // Device is still pending Promise resolution; do not set an error so
    // polling callers distinguish "not ready yet" from "failed".
    return (0 : UInt64)
  }
  match @wgpu.Surface::create_canvas(d.device, desc.title, desc.width, desc.height) {
    Some(surface) => self.swaps.insert({ dev: d, surface })
    None => {
      let _ = self.take_device_error(
        d,
        "could not open a WebGPU canvas context",
      )
      (0 : UInt64)
    }
  }
}

fn WgpuJsDriver::create_buffer_impl(
  self : WgpuJsDriver,
  dev_id : UInt64,
  size : Int,
  usage : @types.BufferUsage,
) -> UInt64 {
  let d = match self.devices.get(dev_id) {
    Some(d) => d
    None => {
      self.fail("create_buffer: unknown WebGPU-js device id")
      return (0 : UInt64)
    }
  }
  let wusage = @wgpu_common.to_wgpu_buffer_usage(usage, always_copy=true)
  match d.device.create_buffer(size, wusage) {
    Some(buffer) => self.buffers.insert({ buffer, })
    None => {
      let _ = self.take_device_error(
        d,
        "create_buffer: the device is not ready yet",
      )
      (0 : UInt64)
    }
  }
}

fn WgpuJsDriver::create_texture_impl(
  self : WgpuJsDriver,
  dev_id : UInt64,
  desc : @types.TextureDesc,
  data : Bytes,
) -> UInt64 {
  let d = match self.devices.get(dev_id) {
    Some(d) => d
    None => {
      self.fail("create_texture: unknown WebGPU-js device id")
      return (0 : UInt64)
    }
  }
  let layers = @wgpu_common.layer_count(desc.dimension)
  let mips = @wgpu_common.resolve_mip_levels(
    desc.width,
    desc.height,
    desc.mip_levels,
  )
  let wfmt = @wgpu_common.to_wgpu_format(desc.format)
  let samples = @wgpu_common.to_wgpu_samples(desc.samples)
  let wusage = @wgpu_common.to_wgpu_texture_usage(
    desc.usage,
    desc.format,
    superset=true,
  )
  let tex = match
    d.device.create_texture(
      desc.width,
      desc.height,
      layers,
      wfmt,
      samples,
      wusage,
      mips,
    ) {
    Some(t) => t
    None => {
      let _ = self.take_device_error(
        d,
        "create_texture: the device is not ready yet",
      )
      return (0 : UInt64)
    }
  }
  if data.length() > 0 && !@wgpu_common.is_depth_format(desc.format) {
    let rc = tex.write_subregion(0, 0, desc.width, desc.height, 0, 0, data)
    if rc != 0 {
      let _ = self.take_device_error(
        d,
        "create_texture: initial upload failed with code \{rc}",
      )
      tex.destroy()
      return (0 : UInt64)
    }
  }
  self.textures.insert({ tex, dev: d })
}

fn WgpuJsDriver::readback_texture_mip_impl(
  self : WgpuJsDriver,
  id : UInt64,
  level : Int32,
  out : FixedArray[FixedArray[Byte]],
) -> Int32 {
  if level != 0 {
    self.fail("the js backend mirrors level 0 only")
    return (-1 : Int32)
  }
  let t = match self.textures.get(id) {
    Some(t) => t
    None => {
      self.fail("texture readback: unknown texture id")
      return (-1 : Int32)
    }
  }
  if !t.tex.is_rendered() {
    let bytes = t.tex.read_shadow()
    if out.length() > 0 {
      out[0] = FixedArray::makei(bytes.length(), fn(i) { bytes[i] })
    }
    return (0 : Int32)
  }
  let w = t.tex.width()
  let h = t.tex.height()
  if w <= 0 || h <= 0 {
    self.fail("texture readback: the texture has no extent")
    return (-1 : Int32)
  }
  let bpr = @wgpu_common.aligned_bytes_per_row(w, t.tex.format().texel_bytes())
  let rc = t.tex.start_gpu_readback(bpr)
  if rc < 0 {
    let _ = self.take_device_error(
      t.dev,
      "texture readback: could not start the GPU copy (code \{rc})",
    )
    return (-1 : Int32)
  }
  if rc != 2 {
    let state = t.tex.readback_state()
    if state < 0 {
      let why = t.tex.readback_error()
      self.fail(
        if why == "" {
          "texture readback: the GPU mapping failed"
        } else {
          why
        },
      )
      return (-1 : Int32)
    }
    self.fail("texture readback: queued; call again once the mapping resolves")
    return (-1 : Int32)
  }
  let bytes = t.tex.take_readback()
  if out.length() > 0 {
    out[0] = FixedArray::makei(bytes.length(), fn(i) { bytes[i] })
  }
  (0 : Int32)
}

fn WgpuJsDriver::create_sampler_impl(
  self : WgpuJsDriver,
  dev_id : UInt64,
  desc : @types.SamplerDesc,
) -> UInt64 {
  let d = match self.devices.get(dev_id) {
    Some(d) => d
    None => {
      self.fail("create_sampler: unknown WebGPU-js device id")
      return (0 : UInt64)
    }
  }
  let wdesc = match
    @wgpu_common.to_wgpu_sampler_desc(desc, allow_border_clamp=true) {
    Ok(sd) => sd
    Err(msg) => {
      self.fail(msg)
      return (0 : UInt64)
    }
  }
  match d.device.create_sampler(desc=wdesc) {
    Some(sampler) => self.samplers.insert({ sampler, })
    None => {
      let _ = self.take_device_error(
        d,
        "create_sampler: the device is not ready, or WebGPU rejected the descriptor",
      )
      (0 : UInt64)
    }
  }
}

fn WgpuJsDriver::create_graphics_pipeline_impl(
  self : WgpuJsDriver,
  dev_id : UInt64,
  desc : @types.PipelineDesc,
  fallback_format : @types.TextureFormat?,
) -> UInt64 {
  let d = match self.devices.get(dev_id) {
    Some(d) => d
    None => {
      self.fail("create_graphics_pipeline: unknown WebGPU-js device id")
      return (0 : UInt64)
    }
  }
  let targets = desc.color_target_states()
  if targets.length() != 1 {
    self.fail(
      "create_graphics_pipeline: exactly one colour target is supported for now",
    )
    return (0 : UInt64)
  }
  let target = targets[0]
  let color_fmt = match target.format {
    Some(f) => f
    None =>
      match fallback_format {
        Some(f) => f
        None => {
          self.fail("create_graphics_pipeline: the colour target has no format")
          return (0 : UInt64)
        }
      }
  }
  let vert_wgsl = match @wgpu_common.validate_wgsl_words(desc.vert, "vertex") {
    Ok(text) => text
    Err(msg) => {
      self.fail("create_graphics_pipeline: \{msg}")
      return (0 : UInt64)
    }
  }
  let frag_wgsl = match @wgpu_common.validate_wgsl_words(desc.frag, "fragment") {
    Ok(text) => text
    Err(msg) => {
      self.fail("create_graphics_pipeline: \{msg}")
      return (0 : UInt64)
    }
  }
  let vs = match d.device.create_shader_module(vert_wgsl) {
    Some(m) => m
    None => {
      let _ = self.take_device_error(
        d,
        "create_graphics_pipeline: vertex shader creation failed",
      )
      return (0 : UInt64)
    }
  }
  let fs = match d.device.create_shader_module(frag_wgsl) {
    Some(m) => m
    None => {
      let _ = self.take_device_error(
        d,
        "create_graphics_pipeline: fragment shader creation failed",
      )
      return (0 : UInt64)
    }
  }
  let vlayouts = @wgpu_common.to_wgpu_vertex_layouts(desc)
  let blend = @wgpu_common.to_wgpu_blend_state(target)
  let ds : @wgpu_types.DepthStencilState? = match desc.depth_stencil {
    Some(st) => Some(@wgpu_common.to_wgpu_depth_stencil(st))
    None => None
  }
  let pipe = match
    d.device.create_render_pipeline(
      vs,
      Some(fs),
      vs_entry=desc.vert_entry,
      fs_entry=desc.frag_entry,
      color_format=@wgpu_common.to_wgpu_format(color_fmt),
      color_write=target.write,
      topology=@wgpu_common.to_wgpu_topology(desc.raster.topology),
      cull_mode=@wgpu_common.to_wgpu_cull_mode(desc.raster.cull_mode),
      front_face=@wgpu_common.to_wgpu_front_face(desc.raster.front_face),
      samples=@wgpu_common.to_wgpu_samples(desc.raster.samples),
      vertex_layouts=vlayouts,
      blend~,
      depth_stencil=ds,
    ) {
    Some(p) => p
    None => {
      let _ = self.take_device_error(
        d,
        "create_graphics_pipeline: the device is not ready yet",
      )
      return (0 : UInt64)
    }
  }
  let plan = @wgpu_common.plan_pipeline_bindings(desc)
  // The desc's binding arrays come from SPIR-V reflection, whose binding
  // numbers differ from the WGSL the browser actually compiles (the generator
  // remaps them). Reflect the WGSL itself so texture slots resolve to the
  // real `@group(0)` bindings, including sparse layouts like filter_arithmetic
  // (textures at 0 and 2 with a storage buffer at 1).
  let vb = @wgpu_common.reflect_wgsl_stage(vert_wgsl, 1)
  let fb = @wgpu_common.reflect_wgsl_stage(frag_wgsl, 2)
  let merged = @wgpu_common.merge_wgsl_bindings(vb, fb)
  let t_list : Array[Int] = []
  for b in merged {
    if b.kind == 6 || b.kind == 7 || b.kind == 10 {
      t_list.push(b.binding)
    }
  }
  t_list.sort()
  let wgsl_texture_bindings = FixedArray::makei(t_list.length(), fn(i) { t_list[i] })
  let plan = {
    ..plan,
    texture_bindings: wgsl_texture_bindings,
    texture_slots: wgsl_texture_bindings.length(),
  }
  self.pipelines.insert({ render: Some(pipe), compute: None, plan })
}

fn WgpuJsDriver::create_compute_pipeline_impl(
  self : WgpuJsDriver,
  dev_id : UInt64,
  words : FixedArray[UInt32],
) -> UInt64 {
  let d = match self.devices.get(dev_id) {
    Some(d) => d
    None => {
      self.fail("create_compute_pipeline: unknown WebGPU-js device id")
      return (0 : UInt64)
    }
  }
  let code = match @wgpu_common.validate_wgsl_words(words, "compute") {
    Ok(text) => text
    Err(msg) => {
      self.fail("create_compute_pipeline: \{msg}")
      return (0 : UInt64)
    }
  }
  let shader = match d.device.create_shader_module(code) {
    Some(m) => m
    None => {
      let _ = self.take_device_error(
        d,
        "create_compute_pipeline: shader creation failed",
      )
      return (0 : UInt64)
    }
  }
  let pipe = match d.device.create_compute_pipeline(shader, entry="main") {
    Some(p) => p
    None => {
      let _ = self.take_device_error(
        d,
        "create_compute_pipeline: the device is not ready yet",
      )
      return (0 : UInt64)
    }
  }
  let empty_plan : @wgpu_common.BindingPlan = {
    uniform_bindings: FixedArray::make(0, 0),
    texture_bindings: FixedArray::make(0, 0),
    texture_slots: 0,
    texture_base: 0,
    sampler_base: 0,
    storage_base: 0,
    push_binding: 0,
    push_bytes: 0,
  }
  self.pipelines.insert({ render: None, compute: Some(pipe), plan: empty_plan })
}
