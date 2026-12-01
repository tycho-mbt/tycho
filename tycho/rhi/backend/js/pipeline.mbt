// Browser RHI backend — graphics pipeline batch.
//
// Shader artifacts: the browser WebGPU API accepts WGSL only, while the RHI blob
// channel carries SPIR-V for the Vulkan path. The established convention in this
// repository (see `wgpu_backend.mbt` and `tools/gen-wgsl-shaders.py`) is that WGSL
// rides the same `FixedArray[UInt32]` as UTF-8 text zero-padded to a 4-byte
// boundary, so `PipelineDesc` is unchanged and the backend decides what it can
// read. A SPIR-V blob is rejected by magic number instead of being handed to
// `createShaderModule`, where it would only produce a cryptic validation error.
//
// Scope of this slice: one colour target, no depth, no blending, no push
// constants, and the bind group layout is derived from the WGSL (`layout: "auto"`).
// Everything outside that fails with a message naming the missing piece, which is
// the same slice the legacy WebGPU backend started from -- it keeps the batch
// reviewable and the failures legible.

extern "js" fn js_words_to_text(words : FixedArray[UInt32]) -> String =
  "(w) => { if (!w || w.length === 0) return ''; const bytes = new Uint8Array(w.length * 4); for (let i = 0; i < w.length; i++) { const v = w[i] >>> 0; bytes[i * 4] = v & 0xff; bytes[i * 4 + 1] = (v >>> 8) & 0xff; bytes[i * 4 + 2] = (v >>> 16) & 0xff; bytes[i * 4 + 3] = (v >>> 24) & 0xff; } let end = bytes.length; while (end > 0 && bytes[end - 1] === 0) end--; try { return new TextDecoder().decode(bytes.subarray(0, end)); } catch (e) { return ''; } }"

extern "js" fn js_pipeline_create(
  dev : Int,
  vert : String,
  frag : String,
  vert_entry : String,
  frag_entry : String,
  topology : String,
  cull : String,
  front : String,
  samples : Int,
  color_format : String,
  vertex_spec : String,
  texture_slots : Int,
  depth_spec : String,
) -> Int =
  "(devId, vert, frag, vEntry, fEntry, topology, cull, front, samples, colorFormat, vertexSpec, textureSlots, depthSpec) => { const r = globalThis.__tycho_rhi; const d = r && r.devs ? r.devs[devId - 1] : null; if (!d || d.state !== 1) return 0; if (!r.pipes) r.pipes = []; const parse = (spec) => { if (!spec) return []; return spec.split('|').filter((s) => s.length > 0).map((buf) => { const [stride, step, attrs] = buf.split(':'); const attributes = attrs && attrs.length > 0 ? attrs.split(',').map((a) => { const [fmt, loc, off] = a.split('@'); return { format: fmt, shaderLocation: parseInt(loc, 10), offset: parseInt(off, 10) }; }) : []; return { arrayStride: parseInt(stride, 10), stepMode: step === 'instance' ? 'instance' : 'vertex', attributes }; }); }; const entry = { module: d.dev.createShaderModule({ code: vert }), entryPoint: vEntry, buffers: parse(vertexSpec) }; const fragment = { module: d.dev.createShaderModule({ code: frag }), entryPoint: fEntry, targets: [{ format: colorFormat }] }; d.dev.pushErrorScope('validation'); let pipe = null; let err = ''; const pdesc = { layout: 'auto', vertex: entry, fragment, primitive: { topology, cullMode: cull, frontFace: front }, multisample: { count: samples } }; if (depthSpec && depthSpec.length > 0) { const p = depthSpec.split('|'); const face = (a) => ({ compare: a[3], failOp: a[0], depthFailOp: a[2], passOp: a[1] }); const ds = { format: p[0], depthWriteEnabled: p[1] === '1', depthCompare: p[2] }; if (p[3] === '1') { ds.stencilFront = face(p[4].split(',')); ds.stencilBack = face(p[5].split(',')); const masks = p[6].split(','); ds.stencilReadMask = parseInt(masks[0], 10); ds.stencilWriteMask = parseInt(masks[1], 10); } pdesc.depthStencil = ds; } try { pipe = d.dev.createRenderPipeline(pdesc); } catch (e) { err = 'createRenderPipeline threw: ' + (e && e.message ? e.message : String(e)); } const slot = { dev: d, pipe, err, state: pipe ? 0 : 2, textureSlots }; r.pipes.push(slot); d.dev.popErrorScope().then((e) => { if (e) { slot.state = 2; slot.err = 'pipeline validation failed: ' + e.message; r.err = slot.err; } else if (slot.state !== 2) { slot.state = 1; } }).catch((e) => { slot.state = 2; slot.err = 'popErrorScope failed: ' + (e && e.message ? e.message : String(e)); r.err = slot.err; }); return r.pipes.length; }"

extern "js" fn js_pipeline_destroy(id : Int) -> Unit =
  "(id) => { const r = globalThis.__tycho_rhi; const p = r && r.pipes ? r.pipes[id - 1] : null; if (!p) return; r.pipes[id - 1] = null; }"

fn vertex_format_name(fmt : @types.VertexFormat) -> String {
  match fmt {
    Float1 => "float32"
    Float2 => "float32x2"
    Float3 => "float32x3"
    Float4 => "float32x4"
    Int1 => "sint32"
    Uint1 => "uint32"
    Unorm8x4 => "unorm8x4"
    Uint16x4 => "uint16x4"
  }
}

fn topology_name(topo : @types.PrimitiveTopology) -> String {
  match topo {
    TriangleList => "triangle-list"
    TriangleStrip => "triangle-strip"
    LineList => "line-list"
    LineStrip => "line-strip"
    PointList => "point-list"
  }
}

fn cull_name(mode : @types.CullMode) -> String {
  match mode {
    None => "none"
    Back => "back"
    Front => "front"
  }
}

fn front_name(face : @types.FrontFace) -> String {
  match face {
    Clockwise => "cw"
    CounterClockwise => "ccw"
  }
}

// "stride:step:fmt@loc@off,fmt@loc@off|..." -- one segment per vertex buffer.
fn vertex_spec(layouts : Array[@types.VertexBufferLayout]) -> String {
  let mut out = ""
  for i = 0; i < layouts.length(); i = i + 1 {
    if i > 0 {
      out = out + "|"
    }
    let layout = layouts[i]
    let step = match layout.step_mode {
      Vertex => "vertex"
      Instance => "instance"
    }
    out = out + layout.stride.to_string() + ":" + step + ":"
    for j = 0; j < layout.attributes.length(); j = j + 1 {
      if j > 0 {
        out = out + ","
      }
      let attr = layout.attributes[j]
      let part = vertex_format_name(attr.format) + "@" + attr.location.to_string() + "@" + attr.offset.to_string()
      out = out + part
    }
  }
  out
}

///|
fn stencil_op_name(op : @types.StencilOp) -> String {
  match op {
    Keep => "keep"
    Zero => "zero"
    Replace => "replace"
    IncrementAndClamp => "increment-clamp"
    DecrementAndClamp => "decrement-clamp"
    Invert => "invert"
    IncrementAndWrap => "increment-wrap"
    DecrementAndWrap => "decrement-wrap"
  }
}

///|
fn stencil_face_spec(face : @types.StencilFaceState) -> String {
  stencil_op_name(face.fail_op) +
  "," +
  stencil_op_name(face.pass_op) +
  "," +
  stencil_op_name(face.depth_fail_op) +
  "," +
  compare_name(face.compare_op)
}

///|
// "format|depthWrite|compare|0|front...|back...|compareMask|writeMask" -- one
// string for the whole depth/stencil state, parsed in JS like `vertex_spec`.
fn depth_spec(ds : @types.DepthStencilState) -> String {
  let fmt = match ds.format {
    Some(f) => wgpu_format(f)
    None =>
      match ds.stencil {
        Some(_) => "depth24plus-stencil8"
        None => "depth24plus"
      }
  }
  let (has_stencil, front, back, masks) = match ds.stencil {
    Some(st) =>
      (
        "1",
        stencil_face_spec(st.front),
        stencil_face_spec(st.back),
        st.compare_mask.to_int().to_string() + "," + st.write_mask.to_int().to_string(),
      )
    None => ("0", ",,,", ",,,", "255,255")
  }
  fmt +
  "|" +
  (if ds.write { "1" } else { "0" }) +
  "|" +
  compare_name(ds.compare) +
  "|" +
  has_stencil +
  "|" +
  front +
  "|" +
  back +
  "|" +
  masks
}

fn shader_text(words : FixedArray[UInt32], stage : String) -> String? {
  if words.length() == 0 {
    set_error("create_graphics_pipeline: no \{stage} shader was supplied")
    return None
  }
  if words[0] == (0x07230203 : UInt32) {
    set_error(
      "create_graphics_pipeline: the \{stage} shader is SPIR-V, which a browser cannot consume; pass WGSL words (tools/gen-wgsl-shaders.py emits them)",
    )
    return None
  }
  let text = js_words_to_text(words)
  if text == "" {
    set_error("create_graphics_pipeline: could not decode the \{stage} WGSL words")
    return None
  }
  Some(text)
}

///|
pub fn backend_device_create_graphics_pipeline(
  dev : UInt64,
  desc : @types.PipelineDesc,
) -> UInt64 {
  if desc.push_constant_size > 0 {
    set_error(
      "create_graphics_pipeline: WGSL has no push constants; this slice does not rewrite them into a uniform block yet",
    )
    return (0 : UInt64)
  }
  if desc.color_targets.length() != 1 {
    set_error("create_graphics_pipeline: exactly one colour target is supported for now")
    return (0 : UInt64)
  }
  let target = desc.color_targets[0]
  let format = match target.format {
    Some(f) => f
    None => {
      set_error("create_graphics_pipeline: the colour target has no format")
      return (0 : UInt64)
    }
  }
  if target.blend_mode is Some(_) || target.blend_state is Some(_) {
    set_error("create_graphics_pipeline: blending is not in this slice")
    return (0 : UInt64)
  }
  let vert = match shader_text(desc.vert, "vertex") {
    Some(t) => t
    None => return (0 : UInt64)
  }
  let frag = match shader_text(desc.frag, "fragment") {
    Some(t) => t
    None => return (0 : UInt64)
  }
  let id = js_pipeline_create(
    dev.to_int(),
    vert,
    frag,
    desc.vert_entry,
    desc.frag_entry,
    topology_name(desc.raster.topology),
    cull_name(desc.raster.cull_mode),
    front_name(desc.raster.front_face),
    wgpu_samples(desc.raster.samples),
    wgpu_format(format),
    vertex_spec(desc.vertex_layouts),
    desc.texture_slots,
    match desc.depth_stencil {
      Some(ds) => depth_spec(ds)
      None => ""
    },
  )
  if id == 0 {
    let why = js_tex_err()
    set_error(
      if why == "" { "create_graphics_pipeline: the device is not ready yet" } else { why },
    )
    return (0 : UInt64)
  }
  id.to_uint64()
}

///|
pub fn backend_pipeline_destroy(id : UInt64) -> Unit {
  js_pipeline_destroy(id.to_int())
}
