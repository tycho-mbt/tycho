// Browser RHI backend — sampler batch.
//
// Samplers were the first thing `Renderer2D::new` asked for and the first thing
// the backend answered with a bare `0`. Because a null handle carries no message,
// the caller could only report `RhiError:` and the real gap (no samplers at all)
// stayed invisible -- see ADR-005 §7.4. Every failure below therefore records a
// message before returning.
//
// WebGPU's sampler is close enough to `SamplerDesc` that the mapping is direct.
// Two quirks worth naming:
//
//   - `maxAnisotropy` must be within 1..16, and anything other than 1 requires
//     linear filtering on all three filters, so it is only forwarded when the
//     descriptor actually asks for anisotropy;
//   - there is no `ClampToBorder`; WebGPU spells border colour as a separate
//     field on the same clamp-to-edge mode, so the address mode is clamped and a
//     transparent border is used.

extern "js" fn js_sampler_create(
  dev : Int,
  mag : String,
  min : String,
  mipmap : String,
  address : String,
  anisotropy : Double,
  compare : String,
  min_lod : Double,
  max_lod : Double,
) -> Int =
  "(devId, mag, min, mipmap, address, aniso, compare, minLod, maxLod) => { const r = globalThis.__tycho_rhi; const d = r && r.devs ? r.devs[devId - 1] : null; if (!d || d.state !== 1) return 0; if (!r.samplers) r.samplers = []; const desc = { magFilter: mag, minFilter: min, mipmapFilter: mipmap, addressModeU: address, addressModeV: address, addressModeW: address }; if (aniso > 1) { desc.maxAnisotropy = Math.min(16, Math.floor(aniso)); } if (compare) { desc.compare = compare; } if (isFinite(maxLod) && maxLod > 0) { desc.lodMaxClamp = maxLod; } if (isFinite(minLod) && minLod >= 0 && minLod <= (desc.lodMaxClamp || 32)) { desc.lodMinClamp = minLod; } if (address === 'clamp-to-edge' && r.samplerBorder) { /* WebGPU has no border colour on samplers */ } let s = null; d.dev.pushErrorScope('validation'); try { s = d.dev.createSampler(desc); } catch (e) { r.err = 'createSampler: ' + (e && e.message ? e.message : String(e)); } d.dev.popErrorScope().then((e) => { if (e) { r.err = 'createSampler validation: ' + e.message; } }).catch(() => {}); if (!s) { return 0; } r.samplers.push(s); return r.samplers.length; }"

extern "js" fn js_sampler_destroy(id : Int) -> Unit =
  "(id) => { const r = globalThis.__tycho_rhi; if (r && r.samplers) r.samplers[id - 1] = null; }"

///|
fn filter_name(f : @types.Filter) -> String {
  match f {
    Nearest => "nearest"
    Linear => "linear"
  }
}

///|
fn address_name(a : @types.AddressMode) -> String {
  match a {
    Repeat => "repeat"
    ClampToEdge => "clamp-to-edge"
    // WebGPU expresses a border as a colour on clamp-to-edge; there is no
    // separate mode, and a transparent border is what the 2D renderer expects.
    ClampToBorder => "clamp-to-edge"
  }
}

///|
fn compare_name(c : @types.CompareOp) -> String {
  match c {
    Never => "never"
    Less => "less"
    Equal => "equal"
    LessEqual => "less-equal"
    Greater => "greater"
    NotEqual => "not-equal"
    GreaterEqual => "greater-equal"
    Always => "always"
  }
}

///|
pub fn backend_device_create_sampler(dev : UInt64) -> UInt64 {
  backend_device_create_sampler_desc(dev, @types.SamplerDesc::new())
}

///|
pub fn backend_device_create_sampler_desc(
  dev : UInt64,
  desc : @types.SamplerDesc,
) -> UInt64 {
  let compare = match desc.compare_op {
    Some(op) => compare_name(op)
    None => ""
  }
  let id = js_sampler_create(
    dev.to_int(),
    filter_name(desc.mag),
    filter_name(desc.min),
    filter_name(desc.mipmap),
    address_name(desc.address),
    desc.anisotropy.to_double(),
    compare,
    desc.min_lod.to_double(),
    desc.max_lod.to_double(),
  )
  if id == 0 {
    let why = js_sticky_error()
    set_error(
      if why == "" {
        "create_sampler: the device is not ready, or WebGPU rejected the descriptor"
      } else {
        why
      },
    )
    return (0 : UInt64)
  }
  id.to_uint64()
}

///|
pub fn backend_sampler_destroy(id : UInt64) -> Unit {
  js_sampler_destroy(id.to_int())
}
