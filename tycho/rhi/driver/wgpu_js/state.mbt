// Browser WebGPU RHI driver (`WgpuJsDriver`) — state and SlotTable registries.
//
// All WebGPU JS API calls go through typed `laplaceliu/tycho_webgpu/js`, and
// all format/usage/blend/depth/binding-layout logic comes from `@wgpu_common`.

priv struct JsDevState {
  device : @wgpu.Device
  mut default_sampler : @wgpu.Sampler?
}

priv struct JsSwapState {
  dev : JsDevState
  surface : @wgpu.Surface
}

priv struct JsBufState {
  buffer : @wgpu.Buffer
}

priv struct JsTexState {
  tex : @wgpu.Texture
  dev : JsDevState
}

priv struct JsSamplerState {
  sampler : @wgpu.Sampler
}

priv struct JsPipeState {
  render : @wgpu.RenderPipeline?
  compute : @wgpu.ComputePipeline?
  plan : @wgpu_common.BindingPlan
}

priv struct JsCmdState {
  dev : JsDevState
  swap : JsSwapState?
  encoder : @wgpu.CommandEncoder
  mut rpass : @wgpu.RenderPass?
  mut cpass : @wgpu.ComputePass?
  mut rpipe : JsPipeState?
  mut rpipe_id : UInt64
  mut cpipe : JsPipeState?
  mut indexed : Bool
  rbinds : Map[Int, @wgpu.BindEntry]
  mut rbinds_dirty : Bool
  cbinds : Map[Int, @wgpu.BindEntry]
  mut cbinds_dirty : Bool
  tmp_bufs : Array[@wgpu.Buffer]
}

///|
pub struct WgpuJsDriver {
  priv mut err : String
  priv devices : @driver.SlotTable[JsDevState]
  priv swaps : @driver.SlotTable[JsSwapState]
  priv buffers : @driver.SlotTable[JsBufState]
  priv textures : @driver.SlotTable[JsTexState]
  priv samplers : @driver.SlotTable[JsSamplerState]
  priv pipelines : @driver.SlotTable[JsPipeState]
  priv cmds : @driver.SlotTable[JsCmdState]
  priv retired_bufs : Array[@wgpu.Buffer]
  priv blit_cache : Map[String, (@wgpu.RenderPipeline, @wgpu.Sampler)]
}

///|
pub fn WgpuJsDriver::new() -> WgpuJsDriver {
  {
    err: "",
    devices: @driver.SlotTable::new(),
    swaps: @driver.SlotTable::new(),
    buffers: @driver.SlotTable::new(),
    textures: @driver.SlotTable::new(),
    samplers: @driver.SlotTable::new(),
    pipelines: @driver.SlotTable::new(),
    cmds: @driver.SlotTable::new(),
    retired_bufs: [],
    blit_cache: {},
  }
}

fn WgpuJsDriver::fail(self : WgpuJsDriver, msg : String) -> Unit {
  self.err = msg
}

fn WgpuJsDriver::fail_log(self : WgpuJsDriver, msg : String) -> Unit {
  self.err = msg
  @wgpu.console_error(msg)
}

fn WgpuJsDriver::take_device_error(
  self : WgpuJsDriver,
  dev : JsDevState,
  fallback : String,
) -> String {
  let why = dev.device.take_error()
  if why != "" {
    self.err = why
    why
  } else {
    self.err = fallback
    fallback
  }
}

fn WgpuJsDriver::last_error_impl(self : WgpuJsDriver) -> String {
  if self.err != "" {
    return self.err
  }
  let mut found = ""
  self.devices.for_each(fn(d) {
    if found == "" {
      let e = d.device.take_error()
      if e != "" {
        found = e
      }
    }
  })
  found
}

fn WgpuJsDriver::ensure_default_sampler(
  _self : WgpuJsDriver,
  dev : JsDevState,
) -> @wgpu.Sampler? {
  match dev.default_sampler {
    Some(s) => Some(s)
    None =>
      match dev.device.create_sampler() {
        Some(s) => {
          dev.default_sampler = Some(s)
          Some(s)
        }
        None => None
      }
  }
}

fn WgpuJsDriver::retire_transient_buffers(self : WgpuJsDriver) -> Unit {
  for b in self.retired_bufs {
    b.destroy()
  }
  self.retired_bufs.clear()
}

fn WgpuJsDriver::flush_all_buffers(self : WgpuJsDriver) -> Unit {
  self.buffers.for_each(fn(b) { b.buffer.flush() })
}
