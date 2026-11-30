// Native backend — WebGPU sampler batch.
//
// The mapping is not total on purpose: WebGPU has no border address mode, so
// `ClampToBorder` fails with a message instead of quietly becoming ClampToEdge
// (which changes what a sampled texture looks like at the edges).

priv struct WgpuSamplerState {
  sampler : @wgpu.Sampler
}

fn wgpu_filter(filter : @types.Filter) -> @wgpu.Filter {
  match filter {
    @types.Filter::Nearest => @wgpu.Filter::Nearest
    @types.Filter::Linear => @wgpu.Filter::Linear
  }
}

fn wgpu_compare_op(op : @types.CompareOp) -> @wgpu.CompareOp {
  match op {
    @types.CompareOp::Never => @wgpu.CompareOp::Never
    @types.CompareOp::Less => @wgpu.CompareOp::Less
    @types.CompareOp::Equal => @wgpu.CompareOp::Equal
    @types.CompareOp::LessEqual => @wgpu.CompareOp::LessEqual
    @types.CompareOp::Greater => @wgpu.CompareOp::Greater
    @types.CompareOp::NotEqual => @wgpu.CompareOp::NotEqual
    @types.CompareOp::GreaterEqual => @wgpu.CompareOp::GreaterEqual
    @types.CompareOp::Always => @wgpu.CompareOp::Always
  }
}

fn create_wgpu_sampler(state : WgpuDeviceState, desc : @types.SamplerDesc) -> UInt64 {
  let address = match desc.address {
    @types.AddressMode::Repeat => @wgpu.AddressMode::Repeat
    @types.AddressMode::ClampToEdge => @wgpu.AddressMode::ClampToEdge
    @types.AddressMode::ClampToBorder => {
      set_error("WebGPU has no border address mode")
      return (0 : UInt64)
    }
  }
  let sampler_desc : @wgpu.SamplerDesc = {
    mag: wgpu_filter(desc.mag),
    min: wgpu_filter(desc.min),
    mipmap: wgpu_filter(desc.mipmap),
    address,
    min_lod: desc.min_lod,
    max_lod: desc.max_lod,
    anisotropy: desc.anisotropy,
    compare: match desc.compare_op {
      Some(op) => Some(wgpu_compare_op(op))
      None => None
    },
  }
  let sampler = try {
    state.device.create_sampler(desc=sampler_desc)
  } catch {
    e => {
      set_error(wgpu_error_text("creating the WebGPU sampler", e))
      return (0 : UInt64)
    }
  }
  store_wgpu_sampler({ sampler })
}

fn destroy_wgpu_sampler(state : WgpuSamplerState) -> Unit {
  state.sampler.destroy()
}
