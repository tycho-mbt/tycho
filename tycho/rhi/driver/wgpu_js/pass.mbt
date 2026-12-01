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
// Bindings are collected per *pass*, not per command buffer. WebGPU validates one
// bind group against one pipeline layout, and a frame records several passes
// against different pipelines: a leftover storage binding from the geometry pass
// lands on a texture slot in the present pass, and the whole submission is
// rejected with "Binding entry textureView not set". Clearing the collected
// entries when a pass opens is what makes a multi-pass frame legal.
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

extern "js" fn js_begin_render_pass(cmd : Int, spec : String, depth_spec : String) -> Int =
  "(id, spec, depthSpec) => { const r = globalThis.__tycho_rhi; const c = r && r.cmds ? r.cmds[id - 1] : null; if (!c) return -1; if (c.pass) return -2; const parts = spec.split('|').filter((s) => s.length > 0); const attachments = []; for (const p of parts) { const f = p.split(','); const texId = f[0], mode = f[1], rr = f[2], gg = f[3], bb = f[4], aa = f[5], resolveId = parseInt(f[6] || '0', 10); const t = r.texs[parseInt(texId, 10) - 1]; if (!t) return -3; t.rendered = true; const a = { view: t.tex.createView(), loadOp: mode === '0' ? 'clear' : 'load', storeOp: 'store', clearValue: mode === '0' ? { r: parseFloat(rr), g: parseFloat(gg), b: parseFloat(bb), a: parseFloat(aa) } : undefined }; if (resolveId > 0) { const rt = r.texs[resolveId - 1]; if (!rt) return -7; rt.rendered = true; a.resolveTarget = rt.tex.createView(); a.storeOp = 'discard'; } attachments.push(a); } if (attachments.length === 0) return -4; const desc = { colorAttachments: attachments }; c.binds = {}; c.bindsDirty = false; c.bindsPass = (c.bindsPass || 0) + 1; if (depthSpec && depthSpec.length > 0) { const d = depthSpec.split(','); const t = r.texs[parseInt(d[0], 10) - 1]; if (!t) return -6; t.rendered = true; desc.depthStencilAttachment = { view: t.tex.createView(), depthLoadOp: d[1] === '0' ? 'clear' : 'load', depthStoreOp: d[2] === '0' ? 'discard' : 'store', depthClearValue: parseFloat(d[3]), stencilLoadOp: d[4] === '0' ? 'clear' : 'load', stencilStoreOp: d[5] === '0' ? 'discard' : 'store', stencilClearValue: parseInt(d[6], 10) }; } try { c.pass = c.encoder.beginRenderPass(desc); } catch (e) { r.err = 'beginRenderPass (offscreen) failed: ' + (e && e.message ? e.message : String(e)); return -5; } return 0; }"

fn binding_of_slot(slot : Int32) -> Int {
  if slot < 0 { 0 } else { slot.to_int() }
}

// Where slot k of `kind` lives in this pipeline's shader
// (0 texture, 1 sampler, 2 storage buffer). The numbers come from
// `PipelineDesc.layout`, so a shader that occupies its own binding numbers can be
// described instead of colliding with a global formula.
extern "js" fn js_pipeline_base(pipe : Int, kind : Int) -> Int =
  "(p, kind) => { const r = globalThis.__tycho_rhi; const h = r && r.pipes ? r.pipes[p - 1] : null; if (!h) return 0; if (kind === 1) return h.samplerBase || 0; if (kind === 2) return h.storageBase || 0; return h.textureBase || 0; }"

extern "js" fn js_pipeline_push_binding(pipe : Int) -> Int =
  "(p) => { const r = globalThis.__tycho_rhi; const h = r && r.pipes ? r.pipes[p - 1] : null; return h ? (h.pushBinding || 0) : 0; }"

extern "js" fn js_pipe_is_compute(pipe : Int) -> Bool =
  "(p) => { const r = globalThis.__tycho_rhi; const h = r && r.pipes ? r.pipes[p - 1] : null; return !!(h && h.isCompute); }"

///|
fn backend_command_buffer_bind_uniform(
  cmd : UInt64,
  pipe : UInt64,
  slot : Int32,
  buf : UInt64,
  offset : Int32,
  size : Int32,
) -> Unit {
  if js_pipe_is_compute(pipe.to_int()) {
    backend_compute_pass_bind_uniform(cmd, pipe, slot, buf, offset, size)
    return
  }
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
fn backend_command_buffer_bind_texture(
  cmd : UInt64,
  pipe : UInt64,
  slot : Int32,
  tex : UInt64,
  _sampler : UInt64,
) -> Unit {
  // One sampler per command buffer: WGSL carries filtering on the sampler, and the
  // RHI's sampler handles hold no state this backend reads yet.
  let tex_binding = js_pipeline_base(pipe.to_int(), 0) + binding_of_slot(slot)
  report_rc("bind_texture", js_bind_texture(cmd.to_int(), tex.to_int(), tex_binding))
  let sampler_binding = js_pipeline_base(pipe.to_int(), 1) + binding_of_slot(slot)
  report_rc(
    "bind_texture(sampler)",
    js_bind_sampler(cmd.to_int(), sampler_binding),
  )
}

///|
fn backend_command_buffer_bind_storage(
  cmd : UInt64,
  pipe : UInt64,
  slot : Int32,
  buf : UInt64,
  offset : Int32,
  size : Int32,
) -> Unit {
  if js_pipe_is_compute(pipe.to_int()) {
    backend_compute_pass_bind_storage(cmd, pipe, slot, buf, offset, size)
    return
  }
  // A storage binding is a bind-group entry of the same shape as a uniform one;
  // what differs is the number. `storage_base` comes from the shader's own GLSL
  // declarations (a storage buffer usually sits *before* the samplers), so slot k
  // lands exactly where the WGSL expects it.
  let binding = js_pipeline_base(pipe.to_int(), 2) + binding_of_slot(slot)
  report_rc(
    "bind_storage",
    js_bind_uniform(cmd.to_int(), buf.to_int(), binding, offset.to_int(), size.to_int()),
  )
}

///|
fn backend_command_buffer_bind_vertex(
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
fn backend_command_buffer_bind_index(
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
fn backend_command_buffer_begin_render_pass(
  cmd : UInt64,
  targets : Array[@types.RenderTargetDesc],
  depth : @types.DepthTargetDesc,
) -> Int32 {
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
    // A multisampled target resolves into a single-sampled one inside the same
    // pass; WebGPU expresses that as `resolveTarget` on the attachment. The field
    // is carried as a seventh comma-separated value, 0 meaning "no resolve".
    let resolve = match target.resolve_texture {
      Some(id) => id.to_string()
      None => "0"
    }
    let piece = target.texture.to_string() + "," + mode.to_string() + "," + clear.r.to_string() + "," + clear.g.to_string() + "," + clear.b.to_string() + "," + clear.a.to_string() + "," + resolve
    spec = spec + piece
  }
  // The depth/stencil attachment is part of the same pass object in WebGPU, so it
  // has to be described here. It used to be refused outright ("no depth
  // attachment yet"), which no 2D frame can live with: the path renderer writes
  // coverage into stencil before every cover pass.
  let depth_spec = if depth.texture == 0 {
    ""
  } else {
    let depth_mode = match depth.load_op {
      Clear => 0
      Load => 1
      DontCare => 1
    }
    let depth_store = match depth.store_op {
      Store => 1
      DontCare => 0
    }
    let stencil_mode = match depth.stencil_load_op {
      Clear => 0
      Load => 1
      DontCare => 1
    }
    let stencil_store = match depth.stencil_store_op {
      Store => 1
      DontCare => 0
    }
    depth.texture.to_string() + "," + depth_mode.to_string() + "," + depth_store.to_string() + "," + depth.clear_depth.to_string() + "," + stencil_mode.to_string() + "," + stencil_store.to_string() + "," + depth.clear_stencil.to_string()
  }
  let rc = js_begin_render_pass(cmd.to_int(), spec, depth_spec)
  report_rc("begin_render_pass", rc)
  rc
}

///|
fn backend_command_buffer_end_render_pass(cmd : UInt64) -> Unit {
  report_rc("end_render_pass", js_cmd_end_pass(cmd.to_int()))
}

///|
fn backend_texture_readback(id : UInt64, out : FixedArray[FixedArray[Byte]]) -> Int32 {
  backend_texture_readback_mip(id, 0, out)
}

// GPU readback. `mapAsync` is a promise and this ABI is synchronous, so a readback
// is a two-phase operation: the first call starts the copy and the mapping, later
// calls collect the result. `@app::read_texture` is the await; a caller that only
// wants the CPU mirror of an uploaded texture never reaches this.
//
//   js_readback_start 0 = started (or resumed), 1 = still mapping, 2 = ready,
//                     negative = failed
extern "js" fn js_readback_start(id : Int, texel : Int, bytes_per_row : Int) -> Int =
  "(id, texel, bytesPerRow) => { const r = globalThis.__tycho_rhi; const t = r.texs[id - 1]; if (!t) return -1; if (t.rb && t.rb.state === 2) return 2; if (t.rb && t.rb.state === 1) return 1; const size = bytesPerRow * t.h; let buf; try { buf = t.dev.dev.createBuffer({ size, usage: 0x01 | 0x08 }); } catch (e) { r.err = 'readback buffer: ' + (e && e.message ? e.message : String(e)); return -2; } let enc; try { enc = t.dev.dev.createCommandEncoder(); } catch (e) { r.err = 'readback encoder: ' + (e && e.message ? e.message : String(e)); return -3; } enc.copyTextureToBuffer({ texture: t.tex }, { buffer: buf, bytesPerRow, rowsPerImage: t.h }, [t.w, t.h, 1]); try { t.dev.dev.queue.submit([enc.finish()]); } catch (e) { r.err = 'readback submit: ' + (e && e.message ? e.message : String(e)); return -4; } t.rb = { state: 1, buf, texel, bytesPerRow, data: null }; buf.mapAsync(0x01, 0, size).then(() => { const src = new Uint8Array(buf.getMappedRange()); const packed = new Uint8Array(t.w * t.h * texel); for (let y = 0; y < t.h; y++) { for (let x = 0; x < t.w * texel; x++) packed[y * t.w * texel + x] = src[y * bytesPerRow + x]; } buf.unmap(); t.rb.state = 2; t.rb.data = packed; }).catch((e) => { t.rb.state = 3; t.rb.err = 'mapAsync failed: ' + (e && e.message ? e.message : String(e)); }); return 0; }"

extern "js" fn js_readback_state(id : Int) -> Int =
  "(id) => { const r = globalThis.__tycho_rhi; const t = r.texs[id - 1]; if (!t || !t.rb) return 0; return t.rb.state === 3 ? -1 : t.rb.state; }"

extern "js" fn js_readback_take(id : Int, len : Int) -> Bytes =
  "(id, len) => { const r = globalThis.__tycho_rhi; const t = r.texs[id - 1]; if (!t || !t.rb || !t.rb.data) return new Uint8Array(0); const out = new Uint8Array(len); const n = Math.min(len, t.rb.data.length); for (let i = 0; i < n; i++) out[i] = t.rb.data[i]; t.rb = null; return out; }"

extern "js" fn js_readback_error(id : Int) -> String =
  "(id) => { const r = globalThis.__tycho_rhi; const t = r.texs[id - 1]; return t && t.rb && t.rb.err ? t.rb.err : ''; }"

///|
/// Copy the texture to a buffer and start mapping it. Returns `true` when the
/// pixels are ready to be collected by the same call chain.
fn readback_texture(tex_id : Int, texel : Int, bytes_per_row : Int) -> Bool {
  let rc = js_readback_start(tex_id, texel, bytes_per_row)
  if rc < 0 {
    set_error("texture readback: could not start the GPU copy (code \{rc})")
    return false
  }
  rc == 2
}

///|
/// Mirror only, and explicit about it: a rendered texture cannot be read back here.
fn backend_texture_readback_mip(
  id : UInt64,
  level : Int32,
  out : FixedArray[FixedArray[Byte]],
) -> Int32 {
  if level != 0 {
    set_error("the js backend mirrors level 0 only")
    return (-1 : Int32)
  }
  let tex_id = id.to_int()
  let shadow_size = js_tex_prop(tex_id, 4)
  if shadow_size < 0 {
    set_error("texture readback: unknown texture id")
    return (-1 : Int32)
  }
  if !js_tex_rendered(tex_id) {
    // Never rendered to: the CPU mirror is authoritative and already exact.
    let bytes = js_tex_shadow(tex_id, shadow_size)
    if out.length() > 0 {
      out[0] = FixedArray::makei(bytes.length(), fn(i) { bytes[i] })
    }
    return (0 : Int32)
  }
  let texel = texel_bytes(backend_texture_format(id))
  let w = js_tex_prop(tex_id, 0)
  let h = js_tex_prop(tex_id, 1)
  if w <= 0 || h <= 0 {
    set_error("texture readback: the texture has no extent")
    return (-1 : Int32)
  }
  // WebGPU requires the staging rows to be a multiple of 256 bytes; the packed
  // result strips that padding back out.
  let rows = (w * texel + 255) / 256 * 256
  if !readback_texture(tex_id, texel, rows) {
    let state = js_readback_state(tex_id)
    if state < 0 {
      let why = js_readback_error(tex_id)
      set_error(
        if why == "" { "texture readback: the GPU mapping failed" } else { why },
      )
      return (-1 : Int32)
    }
    set_error("texture readback: queued; call again once the mapping resolves")
    return (-1 : Int32)
  }
  let len = w * h * texel
  let bytes = js_readback_take(tex_id, len)
  if out.length() > 0 {
    out[0] = FixedArray::makei(bytes.length(), fn(i) { bytes[i] })
  }
  (0 : Int32)
}

// Push constants have no WGSL spelling. tools/gen-wgsl-shaders.py turns the GLSL
// push block into a uniform block, and both entry points below bind the written
// bytes at `PipelineDesc.layout.push` -- the number the generator recorded for
// that pipeline, not a formula. A shader with storage buffers or more than one
// texture lands its push block wherever the shader actually has room, and the
// renderer copies that number into the descriptor (see `2d/shader_choice.mbt`).
//
// Each write gets its own buffer. A single shared 256-byte buffer is not enough,
// and this was measured the hard way: Vulkan push constants are per-draw state,
// while a uniform buffer is read when the draw *executes*. A frame records its
// geometry passes and its present pass into one command buffer, so one shared
// buffer meant every draw in that frame read the last write -- every batch drew
// with the previous batch's transform, and the picture came out empty.
extern "js" fn js_push_bytes(cmd : Int, pipe : Int, data : Bytes, offset : Int, len : Int) -> Int =
  "(id, pipeId, data, offset, len) => { const r = globalThis.__tycho_rhi; const c = r && r.cmds ? r.cmds[id - 1] : null; const p = r && r.pipes ? r.pipes[pipeId - 1] : null; if (!c || !p || !c.pass) return -1; const src = data.subarray(0, len); let buf; try { buf = c.dev.dev.createBuffer({ size: 256, usage: 0x40 | 0x08 }); c.dev.dev.queue.writeBuffer(buf, offset, src); } catch (e) { r.err = 'push constant buffer: ' + (e && e.message ? e.message : String(e)); return -2; } (c.tmpBufs = c.tmpBufs || []).push(buf); const binding = p.pushBinding || 0; c.binds = c.binds || {}; c.binds['u' + binding] = { binding, resource: { buffer: buf, offset: 0, size: 256 } }; c.bindsDirty = true; return 0; }"

extern "js" fn js_push_f32(cmd : Int, pipe : Int, data : FixedArray[Float], offset : Int, len : Int) -> Int =
  "(id, pipeId, data, offset, len) => { const bytes = new Uint8Array(len * 4); const view = new DataView(bytes.buffer); for (let i = 0; i < len; i++) view.setFloat32(i * 4, data[i], true); const r = globalThis.__tycho_rhi; const c = r && r.cmds ? r.cmds[id - 1] : null; const p = r && r.pipes ? r.pipes[pipeId - 1] : null; if (!c || !p || !c.pass) return -1; let buf; try { buf = c.dev.dev.createBuffer({ size: 256, usage: 0x40 | 0x08 }); c.dev.dev.queue.writeBuffer(buf, offset, bytes); } catch (e) { r.err = 'push constant buffer: ' + (e && e.message ? e.message : String(e)); return -2; } (c.tmpBufs = c.tmpBufs || []).push(buf); const binding = p.pushBinding || 0; c.binds = c.binds || {}; c.binds['u' + binding] = { binding, resource: { buffer: buf, offset: 0, size: 256 } }; c.bindsDirty = true; return 0; }"

extern "js" fn js_blit(cmd : Int, src : Int, dst : Int) -> Int =
  "(id, srcId, dstId) => { const r = globalThis.__tycho_rhi; const c = r && r.cmds ? r.cmds[id - 1] : null; const s = r && r.texs ? r.texs[srcId - 1] : null; if (!c || !s) return -1; let d = null; if (dstId > 0) { d = r.texs[dstId - 1]; } else if (c.sc) { d = { tex: c.sc.ctx.getCurrentTexture(), w: c.sc.w, h: c.sc.h, fmt: c.sc.fmt }; } if (!d) return -1; if (s.w !== d.w || s.h !== d.h || s.fmt !== d.fmt) return -2; try { c.encoder.copyTextureToTexture({ texture: s.tex }, { texture: d.tex }, [s.w, s.h, 1]); } catch (e) { r.err = 'copyTextureToTexture failed: ' + (e && e.message ? e.message : String(e)); return -3; } return 0; }"

///|
fn backend_command_buffer_push_constants_bytes(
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
fn backend_command_buffer_push_constants_floats(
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
fn backend_command_buffer_push_constants_mat4(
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
fn backend_command_buffer_bind_bindless_heap(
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
