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
  sc.destroy()
  device.destroy()
  report("rhi js smoke: OK")
}
