// Native backend — WebGPU texture batch.
//
// Unlike buffers, textures *can* be read back: `Texture::readback(device)` exists
// for non-depth, single-sample textures, so a texture created with data can be
// verified byte-exactly without a render pass — which matters because the
// command batch is not ported yet.
//
// The port is deliberately narrow and says so: 2D only, one mip level, and the
// depth path only allocates Depth32F. Anything else fails with a message rather
// than silently producing a texture with the wrong shape.

priv struct WgpuTextureState {
  tex : @wgpu.Texture
  device : @wgpu.Device
  width : Int
  height : Int
  format : @types.TextureFormat
  is_depth : Bool
  samples : Int
}

fn wgpu_texture_usage(usage : @types.TextureUsage) -> @wgpu.TextureUsage {
  let mut out = @wgpu.TextureUsage::none()
  if usage.contains(@types.TextureUsage::render_attachment()) {
    out = out.combine(@wgpu.TextureUsage::render_attachment())
  }
  if usage.contains(@types.TextureUsage::copy_src()) {
    out = out.combine(@wgpu.TextureUsage::copy_src())
  }
  if usage.contains(@types.TextureUsage::copy_dst()) {
    out = out.combine(@wgpu.TextureUsage::copy_dst())
  }
  if usage.contains(@types.TextureUsage::sampled()) {
    out = out.combine(@wgpu.TextureUsage::sampled())
  }
  if usage.contains(@types.TextureUsage::storage()) {
    out = out.combine(@wgpu.TextureUsage::storage())
  }
  out
}

fn create_wgpu_texture(
  state : WgpuDeviceState,
  desc : @types.TextureDesc,
  data : Bytes,
) -> UInt64 {
  match desc.dimension {
    @types.TextureDimension::D2 => ()
    _ => {
      set_error("the WebGPU backend only creates 2D textures so far")
      return (0 : UInt64)
    }
  }
  if desc.mip_levels > 1 {
    set_error("mip chains are not implemented on the WebGPU backend yet")
    return (0 : UInt64)
  }
  let samples = match desc.samples {
    @types.SampleCount::X1 => 1
    _ => 4
  }
  let is_depth = is_depth_format(desc.format)
  if is_depth && desc.format != @types.TextureFormat::Depth32F {
    set_error("the WebGPU depth path only allocates Depth32F so far")
    return (0 : UInt64)
  }
  let tex = try {
    if data.length() > 0 {
      state.device.create_texture_with_data(
        desc.width,
        desc.height,
        format=wgpu_format_of(desc.format),
        usage=wgpu_texture_usage(desc.usage),
        data~,
      )
    } else {
      state.device.create_texture(
        desc.width,
        desc.height,
        format=wgpu_format_of(desc.format),
        usage=wgpu_texture_usage(desc.usage),
        samples~,
      )
    }
  } catch {
    e => {
      set_error(wgpu_error_text("creating the WebGPU texture", e))
      return (0 : UInt64)
    }
  }
  store_wgpu_texture(
    {
      tex,
      device: state.device,
      width: desc.width,
      height: desc.height,
      format: desc.format,
      is_depth,
      samples,
    },
  )
}

fn readback_wgpu_texture(state : WgpuTextureState) -> FixedArray[Byte] {
  if state.is_depth {
    set_error("depth readback is not implemented on the WebGPU backend")
    return FixedArray::make(0, (0 : Byte))
  }
  if state.samples > 1 {
    set_error(
      "a multisampled attachment cannot be read back; give the render pass a resolve_texture",
    )
    return FixedArray::make(0, (0 : Byte))
  }
  let bytes = try {
    state.tex.readback(state.device)
  } catch {
    e => {
      set_error(wgpu_error_text("reading back the WebGPU texture", e))
      return FixedArray::make(0, (0 : Byte))
    }
  }
  FixedArray::makei(bytes.length(), fn(i) { bytes[i] })
}

fn destroy_wgpu_texture(state : WgpuTextureState) -> Unit {
  state.tex.destroy()
}
