// Browser RHI backend — texture batch.
//
// Same shape as the buffer batch: every texture keeps a CPU mirror because the
// synchronous ABI cannot await `mapAsync` for readback. The mirror holds mip 0
// (see `upload_subregion` below), which is all the reference path reads back.
//
// Usage is declared as a superset: WebGPU rejects only *incompatible* format and
// usage pairs, and a caller that picked a format already fixed what is legal, so
// narrowing usage here would only invent new failure modes. The one real split is
// depth vs colour, because depth formats cannot be storage or upload targets.

extern "js" fn js_tex_create(
  dev : Int,
  w : Int,
  h : Int,
  layers : Int,
  fmt : String,
  samples : Int,
  usage : Int,
  mips : Int,
  shadow_size : Int,
) -> Int =
  "(devId, w, h, layers, fmt, samples, usage, mips, shadowSize) => { const r = globalThis.__tycho_rhi; const d = r && r.devs ? r.devs[devId - 1] : null; if (!d || d.state !== 1) return 0; if (!r.texs) r.texs = []; let tex; try { tex = d.dev.createTexture({ size: [w, h, layers], format: fmt, usage, sampleCount: samples, mipLevelCount: mips }); } catch (e) { r.err = 'createTexture failed: ' + (e && e.message ? e.message : String(e)); return 0; } r.texs.push({ dev: d, tex, w, h, layers, fmt, samples, mips, size: shadowSize, shadow: new Uint8Array(shadowSize) }); return r.texs.length; }"

extern "js" fn js_tex_err() -> String =
  "() => { const r = globalThis.__tycho_rhi; const e = r && r.err ? r.err : ''; if (r) r.err = ''; return e; }"

extern "js" fn js_tex_prop(id : Int, field : Int) -> Int =
  "(id, field) => { const r = globalThis.__tycho_rhi; const t = r && r.texs ? r.texs[id - 1] : null; if (!t) return -1; const F = { 'rgba8unorm': 0, 'bgra8unorm': 1, 'rgba8unorm-srgb': 2, 'bgra8unorm-srgb': 3, 'rgba16float': 4, 'rg16float': 5, 'r8unorm': 6, 'rgba32float': 7, 'depth32float': 8, 'depth24plus-stencil8': 9 }; return field === 0 ? t.w : field === 1 ? t.h : field === 2 ? t.layers : field === 3 ? t.mips : field === 4 ? t.size : (F[t.fmt] === undefined ? 0 : F[t.fmt]); }"

extern "js" fn js_tex_upload(
  id : Int,
  x : Int,
  y : Int,
  w : Int,
  h : Int,
  layer : Int,
  mip : Int,
  data : Bytes,
  len : Int,
  texel : Int,
) -> Int =
  "(id, x, y, w, h, layer, mip, data, len, texel) => { const r = globalThis.__tycho_rhi; const t = r && r.texs ? r.texs[id - 1] : null; if (!t) return -1; if (x < 0 || y < 0 || w <= 0 || h <= 0) return -2; if (x + w > t.w || y + h > t.h) return -2; if (layer < 0 || layer >= t.layers) return -2; if (mip < 0 || mip >= t.mips) return -2; if (mip !== 0) return -4; const rowBytes = w * texel; if (len < rowBytes * h) return -2; const src = data.subarray(0, rowBytes * h); for (let row = 0; row < h; row++) { const dst = ((layer * t.h + (y + row)) * t.w + x) * texel; t.shadow.set(src.subarray(row * rowBytes, (row + 1) * rowBytes), dst); } try { t.dev.dev.queue.writeTexture({ texture: t.tex, mipLevel: mip, origin: [x, y, layer] }, src, { bytesPerRow: rowBytes, rowsPerImage: h }, [w, h, 1]); } catch (e) { r.err = 'writeTexture failed: ' + (e && e.message ? e.message : String(e)); return -3; } return 0; }"

extern "js" fn js_tex_shadow(id : Int, len : Int) -> Bytes =
  "(id, len) => { const r = globalThis.__tycho_rhi; const t = r && r.texs ? r.texs[id - 1] : null; if (!t) return new Uint8Array(0); return t.shadow.slice(0, len); }"

extern "js" fn js_tex_destroy(id : Int) -> Unit =
  "(id) => { const r = globalThis.__tycho_rhi; const t = r && r.texs ? r.texs[id - 1] : null; if (!t) return; try { t.tex.destroy(); } catch (e) {} r.texs[id - 1] = null; }"

let t_copy_src : Int = 0x01
let t_copy_dst : Int = 0x02
let t_binding : Int = 0x04
let t_storage : Int = 0x08
let t_attachment : Int = 0x10

fn wgpu_format(fmt : @types.TextureFormat) -> String {
  match fmt {
    RGBA8 => "rgba8unorm"
    BGRA8 => "bgra8unorm"
    RGBA8Srgb => "rgba8unorm-srgb"
    BGRA8Srgb => "bgra8unorm-srgb"
    RGBA16F => "rgba16float"
    RG16F => "rg16float"
    R8 => "r8unorm"
    RGBA32F => "rgba32float"
    Depth32F => "depth32float"
    Depth24Stencil8 => "depth24plus-stencil8"
  }
}

fn texel_bytes(fmt : @types.TextureFormat) -> Int {
  match fmt {
    R8 => 1
    RGBA16F => 8
    RGBA32F => 16
    Depth24Stencil8 => 4
    _ => 4
  }
}

fn is_depth(fmt : @types.TextureFormat) -> Bool {
  match fmt {
    Depth32F | Depth24Stencil8 => true
    _ => false
  }
}

///|
/// Whether WebGPU lets this format be a storage texture at all.
///
/// `STORAGE_BINDING` is the one usage flag WebGPU validates against the *format*,
/// and the rejection is not local: the whole texture becomes invalid, so every
/// later write or attachment on it fails too. The 2D renderer's coverage atlas is
/// `R8Unorm`, which is not on the list, and it asked for the flag only because
/// this backend used to add it unconditionally.
fn storage_usage_ok(fmt : @types.TextureFormat) -> Bool {
  match fmt {
    RGBA8 | RGBA16F | RGBA32F => true
    _ => false
  }
}

fn wgpu_samples(samples : @types.SampleCount) -> Int {
  match samples {
    X1 => 1
    X4 => 4
  }
}

// WebGPU wants a concrete mip count; `0` in TextureDesc means "give me the whole
// chain", which is what a full-size level 0 plus halvings can express.
fn resolve_mips(w : Int, h : Int, requested : Int) -> Int {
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

fn layer_count(dimension : @types.TextureDimension) -> Int {
  match dimension {
    D2 => 1
    D2Array(n) => if n < 1 { 1 } else { n }
    Cube => 6
  }
}

fn create_from_desc(dev : UInt64, desc : @types.TextureDesc, data : Bytes) -> UInt64 {
  let layers = layer_count(desc.dimension)
  let mips = resolve_mips(desc.width, desc.height, desc.mip_levels)
  let texel = texel_bytes(desc.format)
  let shadow = desc.width * desc.height * layers * texel
  // `STORAGE_BINDING` used to be unconditional. It is the only flag WebGPU
  // validates against the format, so an `R8Unorm` atlas came back invalid and
  // every upload into it failed after that. It is now only set when the caller
  // asked for it *and* the format supports it; the other four are legal on every
  // format this backend maps and callers rely on them (a sampled texture is also
  // blitted from, a render target is later sampled).
  let usage = if is_depth(desc.format) {
    t_copy_src | t_copy_dst | t_binding | t_attachment
  } else {
    let mut u = t_copy_src | t_copy_dst | t_binding | t_attachment
    if desc.usage.contains(@types.TextureUsage::storage()) && storage_usage_ok(desc.format) {
      u = u | t_storage
    }
    u
  }
  let id = js_tex_create(
    dev.to_int(),
    desc.width,
    desc.height,
    layers,
    wgpu_format(desc.format),
    wgpu_samples(desc.samples),
    usage,
    mips,
    shadow,
  )
  if id == 0 {
    let why = js_tex_err()
    set_error(
      if why == "" { "create_texture: the device is not ready yet" } else { why },
    )
    return (0 : UInt64)
  }
  let handle = id.to_uint64()
  if data.length() > 0 && !is_depth(desc.format) {
    let rc = js_tex_upload(
      id,
      0,
      0,
      desc.width,
      desc.height,
      0,
      0,
      data,
      data.length(),
      texel,
    )
    if rc != 0 {
      set_error("create_texture: initial upload failed with code \{rc}")
      js_tex_destroy(id)
      return (0 : UInt64)
    }
  }
  handle
}

///|
pub fn backend_device_create_texture_desc(
  dev : UInt64,
  desc : @types.TextureDesc,
  data : Bytes,
) -> UInt64 {
  create_from_desc(dev, desc, data)
}

///|
pub fn backend_device_create_texture(dev : UInt64, w : Int32, h : Int32, pixels : Bytes) -> UInt64 {
  create_from_desc(
    dev,
    @types.TextureDesc::new(w, h, @types.TextureFormat::RGBA8),
    pixels,
  )
}

///|
pub fn backend_device_create_texture_format(
  dev : UInt64,
  w : Int32,
  h : Int32,
  fmt : @types.TextureFormat,
  pixels : Bytes,
) -> UInt64 {
  create_from_desc(dev, @types.TextureDesc::new(w, h, fmt), pixels)
}

///|
pub fn backend_device_create_texture_mipmapped(
  dev : UInt64,
  w : Int32,
  h : Int32,
  fmt : @types.TextureFormat,
  pixels : Bytes,
) -> UInt64 {
  // `0` asks for the full chain; the mirror only ever holds level 0.
  create_from_desc(dev, @types.TextureDesc::new(w, h, fmt, mip_levels=0), pixels)
}

///|
pub fn backend_device_create_texture_array(
  dev : UInt64,
  w : Int32,
  h : Int32,
  layers : Int32,
  fmt : @types.TextureFormat,
  pixels : Bytes,
) -> UInt64 {
  create_from_desc(
    dev,
    @types.TextureDesc::new(w, h, fmt, dimension=@types.TextureDimension::D2Array(layers)),
    pixels,
  )
}

///|
pub fn backend_device_create_render_target(
  dev : UInt64,
  w : Int32,
  h : Int32,
  fmt : @types.TextureFormat,
  samples : @types.SampleCount,
) -> UInt64 {
  create_from_desc(
    dev,
    @types.TextureDesc::new(
      w,
      h,
      fmt,
      usage=@types.TextureUsage::sampled().combine(@types.TextureUsage::render_attachment()),
      samples=samples,
    ),
    b"",
  )
}

///|
pub fn backend_device_create_depth_texture(
  dev : UInt64,
  w : Int32,
  h : Int32,
  samples : @types.SampleCount,
) -> UInt64 {
  backend_device_create_depth_texture_format(dev, w, h, @types.TextureFormat::Depth32F, samples)
}

///|
pub fn backend_device_create_depth_texture_format(
  dev : UInt64,
  w : Int32,
  h : Int32,
  fmt : @types.TextureFormat,
  samples : @types.SampleCount,
) -> UInt64 {
  create_from_desc(
    dev,
    @types.TextureDesc::new(
      w,
      h,
      fmt,
      usage=@types.TextureUsage::render_attachment(),
      samples=samples,
    ),
    b"",
  )
}

///|
pub fn backend_device_create_storage_texture(
  dev : UInt64,
  w : Int32,
  h : Int32,
  fmt : @types.TextureFormat,
) -> UInt64 {
  create_from_desc(
    dev,
    @types.TextureDesc::new(w, h, fmt, usage=@types.TextureUsage::storage()),
    b"",
  )
}

///|
pub fn backend_texture_width(id : UInt64) -> Int32 {
  js_tex_prop(id.to_int(), 0)
}

///|
pub fn backend_texture_height(id : UInt64) -> Int32 {
  js_tex_prop(id.to_int(), 1)
}

///|
pub fn backend_texture_layers(id : UInt64) -> Int32 {
  js_tex_prop(id.to_int(), 2)
}

///|
pub fn backend_texture_mip_levels(id : UInt64) -> Int32 {
  js_tex_prop(id.to_int(), 3)
}

fn fmt_of_index(index : Int) -> @types.TextureFormat {
  match index {
    0 => @types.TextureFormat::RGBA8
    1 => @types.TextureFormat::BGRA8
    2 => @types.TextureFormat::RGBA8Srgb
    3 => @types.TextureFormat::BGRA8Srgb
    4 => @types.TextureFormat::RGBA16F
    5 => @types.TextureFormat::RG16F
    6 => @types.TextureFormat::R8
    7 => @types.TextureFormat::RGBA32F
    8 => @types.TextureFormat::Depth32F
    9 => @types.TextureFormat::Depth24Stencil8
    _ => @types.TextureFormat::RGBA8
  }
}

///|
pub fn backend_texture_format(id : UInt64) -> @types.TextureFormat {
  // Round-tripped rather than assumed: the JS side keeps the WebGPU format
  // string, and reporting a fixed RGBA8 would hide a wrong format from callers
  // that read it back (2d/3d compare it against the swapchain format).
  fmt_of_index(js_tex_prop(id.to_int(), 5))
}

///|
pub fn backend_texture_upload_subregion(
  id : UInt64,
  x : Int32,
  y : Int32,
  width : Int32,
  height : Int32,
  pixels : Bytes,
  layer : Int32,
  mip_level : Int32,
) -> Int32 {
  // The mirror covers level 0; uploading to a deeper level would leave the two
  // out of step, which is exactly the kind of silent divergence this backend is
  // supposed to avoid.
  //
  // Bytes per texel comes from the texture, not from a `4` constant: the 2D
  // renderer uploads R8 coverage bitmaps a row at a time, and assuming 4 pixels
  // per byte made every one of those uploads look truncated (`len < rowBytes * h`
  // -> code -2) on a texture that was perfectly fine.
  let texel = texel_bytes(backend_texture_format(id))
  let rc = js_tex_upload(
    id.to_int(),
    x,
    y,
    width,
    height,
    layer,
    mip_level,
    pixels,
    pixels.length(),
    texel,
  )
  if rc != 0 {
    set_error("texture_upload_subregion failed with code \{rc}")
  }
  rc
}

///|
pub fn backend_texture_destroy(id : UInt64) -> Unit {
  js_tex_destroy(id.to_int())
}
