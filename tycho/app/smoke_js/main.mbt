// Browser probe for `laplaceliu/tycho/app`.
//
// Deliberately the same flow as `smoke/main.mbt`: create the device, wait for it,
// build a swapchain, draw three clear frames, read the first texel back. The only
// difference is the output channel, because a page loaded through `<script src>`
// has no stdout.
//
// This is the test for the claim in ADR-005 D5: if the frame loop really is the
// single place that knows about the target, then nothing in this file has to know
// that it is running in a browser.

///|
extern "js" fn js_report(line : String) -> Unit =
  "(line) => { console.log(line); document.title = line; const el = document.getElementById('out'); if (el) { el.textContent += line + '\\n'; } }"

///|
fn report(line : String) -> Unit {
  js_report(line)
}

///|
fn near(actual : Int, expected : Int) -> Bool {
  let diff = if actual > expected { actual - expected } else { expected - actual }
  diff <= 3
}

///|
async fn main {
  let clear = @rhi.ClearColor::rgba(0.2, 0.4, 0.8, 1.0)
  try {
    let dev = @rhi.Device::new_desc(
      @rhi.DeviceDesc::new("tycho-app-smoke-js", headless=false),
    )
    // The browser device starts pending; this call is the entire difference.
    if !@app.wait_device_ready(dev) {
      report("app js smoke: FAIL device never became ready")
      return
    }
    report("app js smoke: device \{dev.capabilities().device_name}")
    let sc = dev.create_swapchain_desc(
      @rhi.SwapchainDesc::new(
        "tycho-app-smoke-js",
        128,
        128,
        clear_color=clear,
        enable_readback=true,
      ),
    )
    let frames = @app.run(
      sc,
      fn(cb) {
        cb.begin_swapchain_pass(sc, @rhi.LoadOp::Clear, clear)
        cb.end_swapchain_pass()
      },
      max_frames=3,
    )
    report("app js smoke: frames=\{frames}")
    let pixels = sc.readback()
    if pixels.length() < 4 {
      report("app js smoke: readback unavailable")
    } else {
      // The canvas prefers bgra8unorm, so (0.2, 0.4, 0.8) lands as
      // b=204 g=102 r=51 -- the same numbers the native probe asserts.
      let b = pixels[0].to_int()
      let g = pixels[1].to_int()
      let r = pixels[2].to_int()
      let a = pixels[3].to_int()
      report("app js smoke: texel b=\{b} g=\{g} r=\{r} a=\{a}")
      if near(b, 204) && near(g, 102) && near(r, 51) && near(a, 255) {
        report("app js smoke: OK")
      } else {
        report("app js smoke: FAIL expected b=204 g=102 r=51 a=255")
      }
    }
    // Deliberately left alive: destroying the swapchain removes the canvas from
    // the document, and the only way to check a browser frame is to look at the
    // page after the loop. A probe that tears down its own window right before
    // the screenshot proves nothing.
    report("app js smoke: canvas kept for inspection")
  } catch {
    e => report("app js smoke: FAIL (\{e})")
  }
}
