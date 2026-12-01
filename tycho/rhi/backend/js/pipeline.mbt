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
// Scope of this slice: one colour target, with depth/stencil, blending, push
// constants and per-shader binding numbers, and the bind group layout is derived
// from the WGSL (`layout: "auto"`). The binding numbers arrive in
// `PipelineDesc.layout` -- the generator recorded them per pipeline, and the
// backend must use the same ones `bind_texture` / `bind_storage` /
// `push_constants_*` compute.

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
  blend_spec : String,
  texture_base : Int,
  sampler_base : Int,
  push_binding : Int,
  storage_base : Int,
) -> Int =
  "(devId, vert, frag, vEntry, fEntry, topology, cull, front, samples, colorFormat, vertexSpec, textureSlots, depthSpec, blendSpec, textureBase, samplerBase, pushBinding, storageBase) => { const r = globalThis.__tycho_rhi; const d = r && r.devs ? r.devs[devId - 1] : null; if (!d || d.state !== 1) return 0; if (!r.pipes) r.pipes = []; const parse = (spec) => { if (!spec) return []; return spec.split('|').filter((s) => s.length > 0).map((buf) => { const [stride, step, attrs] = buf.split(':'); const attributes = attrs && attrs.length > 0 ? attrs.split(',').map((a) => { const [fmt, loc, off] = a.split('@'); return { format: fmt, shaderLocation: parseInt(loc, 10), offset: parseInt(off, 10) }; }) : []; return { arrayStride: parseInt(stride, 10), stepMode: step === 'instance' ? 'instance' : 'vertex', attributes }; }); }; const entry = { module: d.dev.createShaderModule({ code: vert }), entryPoint: vEntry, buffers: parse(vertexSpec) }; const target = { format: colorFormat }; if (blendSpec && blendSpec.length > 0) { const b = blendSpec.split('|'); target.blend = { color: { srcFactor: b[0], dstFactor: b[1], operation: b[4] }, alpha: { srcFactor: b[2], dstFactor: b[3], operation: b[4] } }; } const fragment = { module: d.dev.createShaderModule({ code: frag }), entryPoint: fEntry, targets: [target] }; d.dev.pushErrorScope('validation'); let pipe = null; let err = ''; const pdesc = { layout: 'auto', vertex: entry, fragment, primitive: { topology, cullMode: cull, frontFace: front }, multisample: { count: samples } }; if (depthSpec && depthSpec.length > 0) { const p = depthSpec.split('|'); const face = (a) => ({ compare: a[3], failOp: a[0], depthFailOp: a[2], passOp: a[1] }); const ds = { format: p[0], depthWriteEnabled: p[1] === '1', depthCompare: p[2] }; if (p[3] === '1') { ds.stencilFront = face(p[4].split(',')); ds.stencilBack = face(p[5].split(',')); const masks = p[6].split(','); ds.stencilReadMask = parseInt(masks[0], 10); ds.stencilWriteMask = parseInt(masks[1], 10); } pdesc.depthStencil = ds; } try { pipe = d.dev.createRenderPipeline(pdesc); } catch (e) { err = 'createRenderPipeline threw: ' + (e && e.message ? e.message : String(e)); } const slot = { dev: d, pipe, err, state: pipe ? 0 : 2, textureSlots, textureBase, samplerBase, pushBinding, storageBase }; r.pipes.push(slot); d.dev.popErrorScope().then((e) => { if (e) { slot.state = 2; slot.err = 'pipeline validation failed: ' + e.message; r.err = slot.err; if (globalThis.console) console.error('[tycho rhi] ' + slot.err); } else if (slot.state !== 2) { slot.state = 1; } }).catch((e) => { slot.state = 2; slot.err = 'popErrorScope failed: ' + (e && e.message ? e.message : String(e)); r.err = slot.err; }); return r.pipes.length; }"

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
fn blend_factor_name(f : @types.BlendFactor) -> String {
  match f {
    Zero => "zero"
    One => "one"
    SrcColor => "src-color"
    OneMinusSrcColor => "one-minus-src-color"
    DstColor => "dst-color"
    OneMinusDstColor => "one-minus-dst-color"
    SrcAlpha => "src-alpha"
    OneMinusSrcAlpha => "one-minus-src-alpha"
    DstAlpha => "dst-alpha"
    OneMinusDstAlpha => "one-minus-dst-alpha"
  }
}

///|
fn blend_op_name(op : @types.BlendOp) -> String {
  match op {
    Add => "add"
    Subtract => "subtract"
    ReverseSubtract => "reverse-subtract"
    Min => "min"
    Max => "max"
  }
}

///|
// Mirrors the Vulkan table in `rhi/backend/native/vk_pipeline.mbt` factor for
// factor, so the two backends agree on what "Premultiplied" means. Empty when the
// target does not blend.
fn blend_spec(target : @types.ColorTargetState) -> String {
  let (src_color, dst_color, src_alpha, dst_alpha, op) = match target.blend_mode {
    Some(mode) =>
      match mode {
        Opaque => return ""
        Alpha => ("src-alpha", "one-minus-src-alpha", "one", "one-minus-src-alpha", "add")
        Additive => ("src-alpha", "one", "one", "one", "add")
        Premultiplied => ("one", "one-minus-src-alpha", "one", "one-minus-src-alpha", "add")
        Multiply => ("dst-color", "one-minus-src-alpha", "one", "one-minus-src-alpha", "add")
        DstIn => ("zero", "src-alpha", "zero", "src-alpha", "add")
        SrcIn => ("dst-alpha", "zero", "dst-alpha", "zero", "add")
        Clear => ("zero", "zero", "zero", "zero", "add")
      }
    None =>
      match target.blend_state {
        Some(st) =>
          (
            blend_factor_name(st.src_color),
            blend_factor_name(st.dst_color),
            blend_factor_name(st.src_alpha),
            blend_factor_name(st.dst_alpha),
            blend_op_name(st.color_op),
          )
        None => return ""
      }
  }
  src_color + "|" + dst_color + "|" + src_alpha + "|" + dst_alpha + "|" + op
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
  // WebGPU always runs the depth comparison; there is no separate "depth test
  // off" bit like Vulkan's. A pipeline that does not want the test must ask for
  // `always`, or it compares against whatever the attachment was cleared to --
  // and a clear value of 0 rejects every fragment a `less` test sees.
  (if ds.depth_test { compare_name(ds.compare) } else { "always" }) +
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
  // Push constants are legal here: WGSL has none, so the WGSL form of the shader
  // carries the same block as a uniform at `2 * texture_slots`
  // (tools/gen-wgsl-shaders.py), and `js_push_f32` writes a buffer at exactly that
  // binding. The shader and the write agree by construction, which is the only
  // reason this can work without a binding number in the descriptor.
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
    blend_spec(target),
    desc.layout.texture_base,
    desc.layout.sampler_base,
    desc.layout.push,
    desc.layout.storage_base,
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
