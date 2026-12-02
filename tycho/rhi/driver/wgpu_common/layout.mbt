// Shared WebGPU binding layout planner, WGSL validation, blit shader, and
// binary packing helpers used by both `wgpu_native` and `wgpu_js`.

///|
/// Resolved WebGPU `@group(0)` binding numbers for a pipeline.
pub(all) struct BindingPlan {
  uniform_bindings : FixedArray[Int]
  texture_bindings : FixedArray[Int]
  texture_slots : Int
  texture_base : Int
  sampler_base : Int
  storage_base : Int
  push_binding : Int
  push_bytes : Int
}

fn resolve_slots(
  count : Int,
  explicit : Array[Int],
  default_start : Int,
) -> FixedArray[Int] {
  FixedArray::makei(count, fn(i) {
    if i < explicit.length() {
      explicit[i]
    } else {
      default_start + i
    }
  })
}

///|
/// Computes the default emulated push-constant binding slot right after all
/// uniform, texture, and split-sampler bindings.
pub fn compute_push_binding(
  uniform_bindings : FixedArray[Int],
  texture_bindings : FixedArray[Int],
  texture_slots : Int,
) -> Int {
  let mut highest = -1
  for binding in uniform_bindings {
    if binding > highest {
      highest = binding
    }
  }
  for binding in texture_bindings {
    if binding > highest {
      highest = binding
    }
    let sampler = binding + texture_slots
    if sampler > highest {
      highest = sampler
    }
  }
  highest + 1
}

///|
/// Derives the complete `@group(0)` binding plan for a graphics pipeline from
/// `PipelineDesc`, respecting both explicit `PipelineDesc.layout` bases (from
/// `tools/gen-wgsl-shaders.py`) and implicit slot arrays.
pub fn plan_pipeline_bindings(desc : @types.PipelineDesc) -> BindingPlan {
  let uniform_bindings = resolve_slots(
    desc.uniform_slots,
    desc.uniform_bindings,
    0,
  )
  let texture_bindings = resolve_slots(
    desc.texture_slots,
    desc.texture_bindings,
    desc.uniform_slots,
  )
  let fallback_push = compute_push_binding(
    uniform_bindings,
    texture_bindings,
    desc.texture_slots,
  )
  let layout = desc.layout
  let legacy = @types.BindingLayout::legacy(desc.texture_slots)
  let has_explicit_layout = layout.texture_base != legacy.texture_base ||
    layout.sampler_base != legacy.sampler_base ||
    layout.storage_base != legacy.storage_base ||
    layout.uniform_base != legacy.uniform_base ||
    layout.push != legacy.push
  let push_binding = if has_explicit_layout {
    layout.push
  } else {
    fallback_push
  }
  let sampler_base = if has_explicit_layout {
    layout.sampler_base
  } else {
    layout.texture_base + desc.texture_slots
  }
  {
    uniform_bindings,
    texture_bindings,
    texture_slots: desc.texture_slots,
    texture_base: layout.texture_base,
    sampler_base,
    storage_base: layout.storage_base,
    push_binding,
    push_bytes: desc.push_constant_size,
  }
}

///|
/// Resolves `@group(0)` storage-buffer binding numbers for a graphics pipeline.
pub fn resolve_storage_bindings(desc : @types.PipelineDesc) -> FixedArray[Int] {
  resolve_slots(desc.storage_slots, desc.storage_bindings, desc.layout.storage_base)
}

///|
/// Resolves `@group(0)` storage-image binding numbers for a graphics pipeline.
pub fn resolve_storage_image_bindings(
  desc : @types.PipelineDesc,
) -> FixedArray[Int] {
  resolve_slots(desc.storage_image_slots, desc.storage_image_bindings, 0)
}

///|
/// Computes the split sampler binding corresponding to a texture binding under
/// `plan`: preserves both contiguous `2d` layouts (`texture_base=2,
/// sampler_base=5`), legacy `rhi` layouts (`texture_base=0,
/// sampler_base=texture_slots`), and sparse `3d` layouts (`texture_base=0,
/// sampler_base=16`).
pub fn resolve_sampler_binding(plan : BindingPlan, tex_binding : Int) -> Int {
  tex_binding - plan.texture_base + plan.sampler_base
}

///|
/// Validates a shader word blob for WebGPU consumption: rejects empty blobs and
/// raw SPIR-V magic (`0x07230203`), and unpacks the WGSL UTF-8 text.
pub fn validate_wgsl_words(
  words : FixedArray[UInt32],
  stage : String,
) -> Result[String, String] {
  if words.length() == 0 {
    return Err("no \{stage} shader was supplied")
  }
  if @wgpu_types.is_spirv_words(words) {
    return Err(
      "the \{stage} shader is SPIR-V, which WebGPU cannot consume directly; pass WGSL words",
    )
  }
  let text = @wgpu_types.wgsl_from_words(words)
  if text == "" {
    return Err("could not decode the \{stage} WGSL words")
  }
  Ok(text)
}

///|
/// Resolves `TextureDesc.mip_levels` (`0` means full chain down to 1x1).
pub fn resolve_mip_levels(w : Int, h : Int, requested : Int) -> Int {
  if requested > 0 {
    return requested
  }
  let mut longest = if w > h { w } else { h }
  let mut levels = 1
  while longest > 1 {
    longest = longest / 2
    levels = levels + 1
  }
  levels
}

///|
pub fn layer_count(dimension : @types.TextureDimension) -> Int {
  match dimension {
    @types.TextureDimension::D2 => 1
    @types.TextureDimension::D2Array(n) => if n < 1 { 1 } else { n }
    @types.TextureDimension::Cube => 6
  }
}

///|
/// WebGPU requires `bytesPerRow` on buffer-texture copies to be a multiple of 256.
pub fn aligned_bytes_per_row(width : Int, texel_bytes : Int) -> Int {
  (width * texel_bytes + 255) / 256 * 256
}

///|
pub fn pack_uint32(data : FixedArray[UInt32], count : Int) -> Bytes {
  let out = FixedArray::make(count * 4, (0 : Byte))
  for i = 0; i < count; i = i + 1 {
    let v = data[i]
    out[i * 4] = (v & (0xFF : UInt32)).to_byte()
    out[i * 4 + 1] = ((v >> 8) & (0xFF : UInt32)).to_byte()
    out[i * 4 + 2] = ((v >> 16) & (0xFF : UInt32)).to_byte()
    out[i * 4 + 3] = ((v >> 24) & (0xFF : UInt32)).to_byte()
  }
  Bytes::from_array(out[:])
}

///|
pub fn pack_uint16(data : FixedArray[UInt16], count : Int) -> Bytes {
  let out = FixedArray::make(count * 2, (0 : Byte))
  for i = 0; i < count; i = i + 1 {
    let v = data[i].to_int()
    out[i * 2] = (v & 0xFF).to_byte()
    out[i * 2 + 1] = ((v >> 8) & 0xFF).to_byte()
  }
  Bytes::from_array(out[:])
}

///|
/// Shared fullscreen-triangle WGSL shader used by WebGPU resampling blits.
pub const BLIT_WGSL : String =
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
