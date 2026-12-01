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

extern "js" fn js_compute_pipeline(dev : Int, code : String, entry : String) -> Int =
  "(devId, code, entryPoint) => { const r = globalThis.__tycho_rhi; const d = r && r.devs ? r.devs[devId - 1] : null; if (!d || d.state !== 1) return 0; if (!r.cpipes) r.cpipes = []; d.dev.pushErrorScope('validation'); let pipe = null; try { pipe = d.dev.createComputePipeline({ layout: 'auto', compute: { module: d.dev.createShaderModule({ code }), entryPoint } }); } catch (e) { r.err = 'createComputePipeline: ' + (e && e.message ? e.message : String(e)); } r.cpipes.push({ dev: d, pipe }); d.dev.popErrorScope().then((e) => { if (e) r.err = 'compute pipeline: ' + e.message; }).catch(() => {}); return r.cpipes.length; }"

extern "js" fn js_dispatch(cmd : Int, x : Int, y : Int, z : Int) -> Int =
  "(id, x, y, z) => { const r = globalThis.__tycho_rhi; const c = r && r.cmds ? r.cmds[id - 1] : null; if (!c) return -1; if (c.pass) return -2; if (!c.cpipe || !c.cpipe.pipe) return -3; if (!c.computePass) { c.computePass = c.encoder.beginComputePass(); if (c.bindsDirty && c.binds) { const entries = Object.keys(c.binds).map((k) => c.binds[k]); c.computePass.setBindGroup(0, c.dev.dev.createBindGroup({ layout: c.cpipe.pipe.getBindGroupLayout(0), entries })); c.bindsDirty = false; } c.computePass.setPipeline(c.cpipe.pipe); } c.computePass.dispatchWorkgroups(x, y, z); return 0; }"

extern "js" fn js_bind_storage_image(cmd : Int, tex : Int, binding : Int) -> Int =
  "(id, texId, binding) => { const r = globalThis.__tycho_rhi; const c = r && r.cmds ? r.cmds[id - 1] : null; const t = r && r.texs ? r.texs[texId - 1] : null; if (!c || !t) return -1; if (!c.binds) c.binds = {}; c.binds['i' + binding] = { binding, resource: t.tex.createView() }; c.bindsDirty = true; return 0; }"

extern "js" fn js_end_compute(cmd : Int) -> Int =
  "(id) => { const r = globalThis.__tycho_rhi; const c = r && r.cmds ? r.cmds[id - 1] : null; if (!c || !c.computePass) return 0; try { c.computePass.end(); } catch (e) { r.err = 'compute pass end: ' + (e && e.message ? e.message : String(e)); return -1; } c.computePass = null; return 0; }"

///|
pub fn backend_command_buffer_blit_texture(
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
pub fn backend_command_buffer_blit_to_swapchain(cmd : UInt64, src : UInt64, _sc : UInt64) -> Unit {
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
pub fn backend_command_buffer_draw_indirect(
  cmd : UInt64,
  buf : UInt64,
  offset : Int32,
  _count_offset : Int32,
  _stride : Int32,
) -> Unit {
  report_rc("draw_indirect", js_draw_indirect(cmd.to_int(), buf.to_int(), offset.to_int(), false))
}

///|
pub fn backend_command_buffer_draw_indexed_indirect(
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
pub fn backend_command_buffer_draw_indirect_count(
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
pub fn backend_command_buffer_draw_indexed_indirect_count(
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
