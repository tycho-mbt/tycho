// Browser RHI backend — command recording and the swapchain frame.
//
// WebGPU records into a `GPUCommandEncoder` and submits once; the virtual ABI
// reaches the backend one call at a time. A command buffer id therefore owns one
// encoder plus the render pass currently open on it, which is enough for the
// linear recording the ABI describes (pass, binds, draws, end pass, submit).
//
// Drawing is recorded, not executed: WebGPU validates on submit, so failures from
// this batch arrive through the error scope and land in `last_backend_error`.

extern "js" fn js_frame_begin(dev : Int, sc : Int) -> Int =
  "(devId, scId) => { const r = globalThis.__tycho_rhi; const d = r && r.devs ? r.devs[devId - 1] : null; if (!d || d.state !== 1) return 0; if (r.retired) { for (const b of r.retired) { try { b.destroy(); } catch (e) {} } r.retired = null; } if (!r.cmds) r.cmds = []; let encoder; try { encoder = d.dev.createCommandEncoder(); } catch (e) { r.err = 'createCommandEncoder failed: ' + (e && e.message ? e.message : String(e)); return 0; } r.cmds.push({ dev: d, encoder, sc: scId > 0 ? r.scs[scId - 1] : null, pass: null, pipe: null }); return r.cmds.length; }"

extern "js" fn js_cmd_begin_swapchain_pass(
  cmd : Int,
  clear_mode : Int,
  red : Float,
  green : Float,
  blue : Float,
  alpha : Float,
) -> Int =
  "(id, mode, red, green, blue, alpha) => { const r = globalThis.__tycho_rhi; const c = r && r.cmds ? r.cmds[id - 1] : null; if (!c) return -1; if (c.pass) return -2; if (!c.sc) return -3; c.binds = {}; c.bindsDirty = false; c.bindsPass = (c.bindsPass || 0) + 1; let view; try { view = c.sc.ctx.getCurrentTexture().createView(); } catch (e) { r.err = 'getCurrentTexture failed: ' + (e && e.message ? e.message : String(e)); return -4; } const loadOp = mode === 0 ? 'clear' : 'load'; const clearValue = mode === 0 ? { r: red, g: green, b: blue, a: alpha } : undefined; try { c.pass = c.encoder.beginRenderPass({ colorAttachments: [{ view, loadOp, storeOp: 'store', clearValue }] }); } catch (e) { r.err = 'beginRenderPass failed: ' + (e && e.message ? e.message : String(e)); return -5; } return 0; }"

extern "js" fn js_cmd_bind_pipeline(cmd : Int, pipe : Int) -> Int =
  "(id, pipeId) => { const r = globalThis.__tycho_rhi; const c = r && r.cmds ? r.cmds[id - 1] : null; const p = r && r.pipes ? r.pipes[pipeId - 1] : null; if (!c || !p || !p.pipe) return -1; if (p.isCompute) { c.cpipe = p; return 0; } if (!c.pass) return -1; c.pass.setPipeline(p.pipe); c.pipe = p; return 0; }"

extern "js" fn js_cmd_draw(
  cmd : Int,
  vertices : Int,
  instances : Int,
  indexed : Bool,
  first : Int,
  base_vertex : Int,
  first_instance : Int,
) -> Int =
  "(id, vertices, instances, indexed, first, baseVertex, firstInstance) => { const r = globalThis.__tycho_rhi; const c = r && r.cmds ? r.cmds[id - 1] : null; if (!c || !c.pass) return -1; if (!c.pipe) return -2; if (c.bindsDirty && c.binds) { const entries = Object.keys(c.binds).map((k) => c.binds[k]); try { c.pass.setBindGroup(0, c.dev.dev.createBindGroup({ layout: c.pipe.pipe.getBindGroupLayout(0), entries })); c.bindsDirty = false; } catch (e) { r.err = 'createBindGroup failed: ' + (e && e.message ? e.message : String(e)); return -3; } } if (indexed) { if (!c.indexed) return -4; c.pass.drawIndexed(vertices, instances, first, baseVertex, firstInstance); } else { c.pass.draw(vertices, instances, first, firstInstance); } return 0; }"

extern "js" fn js_bind_vertex(cmd : Int, slot : Int, buf : Int, offset : Int) -> Int =
  "(id, slot, bufId, offset) => { const r = globalThis.__tycho_rhi; const c = r && r.cmds ? r.cmds[id - 1] : null; const b = r && r.bufs ? r.bufs[bufId - 1] : null; if (!c || !b || !c.pass) return -1; c.pass.setVertexBuffer(slot, b.buf, offset); return 0; }"

extern "js" fn js_bind_index(cmd : Int, buf : Int, format : String, offset : Int) -> Int =
  "(id, bufId, format, offset) => { const r = globalThis.__tycho_rhi; const c = r && r.cmds ? r.cmds[id - 1] : null; const b = r && r.bufs ? r.bufs[bufId - 1] : null; if (!c || !b || !c.pass) return -1; c.pass.setIndexBuffer(b.buf, format, offset); c.indexed = true; return 0; }"

extern "js" fn js_cmd_end_pass(cmd : Int) -> Int =
  "(id) => { const r = globalThis.__tycho_rhi; const c = r && r.cmds ? r.cmds[id - 1] : null; if (!c) return -1; if (!c.pass) return 0; try { c.pass.end(); } catch (e) { r.err = 'endPass failed: ' + (e && e.message ? e.message : String(e)); return -2; } c.pass = null; return 0; }"

extern "js" fn js_frame_end(cmd : Int) -> Int =
  "(id) => { const r = globalThis.__tycho_rhi; const c = r && r.cmds ? r.cmds[id - 1] : null; if (!c) return -1; if (c.pass) { try { c.pass.end(); } catch (e) {} c.pass = null; } if (c.computePass) { try { c.computePass.end(); } catch (e) {} c.computePass = null; } if (r.bufs) { for (const b of r.bufs) { if (b) flushDirty(b); } } let buffer; try { buffer = c.encoder.finish(); } catch (e) { r.err = 'encoder.finish failed: ' + (e && e.message ? e.message : String(e)); return -2; } try { c.dev.dev.queue.submit([buffer]); } catch (e) { r.err = 'queue.submit failed: ' + (e && e.message ? e.message : String(e)); return -3; } if (c.tmpBufs) { (r.retired = r.retired || []).push(...c.tmpBufs); c.tmpBufs = null; } r.cmds[id - 1] = null; return 0; }"

extern "js" fn js_cmds_err() -> String =
  "() => { const r = globalThis.__tycho_rhi; const e = r && r.err ? r.err : ''; if (r) r.err = ''; return e; }"

extern "js" fn js_console_error(text : String) -> Unit =
  "(t) => { try { console.error('[tycho rhi] ' + t); } catch (e) {} }"

fn report_rc(what : String, rc : Int) -> Unit {
  if rc != 0 {
    let why = js_cmds_err()
    let msg = if why == "" {
      what + " failed with code " + rc.to_string()
    } else {
      what + ": " + why
    }
    set_error(msg)
    // A browser has no stderr, and this ABI returns `Unit` for most recording
    // calls: without a channel of its own, a failed bind or draw is stored and
    // then silently replaced by the next successful call. Measured cost of not
    // having this -- an empty canvas with `validation_errors() == 0`.
    js_console_error(msg)
  }
}

///|
fn backend_device_begin_commands(dev : UInt64) -> UInt64 {
  let id = js_frame_begin(dev.to_int(), 0)
  if id == 0 {
    let why = js_cmds_err()
    set_error(
      if why == "" { "begin_commands: the device is not ready yet" } else { why },
    )
    return (0 : UInt64)
  }
  id.to_uint64()
}

///|
fn backend_swapchain_begin_frame(sc : UInt64) -> UInt64 {
  backend_swapchain_begin_frame_commands(sc)
}

///|
fn backend_swapchain_begin_frame_commands(sc : UInt64) -> UInt64 {
  let dev = js_swapchain_dev(sc.to_int() - 1)
  if dev == 0 {
    set_error("begin_frame: unknown swapchain id")
    return (0 : UInt64)
  }
  let id = js_frame_begin(dev, sc.to_int())
  if id == 0 {
    let why = js_cmds_err()
    set_error(
      if why == "" { "begin_frame: the device is not ready yet" } else { why },
    )
    return (0 : UInt64)
  }
  id.to_uint64()
}

extern "js" fn js_swapchain_dev(sc : Int) -> Int =
  "(scId) => { const r = globalThis.__tycho_rhi; const s = r && r.scs ? r.scs[scId] : null; if (!s || !s.dev) return 0; const i = r.devs.indexOf(s.dev); return i < 0 ? 0 : i + 1; }"

///|
fn backend_command_buffer_begin_swapchain_pass(
  cmd : UInt64,
  _sc : UInt64,
  load_op : @types.LoadOp,
  clear : @types.ClearColor,
) -> Unit {
  let mode = match load_op {
    Clear => 0
    Load => 1
    DontCare => 1
  }
  report_rc(
    "begin_swapchain_pass",
    js_cmd_begin_swapchain_pass(
      cmd.to_int(),
      mode,
      clear.r,
      clear.g,
      clear.b,
      clear.a,
    ),
  )
}

///|
fn backend_command_buffer_end_swapchain_pass(cmd : UInt64) -> Unit {
  report_rc("end_swapchain_pass", js_cmd_end_pass(cmd.to_int()))
}

///|
fn backend_command_buffer_bind_pipeline(cmd : UInt64, pipe : UInt64) -> Unit {
  report_rc("bind_pipeline", js_cmd_bind_pipeline(cmd.to_int(), pipe.to_int()))
}

///|
fn backend_command_buffer_draw(cmd : UInt64, vertices : Int32, instances : Int32) -> Unit {
  report_rc("draw", js_cmd_draw(cmd.to_int(), vertices, instances, false, 0, 0, 0))
}

///|
fn backend_command_buffer_draw_instanced(
  cmd : UInt64,
  vertices : Int32,
  instances : Int32,
  first_vertex : Int32,
  first_instance : Int32,
) -> Unit {
  // The 2D renderer submits every batch through this entry point, so leaving it
  // as the skeleton's no-op made a frame that had bound everything correctly
  // still draw nothing -- silent in a way no error message could point at.
  report_rc(
    "draw_instanced",
    js_cmd_draw(
      cmd.to_int(),
      vertices,
      instances,
      false,
      first_vertex,
      0,
      first_instance,
    ),
  )
}

///|
fn backend_command_buffer_draw_indexed(
  cmd : UInt64,
  count : Int32,
  instances : Int32,
) -> Unit {
  backend_command_buffer_draw_indexed_full(cmd, count, instances, 0, 0, 0)
}

///|
fn backend_command_buffer_draw_indexed_full(
  cmd : UInt64,
  count : Int32,
  instances : Int32,
  first_index : Int32,
  base_vertex : Int32,
  first_instance : Int32,
) -> Unit {
  report_rc(
    "draw_indexed",
    js_cmd_draw(
      cmd.to_int(),
      count,
      instances,
      true,
      first_index,
      base_vertex,
      first_instance,
    ),
  )
}

///|
fn backend_swapchain_end_frame(_sc : UInt64, cmd : UInt64) -> Int32 {
  let rc = js_frame_end(cmd.to_int())
  report_rc("end_frame", rc)
  rc
}

///|
fn backend_swapchain_present_texture(_sc : UInt64, _tex : UInt64) -> Int32 {
  // A canvas presents itself when the frame's commands are submitted, so there is
  // nothing left to do; a real present would double-present.
  (0 : Int32)
}

///|
///|
/// A command buffer recorded outside a swapchain frame is finished and submitted by
/// the same path: there is nothing else to do with it, and WebGPU validates on
/// submit. `backend_device_end_commands` forwards here.
fn backend_device_end_commands(_dev : UInt64, cmd : UInt64) -> Int32 {
  let rc = js_frame_end(cmd.to_int())
  report_rc("end_commands", rc)
  (if rc == 0 { 0 } else { -1 } : Int32)
}

///|
fn backend_device_submit_commands(_dev : UInt64, cmd : UInt64, _fence : UInt64) -> Int32 {
  let rc = js_frame_end(cmd.to_int())
  report_rc("submit_commands", rc)
  rc
}
