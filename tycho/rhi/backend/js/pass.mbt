// Browser RHI backend — resource binding and offscreen render passes.
//
// Binding numbers follow the plan tools/gen-wgsl-shaders.py uses when it rewrites
// Vulkan GLSL into WGSL, because the generated shaders are the other half of this
// contract and neither side may guess:
//
//   texture slot k        -> binding k
//   sampler for slot k    -> binding texture_slots + k
//   push constant block   -> binding 2 * texture_slots
//
// Uniform buffers keep the binding the caller declares, which is what the std140
// blocks in the generated WGSL already carry.
//
// Readback stays on the CPU mirror. Reading a *rendered* texture would need
// copyTextureToBuffer plus mapAsync, and in this headless setup that path drops
// the GPU instance ("Instance dropped in popErrorScope"), which is worse than
// refusing: a caller that needs rendered pixels must ask the canvas.

extern "js" fn js_tex_rendered(id : Int) -> Bool =
  "(id) => { const r = globalThis.__tycho_rhi; const t = r && r.texs ? r.texs[id - 1] : null; return !!(t && t.rendered); }"

extern "js" fn js_bind_uniform(
  cmd : Int,
  buf : Int,
  binding : Int,
  offset : Int,
  size : Int,
) -> Int =
  "(id, bufId, binding, offset, size) => { const r = globalThis.__tycho_rhi; const c = r && r.cmds ? r.cmds[id - 1] : null; const b = r && r.bufs ? r.bufs[bufId - 1] : null; if (!c || !b) return -1; if (!c.binds) c.binds = {}; c.binds['u' + binding] = { binding, resource: { buffer: b.buf, offset, size } }; c.bindsDirty = true; return 0; }"

extern "js" fn js_bind_texture(cmd : Int, tex : Int, binding : Int) -> Int =
  "(id, texId, binding) => { const r = globalThis.__tycho_rhi; const c = r && r.cmds ? r.cmds[id - 1] : null; const t = r && r.texs ? r.texs[texId - 1] : null; if (!c || !t) return -1; if (!c.binds) c.binds = {}; c.binds['t' + binding] = { binding, resource: t.tex.createView() }; c.bindsDirty = true; return 0; }"

extern "js" fn js_bind_sampler(cmd : Int, binding : Int) -> Int =
  "(id, binding) => { const r = globalThis.__tycho_rhi; const c = r && r.cmds ? r.cmds[id - 1] : null; if (!c) return -1; if (!c.binds) c.binds = {}; if (!c.sampler) c.sampler = c.dev.dev.createSampler({ magFilter: 'linear', minFilter: 'linear', addressModeU: 'clamp-to-edge', addressModeV: 'clamp-to-edge' }); c.binds['s' + binding] = { binding, resource: c.sampler }; c.bindsDirty = true; return 0; }"

extern "js" fn js_pipeline_texture_slots(pipe : Int) -> Int =
  "(id) => { const r = globalThis.__tycho_rhi; const p = r && r.pipes ? r.pipes[id - 1] : null; return p && p.textureSlots ? p.textureSlots : 0; }"

extern "js" fn js_begin_render_pass(cmd : Int, spec : String) -> Int =
  "(id, spec) => { const r = globalThis.__tycho_rhi; const c = r && r.cmds ? r.cmds[id - 1] : null; if (!c) return -1; if (c.pass) return -2; const parts = spec.split('|').filter((s) => s.length > 0); const attachments = []; for (const p of parts) { const [texId, mode, rr, gg, bb, aa] = p.split(','); const t = r.texs[parseInt(texId, 10) - 1]; if (!t) return -3; t.rendered = true; attachments.push({ view: t.tex.createView(), loadOp: mode === '0' ? 'clear' : 'load', storeOp: 'store', clearValue: mode === '0' ? { r: parseFloat(rr), g: parseFloat(gg), b: parseFloat(bb), a: parseFloat(aa) } : undefined }); } if (attachments.length === 0) return -4; try { c.pass = c.encoder.beginRenderPass({ colorAttachments: attachments }); } catch (e) { r.err = 'beginRenderPass (offscreen) failed: ' + (e && e.message ? e.message : String(e)); return -5; } return 0; }"

fn binding_of_slot(slot : Int32) -> Int {
  if slot < 0 { 0 } else { slot.to_int() }
}

///|
pub fn backend_command_buffer_bind_uniform(
  cmd : UInt64,
  _pipe : UInt64,
  slot : Int32,
  buf : UInt64,
  offset : Int32,
  size : Int32,
) -> Unit {
  let rc = js_bind_uniform(
    cmd.to_int(),
    buf.to_int(),
    binding_of_slot(slot),
    offset.to_int(),
    size.to_int(),
  )
  report_rc("bind_uniform", rc)
}

///|
pub fn backend_command_buffer_bind_texture(
  cmd : UInt64,
  pipe : UInt64,
  slot : Int32,
  tex : UInt64,
  _sampler : UInt64,
) -> Unit {
  // One sampler per command buffer: WGSL carries filtering on the sampler, and the
  // RHI's sampler handles hold no state this backend reads yet.
  report_rc("bind_texture", js_bind_texture(cmd.to_int(), tex.to_int(), binding_of_slot(slot)))
  let slots = js_pipeline_texture_slots(pipe.to_int())
  report_rc(
    "bind_texture(sampler)",
    js_bind_sampler(cmd.to_int(), slots + binding_of_slot(slot)),
  )
}

///|
pub fn backend_command_buffer_bind_vertex(
  cmd : UInt64,
  slot : Int32,
  buf : UInt64,
  offset : Int32,
) -> Unit {
  report_rc(
    "bind_vertex",
    js_bind_vertex(cmd.to_int(), binding_of_slot(slot), buf.to_int(), offset.to_int()),
  )
}

///|
pub fn backend_command_buffer_bind_index(
  cmd : UInt64,
  buf : UInt64,
  kind : @types.IndexType,
  offset : Int32,
) -> Unit {
  let format = match kind {
    Uint16 => "uint16"
    Uint32 => "uint32"
  }
  report_rc("bind_index", js_bind_index(cmd.to_int(), buf.to_int(), format, offset.to_int()))
}

///|
pub fn backend_command_buffer_begin_render_pass(
  cmd : UInt64,
  targets : Array[@types.RenderTargetDesc],
  depth : @types.DepthTargetDesc,
) -> Int32 {
  if depth.texture != 0 {
    set_error("begin_render_pass: this slice has no depth attachment yet")
    return (-1 : Int32)
  }
  let mut spec = ""
  for i = 0; i < targets.length(); i = i + 1 {
    if i > 0 {
      spec = spec + "|"
    }
    let target = targets[i]
    let mode = match target.load_op {
      Clear => 0
      Load => 1
      DontCare => 1
    }
    let clear = target.clear_color
    let piece = target.texture.to_string() + "," + mode.to_string() + "," + clear.r.to_string() + "," + clear.g.to_string() + "," + clear.b.to_string() + "," + clear.a.to_string()
    spec = spec + piece
  }
  let rc = js_begin_render_pass(cmd.to_int(), spec)
  report_rc("begin_render_pass", rc)
  rc
}

///|
pub fn backend_command_buffer_end_render_pass(cmd : UInt64) -> Unit {
  report_rc("end_render_pass", js_cmd_end_pass(cmd.to_int()))
}

///|
pub fn backend_texture_readback(id : UInt64, out : FixedArray[FixedArray[Byte]]) -> Int32 {
  backend_texture_readback_mip(id, 0, out)
}

///|
/// Mirror only, and explicit about it: a rendered texture cannot be read back here.
pub fn backend_texture_readback_mip(
  id : UInt64,
  level : Int32,
  out : FixedArray[FixedArray[Byte]],
) -> Int32 {
  if level != 0 {
    set_error("the js backend mirrors level 0 only")
    return (-1 : Int32)
  }
  if js_tex_rendered(id.to_int()) {
    set_error(
      "texture readback: this texture was rendered to, and GPU readback is not available on the js backend yet (sample the canvas instead)",
    )
    return (-1 : Int32)
  }
  let size = js_tex_prop(id.to_int(), 4)
  if size < 0 {
    set_error("texture readback: unknown texture id")
    return (-1 : Int32)
  }
  let bytes = js_tex_shadow(id.to_int(), size)
  if out.length() > 0 {
    out[0] = FixedArray::makei(bytes.length(), fn(i) { bytes[i] })
  }
  (0 : Int32)
}

// Push constants have no WGSL spelling. tools/gen-wgsl-shaders.py turns the GLSL
// push block into a uniform block at binding 2 * texture_slots, so the backend
// writes the same bytes into a uniform buffer and binds it at that binding. Both
// sides read the number from the same rule, so they cannot drift.
extern "js" fn js_push_bytes(cmd : Int, pipe : Int, data : Bytes, offset : Int, len : Int) -> Int =
  "(id, pipeId, data, offset, len) => { const r = globalThis.__tycho_rhi; const c = r && r.cmds ? r.cmds[id - 1] : null; const p = r && r.pipes ? r.pipes[pipeId - 1] : null; if (!c || !p || !c.pass) return -1; if (!c.pushBuf) { try { c.pushBuf = c.dev.dev.createBuffer({ size: 256, usage: 0x40 | 0x08 }); } catch (e) { r.err = 'push constant buffer: ' + (e && e.message ? e.message : String(e)); return -2; } c.pushData = new Uint8Array(256); } const src = data.subarray(0, len); c.pushData.set(src, offset); try { c.dev.dev.queue.writeBuffer(c.pushBuf, 0, c.pushData); } catch (e) { r.err = 'push constant write: ' + (e && e.message ? e.message : String(e)); return -3; } const binding = 2 * (p.textureSlots || 0); c.binds = c.binds || {}; c.binds['u' + binding] = { binding, resource: { buffer: c.pushBuf, offset: 0, size: 256 } }; c.bindsDirty = true; return 0; }"

extern "js" fn js_push_f32(cmd : Int, pipe : Int, data : FixedArray[Float], offset : Int, len : Int) -> Int =
  "(id, pipeId, data, offset, len) => { const bytes = new Uint8Array(len * 4); const view = new DataView(bytes.buffer); for (let i = 0; i < len; i++) view.setFloat32(i * 4, data[i], true); const r = globalThis.__tycho_rhi; const c = r && r.cmds ? r.cmds[id - 1] : null; const p = r && r.pipes ? r.pipes[pipeId - 1] : null; if (!c || !p || !c.pass) return -1; if (!c.pushBuf) { try { c.pushBuf = c.dev.dev.createBuffer({ size: 256, usage: 0x40 | 0x08 }); } catch (e) { r.err = 'push constant buffer: ' + (e && e.message ? e.message : String(e)); return -2; } c.pushData = new Uint8Array(256); } c.pushData.set(bytes, offset); try { c.dev.dev.queue.writeBuffer(c.pushBuf, 0, c.pushData); } catch (e) { r.err = 'push constant write: ' + (e && e.message ? e.message : String(e)); return -3; } const binding = 2 * (p.textureSlots || 0); c.binds = c.binds || {}; c.binds['u' + binding] = { binding, resource: { buffer: c.pushBuf, offset: 0, size: 256 } }; c.bindsDirty = true; return 0; }"

extern "js" fn js_blit(cmd : Int, src : Int, dst : Int) -> Int =
  "(id, srcId, dstId) => { const r = globalThis.__tycho_rhi; const c = r && r.cmds ? r.cmds[id - 1] : null; const s = r && r.texs ? r.texs[srcId - 1] : null; if (!c || !s) return -1; let d = null; if (dstId > 0) { d = r.texs[dstId - 1]; } else if (c.sc) { d = { tex: c.sc.ctx.getCurrentTexture(), w: c.sc.w, h: c.sc.h, fmt: c.sc.fmt }; } if (!d) return -1; if (s.w !== d.w || s.h !== d.h || s.fmt !== d.fmt) return -2; try { c.encoder.copyTextureToTexture({ texture: s.tex }, { texture: d.tex }, [s.w, s.h, 1]); } catch (e) { r.err = 'copyTextureToTexture failed: ' + (e && e.message ? e.message : String(e)); return -3; } return 0; }"

///|
pub fn backend_command_buffer_push_constants_bytes(
  cmd : UInt64,
  pipe : UInt64,
  data : Bytes,
  offset : Int32,
) -> Unit {
  report_rc(
    "push_constants_bytes",
    js_push_bytes(cmd.to_int(), pipe.to_int(), data, offset.to_int(), data.length()),
  )
}

///|
pub fn backend_command_buffer_push_constants_floats(
  cmd : UInt64,
  pipe : UInt64,
  data : FixedArray[Float],
  offset : Int32,
) -> Unit {
  report_rc(
    "push_constants_floats",
    js_push_f32(cmd.to_int(), pipe.to_int(), data, offset.to_int(), data.length()),
  )
}

///|
pub fn backend_command_buffer_push_constants_mat4(
  cmd : UInt64,
  pipe : UInt64,
  value : @tycho_math.Mat4,
  offset : Int32,
) -> Unit {
  let cols = value.to_cols_array()
  report_rc(
    "push_constants_mat4",
    js_push_f32(cmd.to_int(), pipe.to_int(), cols, offset.to_int(), 16),
  )
}

///|
pub fn backend_command_buffer_blit_texture(
  cmd : UInt64,
  src : UInt64,
  dst : UInt64,
  _filter : @types.Filter,
) -> Unit {
  let rc = js_blit(cmd.to_int(), src.to_int(), dst.to_int())
  if rc == (-2) {
    set_error(
      "blit_texture: source and destination differ in size or format; that needs a sampling pass, which the js backend does not have yet",
    )
    return
  }
  report_rc("blit_texture", rc)
}

///|
pub fn backend_command_buffer_blit_to_swapchain(cmd : UInt64, src : UInt64, _sc : UInt64) -> Unit {
  let rc = js_blit(cmd.to_int(), src.to_int(), 0)
  if rc == (-2) {
    set_error(
      "blit_to_swapchain: the source must match the swapchain size and format; resampling is not implemented",
    )
    return
  }
  report_rc("blit_to_swapchain", rc)
}

///|
pub fn backend_command_buffer_bind_bindless_heap(
  cmd : UInt64,
  _pipe : UInt64,
  _heap : UInt64,
  _set_index : Int32,
) -> Unit {
  let _ = cmd
  // WebGPU has no bindless: an unbounded descriptor array cannot be expressed, and a
  // shader indexing a texture array by a runtime value only works when the array
  // size is fixed in the WGSL. Say so instead of binding nothing and drawing black.
  set_error(
    "bind_bindless_heap: WebGPU has no bindless descriptors; the js backend needs a fixed-size texture array in the generated WGSL first",
  )
}
