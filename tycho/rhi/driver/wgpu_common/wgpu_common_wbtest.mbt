// Target-agnostic unit tests for `tycho/rhi/driver/wgpu_common` (native & js).

///|
test "format conversion round-trips and guards R8 storage binding" {
  let formats : Array[@types.TextureFormat] = [
    RGBA8,
    BGRA8,
    RGBA8Srgb,
    BGRA8Srgb,
    RGBA16F,
    RG16F,
    R8,
    RGBA32F,
    Depth32F,
    Depth24Stencil8,
  ]
  for f in formats {
    assert_eq(from_wgpu_format(to_wgpu_format(f)), f)
  }
  let r8_u = to_wgpu_texture_usage(
    @types.TextureUsage::storage().combine(@types.TextureUsage::sampled()),
    @types.TextureFormat::R8,
  )
  assert_false(r8_u.contains(@wgpu_types.TextureUsage::storage()))
  let rgba_u = to_wgpu_texture_usage(
    @types.TextureUsage::storage(),
    @types.TextureFormat::RGBA8,
  )
  assert_true(rgba_u.contains(@wgpu_types.TextureUsage::storage()))
}

///|
test "sampler desc enforces or clamps ClampToBorder per policy" {
  let desc = @types.SamplerDesc::new(address=@types.AddressMode::ClampToBorder)
  assert_true(to_wgpu_sampler_desc(desc, allow_border_clamp=false) is Err(_))
  match to_wgpu_sampler_desc(desc, allow_border_clamp=true) {
    Ok(sd) => assert_eq(sd.address, @wgpu_types.AddressMode::ClampToEdge)
    Err(_) => fail("expected ClampToEdge fallback")
  }
}

///|
test "WGSL word validation rejects SPIR-V and decodes WGSL" {
  let spirv : FixedArray[UInt32] = [(0x07230203 : UInt32), (0 : UInt32)]
  assert_true(validate_wgsl_words(spirv, "vertex") is Err(_))
  assert_true(validate_wgsl_words([], "vertex") is Err(_))
  let wgsl = "@vertex fn vs_main() -> @builtin(position) vec4f { return vec4f(0.0); }"
  match validate_wgsl_words(@wgpu_types.wgsl_words(wgsl), "vertex") {
    Ok(text) => assert_eq(text, wgsl)
    Err(e) => fail("unexpected error: \{e}")
  }
}

///|
test "binding plan, mip resolution, and 256-byte row alignment" {
  let wgsl = @wgpu_types.wgsl_words("fn main() {}")
  let desc = @types.PipelineDesc::new(
    wgsl,
    wgsl,
    uniform_slots=1,
    texture_slots=2,
    push_constant_size=64,
  )
  let plan = plan_pipeline_bindings(desc)
  // uniform=0, textures=1,2, samplers=3,4 -> push=5
  assert_eq(plan.push_binding, 5)
  assert_eq(plan.push_bytes, 64)
  assert_eq(resolve_mip_levels(8, 8, 0), 4)
  assert_eq(resolve_mip_levels(8, 8, 2), 2)
  assert_eq(aligned_bytes_per_row(1, 4), 256)
  assert_eq(aligned_bytes_per_row(64, 4), 256)
  assert_eq(aligned_bytes_per_row(65, 4), 512)
}

///|
test "WGSL reflector parses group 0 resources and merges stages" {
  let vs =
    #|@group(0) @binding(0) var<uniform> frame : FrameUBO;
    #|@group(0) @binding(1) var<storage, read> objects : array<Obj>;
  let fs =
    #|@group(0) @binding(0) var<uniform> frame : FrameUBO;
    #|@group(0) @binding(4) var uShadow : texture_depth_2d;
    #|@group(0) @binding(20) var uShadow_sampler : sampler_comparison;
    #|@group(0) @binding(6) var uEnv : texture_cube<f32>;
    #|@group(0) @binding(22) var uEnv_sampler : sampler;
    #|@group(1) @binding(0) var uTextures : binding_array<texture_2d<f32>>;
  let vb = reflect_wgsl_stage(vs, 1)
  let fb = reflect_wgsl_stage(fs, 2)
  let merged = merge_wgsl_bindings(vb, fb)
  assert_eq(merged.length(), 6)
  // binding 0 shared by vert + frag
  assert_eq(merged[0].binding, 0)
  assert_eq(merged[0].kind, 0)
  assert_eq(merged[0].visibility, 3)
  // binding 1 read-only storage
  assert_eq(merged[1].binding, 1)
  assert_eq(merged[1].kind, 1)
  // binding 4 depth 2D
  assert_eq(merged[2].binding, 4)
  assert_eq(merged[2].kind, 7)
  assert_eq(merged[2].extra, 0)
  // binding 6 cube float
  assert_eq(merged[3].binding, 6)
  assert_eq(merged[3].kind, 6)
  assert_eq(merged[3].extra, 2)
  // binding 20 comparison sampler
  assert_eq(merged[4].binding, 20)
  assert_eq(merged[4].kind, 5)
  // binding 22 filtering sampler
  assert_eq(merged[5].binding, 22)
  assert_eq(merged[5].kind, 3)
  assert_true(wgsl_uses_group1(fs))
  assert_false(wgsl_uses_group1(vs))
  let cs =
    #|@group(0) @binding(0) var<storage, read_write> outBuf : array<f32>;
    #|@group(0) @binding(1) var outImg : texture_storage_2d<rgba8unorm, write>;
    #|@compute @workgroup_size(8, 8, 1)
    #|fn cs_main() {}
  let cb = reflect_wgsl_stage(cs, 4)
  assert_eq(cb.length(), 2)
  assert_eq(cb[0].kind, 2)
  assert_eq(cb[1].kind, 8)
  assert_eq(cb[1].extra, 0)
  assert_eq(wgsl_compute_entry_point(cs), "cs_main")
}
