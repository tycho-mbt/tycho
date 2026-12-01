// Browser RHI backend — resampling blit, indirect draws and compute.
//
// Two limits of WebGPU are answered here rather than hidden:
//
//   * a plain copyTextureToTexture needs identical size and format, so any other
//     blit goes through a fullscreen-triangle sampling pass with its own pipeline,
//     created once and cached per destination format and filter;
//   * there is no indirect *count* draw. Compacting a draw list is a compute job,
//     so the count variants say what is missing instead of drawing the whole list.

const BLIT_WGSL : String =
  #|@group(0) @binding(0) var blit_sampler : sampler;
  #|@group(0) @binding(1) var blit_tex : texture_2d<f32>;
  #|struct VOut {
  #|  @builtin(position) pos : vec4<f32>,
  #|  @location(0) uv : vec2<f32>,
  #|}
  #|@vertex
  #|fn vs_main(@builtin(vertex_index) i : u32) -> VOut {
  #|  var pts = array<vec2<f32>, 3>(vec2<f32>(-1.0, -3.0), vec2<f32>(-1.0, 1.0), vec2<f32>(3.0, 1.0));
  #|  var out : VOut;
  #|  out.pos = vec4<f32>(pts[i], 0.0, 1.0);
  #|  out.uv = vec2<f32>((pts[i].x + 1.0) * 0.5, 1.0 - (pts[i].y + 1.0) * 0.5);
  #|  return out;
  #|}
  #|@fragment
  #|fn fs_main(in : VOut) -> @location(0) vec4<f32> {
  #|  return textureSample(blit_tex, blit_sampler, in.uv);
  #|}

fn ensure_blit_shader() -> Unit {
  js_set_blit_shader(BLIT_WGSL)
}

extern "js" fn js_set_blit_shader(code : String) -> Unit =
  "(code) => { globalThis.__tycho_blit_wgsl = code; }"

extern "js" fn js_blit_resample(cmd : Int, src : Int, dst : Int, linear : Bool) -> Int =
  "(id, srcId, dstId, linear) => { const r = globalThis.__tycho_rhi; const c = r && r.cmds ? r.cmds[id - 1] : null; const s = r && r.texs ? r.texs[srcId - 1] : null; if (!c || !s) return -1; if (c.pass || c.computePass) return -2; let d = null; if (dstId > 0) { d = r.texs[dstId - 1]; } else if (c.sc) { d = { tex: c.sc.ctx.getCurrentTexture(), w: c.sc.w, h: c.sc.h, fmt: c.sc.fmt }; } if (!d) return -1; r.blits = r.blits || {}; const key = d.fmt + '|' + (linear ? 'linear' : 'nearest'); if (!r.blits[key]) { const dev = c.dev.dev; const module = dev.createShaderModule({ code: globalThis.__tycho_blit_wgsl }); dev.pushErrorScope('validation'); try { const pipe = dev.createRenderPipeline({ layout: 'auto', vertex: { module, entryPoint: 'vs_main' }, fragment: { module, entryPoint: 'fs_main', targets: [{ format: d.fmt }] }, primitive: { topology: 'triangle-list' } }); const sampler = dev.createSampler({ magFilter: linear ? 'linear' : 'nearest', minFilter: linear ? 'linear' : 'nearest', addressModeU: 'clamp-to-edge', addressModeV: 'clamp-to-edge' }); r.blits[key] = { pipe, sampler }; dev.popErrorScope().then((e) => { if (e) { r.blits[key] = null; r.err = 'blit pipeline: ' + e.message; } }).catch(() => {}); } catch (e) { r.err = 'blit pipeline: ' + (e && e.message ? e.message : String(e)); return -4; } } const entry = r.blits[key]; if (!entry) return -4; try { const view = d.tex.createView(); const pass = c.encoder.beginRenderPass({ colorAttachments: [{ view, loadOp: 'clear', storeOp: 'store', clearValue: { r: 0, g: 0, b: 0, a: 1 } }] }); pass.setPipeline(entry.pipe); pass.setBindGroup(0, c.dev.dev.createBindGroup({ layout: entry.pipe.getBindGroupLayout(0), entries: [{ binding: 0, resource: entry.sampler }, { binding: 1, resource: s.tex.createView() }] })); pass.draw(3, 1, 0, 0); pass.end(); } catch (e) { r.err = 'blit pass: ' + (e && e.message ? e.message : String(e)); return -5; } return 0; }"

extern "js" fn js_draw_indirect(cmd : Int, buf : Int, offset : Int, indexed : Bool) -> Int =
  "(id, bufId, offset, indexed) => { const r = globalThis.__tycho_rhi; const c = r && r.cmds ? r.cmds[id - 1] : null; const b = r && r.bufs ? r.bufs[bufId - 1] : null; if (!c || !b || !c.pass) return -1; if (indexed) { if (!c.indexed) return -4; c.pass.drawIndexedIndirect(b.buf, offset); } else { c.pass.drawIndirect(b.buf, offset); } return 0; }"

///|
fn backend_command_buffer_blit_texture(
  cmd : UInt64,
  src : UInt64,
  dst : UInt64,
  filter : @types.Filter,
) -> Unit {
  let linear = match filter {
    Nearest => false
    Linear => true
  }
  ensure_blit_shader()
  let rc = js_blit_resample(cmd.to_int(), src.to_int(), dst.to_int(), linear)
  if rc == 0 {
    return
  }
  if rc == (-2) {
    set_error("blit: cannot blit while a render or compute pass is open")
    return
  }
  report_rc("blit_texture", rc)
}

///|
fn backend_command_buffer_blit_to_swapchain(cmd : UInt64, src : UInt64, _sc : UInt64) -> Unit {
  // Resampling into the canvas is the common 2d case: the scene is rendered at one
  // size and shown at another.
  ensure_blit_shader()
  let rc = js_blit_resample(cmd.to_int(), src.to_int(), 0, true)
  if rc == (-2) {
    set_error("blit_to_swapchain: cannot blit while a render or compute pass is open")
    return
  }
  report_rc("blit_to_swapchain", rc)
}

///|
fn backend_command_buffer_draw_indirect(
  cmd : UInt64,
  buf : UInt64,
  offset : Int32,
  _count_offset : Int32,
  _stride : Int32,
) -> Unit {
  report_rc("draw_indirect", js_draw_indirect(cmd.to_int(), buf.to_int(), offset.to_int(), false))
}

///|
fn backend_command_buffer_draw_indexed_indirect(
  cmd : UInt64,
  buf : UInt64,
  offset : Int32,
  _count_offset : Int32,
  _stride : Int32,
) -> Unit {
  report_rc(
    "draw_indexed_indirect",
    js_draw_indirect(cmd.to_int(), buf.to_int(), offset.to_int(), true),
  )
}

///|
fn backend_command_buffer_draw_indirect_count(
  cmd : UInt64,
  _buf : UInt64,
  _count : UInt64,
  _offset : Int32,
  _count_offset : Int32,
  _stride : Int32,
  _max : Int32,
) -> Unit {
  let _ = cmd
  set_error(
    "draw_indirect_count: WebGPU has no indirect count draw; the draw list must be compacted by a compute pass first",
  )
}

///|
fn backend_command_buffer_draw_indexed_indirect_count(
  cmd : UInt64,
  _buf : UInt64,
  _count : UInt64,
  _offset : Int32,
  _count_offset : Int32,
  _stride : Int32,
  _max : Int32,
) -> Unit {
  let _ = cmd
  set_error(
    "draw_indexed_indirect_count: WebGPU has no indirect count draw; the draw list must be compacted by a compute pass first",
  )
}

// Compute.
//
// `CommandBuffer::compute_pass` hands out `ComputePass { id: cmd.id }`, so these
// entry points address the same record as the render path and the compute pass is
// opened lazily on the first dispatch. Bindings are collected first and turned into
// one bind group when the pass opens, because WebGPU takes them in a single call.

extern "js" fn js_cpass_bind_pipeline(cmd : Int, pipe : Int) -> Int =
  "(id, pipeId) => { const r = globalThis.__tycho_rhi; const c = r && r.cmds ? r.cmds[id - 1] : null; const p = r && r.pipes ? r.pipes[pipeId - 1] : null; if (!c || !p || !p.pipe) return -1; c.cpipe = p; return 0; }"

extern "js" fn js_cpass_bind(key : String, cmd : Int, binding : Int, buf : Int, offset : Int, size : Int) -> Int =
  "(key, id, binding, bufId, offset, size) => { const r = globalThis.__tycho_rhi; const c = r && r.cmds ? r.cmds[id - 1] : null; const b = r && r.bufs ? r.bufs[bufId - 1] : null; if (!c || !b) return -1; c.cbinds = c.cbinds || {}; c.cbinds[key + binding] = { binding, resource: { buffer: b.buf, offset: offset, size: size > 0 ? size : undefined } }; c.cbindsDirty = true; return 0; }"

extern "js" fn js_cpass_bind_image(cmd : Int, tex : Int, binding : Int) -> Int =
  "(id, texId, binding) => { const r = globalThis.__tycho_rhi; const c = r && r.cmds ? r.cmds[id - 1] : null; const t = r && r.texs ? r.texs[texId - 1] : null; if (!c || !t) return -1; c.cbinds = c.cbinds || {}; c.cbinds['i' + binding] = { binding, resource: t.tex.createView() }; c.cbindsDirty = true; return 0; }"

extern "js" fn js_cpass_dispatch(cmd : Int, x : Int, y : Int, z : Int, indirect_buf : Int, indirect_offset : Int) -> Int =
  "(id, x, y, z, indirectBuf, indirectOffset) => { const r = globalThis.__tycho_rhi; const c = r && r.cmds ? r.cmds[id - 1] : null; if (!c) return -1; if (c.pass) return -2; if (!c.cpipe || !c.cpipe.pipe) return -3; if (!c.computePass) { c.computePass = c.encoder.beginComputePass(); c.computePass.setPipeline(c.cpipe.pipe); if (c.cbinds && c.cbindsDirty) { const entries = Object.keys(c.cbinds).map((k) => c.cbinds[k]); c.computePass.setBindGroup(0, c.dev.dev.createBindGroup({ layout: c.cpipe.pipe.getBindGroupLayout(0), entries })); c.cbindsDirty = false; } } if (indirectBuf > 0) { const b = r.bufs[indirectBuf - 1]; if (!b) return -4; c.computePass.dispatchWorkgroupsIndirect(b.buf, indirectOffset); } else { c.computePass.dispatchWorkgroups(x, y, z); } return 0; }"

extern "js" fn js_compute_pipeline(dev : Int, code : String) -> Int =
  "(devId, code) => { const r = globalThis.__tycho_rhi; const d = r && r.devs ? r.devs[devId - 1] : null; if (!d || d.state !== 1) return 0; if (!r.pipes) r.pipes = []; d.dev.pushErrorScope('validation'); let pipe = null; try { pipe = d.dev.createComputePipeline({ layout: 'auto', compute: { module: d.dev.createShaderModule({ code }), entryPoint: 'main' } }); } catch (e) { r.err = 'createComputePipeline: ' + (e && e.message ? e.message : String(e)); } const slot = { dev: d, pipe, isCompute: true, err: '', state: pipe ? 0 : 2, textureSlots: 0, textureBase: 0, samplerBase: 0, pushBinding: 0, storageBase: 0 }; r.pipes.push(slot); d.dev.popErrorScope().then((e) => { if (e) { slot.pipe = null; slot.state = 2; slot.err = 'compute pipeline: ' + e.message; r.err = slot.err; } else if (slot.state !== 2) { slot.state = 1; } }).catch(() => {}); return r.pipes.length; }"

///|
fn backend_compute_pass_bind_pipeline(cmd : UInt64, pipe : UInt64) -> Unit {
  report_rc("compute bind_pipeline", js_cpass_bind_pipeline(cmd.to_int(), pipe.to_int()))
}

///|
fn backend_compute_pass_bind_uniform(
  cmd : UInt64,
  _pipe : UInt64,
  slot : Int32,
  buf : UInt64,
  offset : Int32,
  size : Int32,
) -> Unit {
  report_rc(
    "compute bind_uniform",
    js_cpass_bind("u", cmd.to_int(), binding_of_slot(slot), buf.to_int(), offset.to_int(), size.to_int()),
  )
}

///|
fn backend_compute_pass_bind_storage(
  cmd : UInt64,
  _pipe : UInt64,
  slot : Int32,
  buf : UInt64,
  offset : Int32,
  size : Int32,
) -> Unit {
  report_rc(
    "compute bind_storage",
    js_cpass_bind("s", cmd.to_int(), binding_of_slot(slot), buf.to_int(), offset.to_int(), size.to_int()),
  )
}

///|
fn backend_compute_pass_bind_storage_image(
  cmd : UInt64,
  _pipe : UInt64,
  slot : Int32,
  tex : UInt64,
) -> Unit {
  report_rc(
    "compute bind_storage_image",
    js_cpass_bind_image(cmd.to_int(), tex.to_int(), binding_of_slot(slot)),
  )
}

///|
fn backend_compute_pass_bind_bindless_heap(
  cmd : UInt64,
  _pipe : UInt64,
  _heap : UInt64,
  _set : Int32,
) -> Unit {
  let _ = cmd
  set_error(
    "compute bind_bindless_heap: WebGPU has no bindless descriptors; a fixed-size texture array in the generated WGSL is required first",
  )
}

///|
fn backend_compute_pass_push_constants_bytes(
  cmd : UInt64,
  pipe : UInt64,
  data : Bytes,
  offset : Int32,
) -> Unit {
  backend_command_buffer_push_constants_bytes(cmd, pipe, data, offset)
}

///|
fn backend_compute_pass_push_constants_floats(
  cmd : UInt64,
  pipe : UInt64,
  data : FixedArray[Float],
  offset : Int32,
) -> Unit {
  backend_command_buffer_push_constants_floats(cmd, pipe, data, offset)
}

///|
fn backend_compute_pass_dispatch(cmd : UInt64, x : Int32, y : Int32, z : Int32) -> Unit {
  report_rc(
    "dispatch",
    js_cpass_dispatch(cmd.to_int(), x.to_int(), y.to_int(), z.to_int(), 0, 0),
  )
}

///|
fn backend_compute_pass_dispatch_indirect(cmd : UInt64, buf : UInt64, offset : Int32) -> Unit {
  report_rc(
    "dispatch_indirect",
    js_cpass_dispatch(cmd.to_int(), 0, 0, 0, buf.to_int(), offset.to_int()),
  )
}

///|
fn backend_compute_pass_transition_for_compute(cmd : UInt64, _tex : UInt64) -> Unit {
  // WebGPU tracks resource transitions itself, so recording one is a no-op rather
  // than a claim the backend cannot back up.
  let _ = cmd
}

///|
fn backend_compute_pass_write_timestamp(
  cmd : UInt64,
  _pool : UInt64,
  _index : Int32,
  _start : Bool,
) -> Unit {
  let _ = cmd
  set_error("write_timestamp: the js backend has no timestamp query support yet")
}

///|
fn backend_device_create_compute_pipeline_auto(dev : UInt64, words : FixedArray[UInt32]) -> UInt64 {
  backend_device_create_compute_pipeline(dev, words, 0, 0, 0, 0, 0)
}

///|
fn backend_device_create_compute_pipeline(
  dev : UInt64,
  words : FixedArray[UInt32],
  _uniforms : Int32,
  _textures : Int32,
  _storage : Int32,
  _storage_images : Int32,
  _accel : Int32,
) -> UInt64 {
  if words.length() == 0 {
    set_error("create_compute_pipeline: no shader was supplied")
    return (0 : UInt64)
  }
  if words[0] == (0x07230203 : UInt32) {
    set_error("create_compute_pipeline: the shader is SPIR-V; a browser needs WGSL words")
    return (0 : UInt64)
  }
  let code = js_words_to_text(words)
  if code == "" {
    set_error("create_compute_pipeline: could not decode the WGSL words")
    return (0 : UInt64)
  }
  let id = js_compute_pipeline(dev.to_int(), code)
  if id == 0 {
    let why = js_cmds_err()
    set_error(if why == "" { "create_compute_pipeline: the device is not ready yet" } else { why })
    return (0 : UInt64)
  }
  id.to_uint64()
}

///|
fn backend_command_buffer_bind_storage_image(
  cmd : UInt64,
  _pipe : UInt64,
  slot : Int32,
  tex : UInt64,
) -> Unit {
  report_rc(
    "bind_storage_image",
    js_cpass_bind_image(cmd.to_int(), tex.to_int(), binding_of_slot(slot)),
  )
}
