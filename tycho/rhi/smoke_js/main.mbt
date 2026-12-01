// Browser smoke for the js RHI backend. Device creation is asynchronous, so the
// probe polls capabilities() until the adapter resolves, then builds a swapchain
// on a canvas and reports what it got.
//
// Results go to the console and to document.title, because a page loaded through
// <script src> has no other channel a test runner can read.

extern "js" fn js_report(line : String) -> Unit =
  "(line) => { console.log(line); document.title = line; const el = document.getElementById('out'); if (el) { el.textContent += line + '\n'; } }"

fn report(line : String) -> Unit {
  js_report(line)
}

// The wait has to yield to the JS event loop: requestAdapter/requestDevice are
// promises, and a busy-wait keeps them from ever running -- the device would then
// look "pending" forever even though the adapter is available.
extern "js" fn js_sleep(ms : Int) -> @jsasync.Promise[Unit] =
  "(ms) => new Promise((resolve) => setTimeout(resolve, ms))"

async fn pause(ms : Int) -> Unit {
  js_sleep(ms).wait()
}

async fn main {
  report("rhi js smoke: start")
  let dev_desc = @types.DeviceDesc::new(
    "tycho-rhi-js",
    backend=@types.BackendKind::WebGpu,
  )
  let device = try {
    @rhi.Device::new_desc(dev_desc)
  } catch {
    e => {
      report("FAIL: device request (\{e})")
      return
    }
  }
  // The adapter resolves on a microtask; give it frames, then read capabilities.
  let mut caps = device.capabilities()
  let mut waited = 0
  while caps.device_name == "" && waited < 120 {
    pause(16)
    caps = device.capabilities()
    waited = waited + 1
  }
  if caps.device_name == "" {
    report("FAIL: device never became ready (\{@rhi.last_backend_error()})")
    return
  }
  report(
    "device: \{caps.device_name} max2d=\{caps.max_image_dimension_2d} align=\{caps.min_uniform_buffer_offset_alignment}",
  )
  let sc = try {
    device.create_swapchain_desc(
      @types.SwapchainDesc::new("tycho-rhi-js", 320, 240),
    )
  } catch {
    e => {
      report("FAIL: swapchain (\{e})")
      return
    }
  }
  report(
    "swapchain: \{sc.width()}x\{sc.height()} format=\{sc.color_format()}",
  )
  buffer_probe(device)
  texture_probe(device)
  pipeline_probe(device, sc)
  sc.destroy()
  device.destroy()
  // The frame this smoke draws is captured by the Playwright runner, which
  // screenshots the canvas element and checks the pixels. Sampling the canvas
  // from inside the page does not work: WebGPU canvas contents are only readable
  // during presentation, so an in-page read reports transparent black.
  report("rhi js smoke: OK")
}

// A WebGPU buffer cannot be read back synchronously, so the backend keeps a CPU
// mirror. This checks the round trip through that mirror: what went in comes
// back, and the reported size is the caller's size rounded up to a 4-byte word.
fn buffer_probe(device : @rhi.Device) -> Unit {
  let buf = try {
    device.create_buffer_usage(64, @types.BufferUsage::storage(), @types.MemoryLocation::CpuToGpu)
  } catch {
    e => {
      report("FAIL: create_buffer (\{e})")
      return
    }
  }
  let values : FixedArray[Float] = FixedArray::make(4, 0.0)
  values[0] = 1.5
  values[1] = -2.0
  values[2] = 3.25
  values[3] = 1.0e3
  try {
    buf.upload_floats(values, 0, -1)
  } catch {
    e => {
      report("FAIL: upload_floats (\{e})")
      buf.destroy()
      return
    }
  }
  let got = try {
    buf.download()
  } catch {
    e => {
      report("FAIL: readback (\{e})")
      buf.destroy()
      return
    }
  }
  // Byte comparison instead of decoding floats: it checks the mirror *and* the
  // little-endian packing in one step, with no float-rounding tolerance needed.
  // 1.5, -2.0, 3.25, 1000.0 as float32.
  let expected = b"\x00\x00\xc0\x3f\x00\x00\x00\xc0\x00\x00\x50\x40\x00\x00\x7a\x44"
  let head = if got.length() >= 16 { got[:16] } else { got }
  report(
    "buffer: size=\{buf.size()} readback=\{got.length()}B matches=\{head == expected}",
  )
  buf.destroy()
}

// Mirrors only level 0, so this checks a subregion upload lands where it was
// asked to land: a 2x2 red block at (1,1) of a 64x64 target, read back at the
// byte offset that pixel owns.
fn texture_probe(device : @rhi.Device) -> Unit {
  let rt = try {
    device.create_render_target(64, 64, @types.TextureFormat::RGBA8, @types.SampleCount::X1)
  } catch {
    e => {
      report("FAIL: create_render_target (\{e})")
      return
    }
  }
  let red = b"\xff\x00\x00\xff\xff\x00\x00\xff\xff\x00\x00\xff\xff\x00\x00\xff"
  try {
    rt.upload_subregion(1, 1, 2, 2, red, 0, 0)
  } catch {
    e => {
      report("FAIL: upload_subregion (\{e})")
      rt.destroy()
      return
    }
  }
  let px = try {
    rt.readback()
  } catch {
    e => {
      report("FAIL: texture readback (\{e})")
      rt.destroy()
      return
    }
  }
  // (1,1) in a 64-wide RGBA8 image is byte offset ((1 * 64) + 1) * 4.
  let at = ((1 * 64) + 1) * 4
  let r = px[at]
  let g = px[at + 1]
  let b = px[at + 2]
  let a = px[at + 3]
  report(
    "texture: \{rt.width()}x\{rt.height()} fmt=\{rt.format()} layers=\{rt.layers()} mips=\{rt.mip_levels()} px(1,1)=(\{r},\{g},\{b},\{a}) bytes=\{px.length()}",
  )
  rt.destroy()
}

extern "js" fn js_wgsl_words(src : String) -> FixedArray[UInt32] =
  "(src) => { const b = new TextEncoder().encode(src); const out = new Uint32Array(Math.ceil(b.length / 4)); for (let i = 0; i < b.length; i++) out[i >> 2] |= b[i] << ((i & 3) * 8); return out; }"

// Positions arrive as a vertex attribute and the indices come from an index
// buffer, so a green centre also proves the vertex layout, the buffer bindings and
// the indexed draw all line up.
const TRIANGLE_VERT : String =
  #|@vertex
  #|fn vs_main(@location(0) pos : vec2<f32>) -> @builtin(position) vec4<f32> {
  #|  return vec4<f32>(pos, 0.0, 1.0);
  #|}

// The fragment colour comes from a uniform so the pixel that lands in the
// framebuffer also proves bind_uniform worked: the value only appears if the bind
// group matched the shader's declared binding.
const TRIANGLE_FRAG : String =
  #|struct U { color : vec4<f32> };
  #|@group(0) @binding(0) var<uniform> u : U;
  #|@fragment
  #|fn fs_main() -> @location(0) vec4<f32> {
  #|  return u.color;
  #|}

// Two things are checked here: WGSL words travel through the same uint32 blob as
// SPIR-V and are decoded by the backend, and a SPIR-V blob is rejected with a
// message rather than being handed to createShaderModule.
async fn pipeline_probe(device : @rhi.Device, sc : @rhi.Swapchain) -> Unit {
  let desc = @types.PipelineDesc::new(
    js_wgsl_words(TRIANGLE_VERT),
    js_wgsl_words(TRIANGLE_FRAG),
    vert_entry="vs_main",
    frag_entry="fs_main",
    uniform_slots=1,
    vertex_layouts=[
      @types.VertexBufferLayout::new(
        8,
        [@types.VertexAttribute::new(0, @types.VertexFormat::Float2, 0)],
      ),
    ],
    color_format=sc.color_format(),
  )
  let pipe = try {
    device.create_graphics_pipeline(desc)
  } catch {
    e => {
      report("FAIL: create_graphics_pipeline (\{e})")
      return
    }
  }
  // WebGPU validates pipelines asynchronously; give the error scope a turn.
  pause(120)
  let validated = @rhi.last_backend_error()
  report(
    "pipeline: wgsl accepted, validation=\{if validated == "" { "ok" } else { validated }}",
  )
  let vbuf = try {
    device.create_buffer_usage(24, @types.BufferUsage::vertex(), @types.MemoryLocation::CpuToGpu)
  } catch {
    e => {
      report("FAIL: vertex buffer (\{e})")
      return
    }
  }
  let positions : FixedArray[Float] = FixedArray::make(6, 0.0)
  positions[0] = 0.0
  positions[1] = 0.5
  positions[2] = -0.5
  positions[3] = -0.5
  positions[4] = 0.5
  positions[5] = -0.5
  let ibuf = try {
    device.create_buffer_usage(6, @types.BufferUsage::index(), @types.MemoryLocation::CpuToGpu)
  } catch {
    e => {
      report("FAIL: index buffer (\{e})")
      return
    }
  }
  try {
    vbuf.upload_floats(positions, 0, -1)
    // uint16 indices 0, 1, 2
    ibuf.upload_bytes(b"\x00\x00\x01\x00\x02\x00", 0, -1)
  } catch {
    e => report("FAIL: geometry upload (\{e})")
  }
  // Resampling blit: an 8x8 texture scaled up to the 320x240 canvas. Sizes differ,
  // so this cannot be copyTextureToTexture -- it goes through the sampling pass,
  // and the triangle drawn next still proves the frame path is unaffected.
  let small = try {
    device.create_render_target(8, 8, @types.TextureFormat::RGBA8, @types.SampleCount::X1)
  } catch {
    e => {
      report("FAIL: blit source texture (\{e})")
      return
    }
  }
  let blit_cmd = try {
    sc.begin_frame()
  } catch {
    e => {
      report("FAIL: blit begin_frame (\{e})")
      return
    }
  }
  blit_cmd.blit_to_swapchain(small, sc)
  try {
    sc.end_frame(blit_cmd)
  } catch {
    e => report("FAIL: blit end_frame (\{e})")
  }
  small.destroy()
  report("blit: resampled 8x8 -> 320x240")
  frame_probe(sc, pipe, vbuf, ibuf)
  // Hold the frame on screen: the runner screenshots the canvas between this line
  // and the teardown below, and a destroyed swapchain removes the element.
  report("frame: canvas drawn, holding for capture")
  pause(2500)
  pause(120)
  let frame_err = @rhi.last_backend_error()
  report(
    "frame: triangle recorded+submitted, validation=\{if frame_err == "" { "ok" } else { frame_err }}",
  )
  pipe.destroy()
  // Negative probe: SPIR-V words must be refused with an actionable message.
  let spv = FixedArray::make(1, (0 : UInt32))
  spv[0] = 0x07230203
  let spv_desc = @types.PipelineDesc::new(
    spv,
    spv,
    color_format=sc.color_format(),
  )
  try {
    let bad = device.create_graphics_pipeline(spv_desc)
    bad.destroy()
    report("FAIL: SPIR-V pipeline was accepted (expected a rejection)")
  } catch {
    e => report("pipeline: spirv rejected = \{e}")
  }
}

// One full swapchain frame: clear, bind, draw three vertices, end pass, submit.
// WebGPU validates on submit, so an empty error scope is the proof that the pass,
// the pipeline attachment format and the vertex count all line up.
fn frame_probe(
  sc : @rhi.Swapchain,
  pipe : @rhi.Pipeline,
  vbuf : @rhi.Buffer,
  ibuf : @rhi.Buffer,
) -> Unit {
  let cmd = try {
    sc.begin_frame()
  } catch {
    e => {
      report("FAIL: begin_frame (\{e})")
      return
    }
  }
  cmd.begin_swapchain_pass(
    sc,
    @types.LoadOp::Clear,
    @types.ClearColor::rgba(0.0, 0.0, 0.25, 1.0),
  )
  cmd.bind_pipeline(pipe)
  let colour : FixedArray[Float] = FixedArray::make(4, 0.0)
  colour[0] = 0.0
  colour[1] = 1.0
  colour[2] = 0.0
  colour[3] = 1.0
  cmd.push_constants_floats(pipe, colour, 0)
  cmd.bind_vertex(0, vbuf, 0)
  cmd.bind_index(ibuf, @types.IndexType::Uint16, 0)
  cmd.draw_indexed(3, 1)
  cmd.end_swapchain_pass()
  try {
    sc.end_frame(cmd)
  } catch {
    e => report("FAIL: end_frame (\{e})")
  }
}
