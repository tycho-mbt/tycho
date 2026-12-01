// Native probe for `laplaceliu/tycho/app`.
//
// The same source runs on both targets from `smoke_js/`; only the way it reports
// differs (stdout here, console + document.title there). That is the point of the
// package: the frame loop and the device wait have no target-specific code left.

///|
fn near(actual : Int, expected : Int) -> Bool {
  let diff = if actual > expected { actual - expected } else { expected - actual }
  diff <= 3
}

///|
async fn main {
  let clear = @rhi.ClearColor::rgba(0.2, 0.4, 0.8, 1.0)
  try {
    let dev = @rhi.Device::new_desc(@rhi.DeviceDesc::new("tycho-app-smoke"))
    if !@app.wait_device_ready(dev) {
      println("app smoke: FAIL device never became ready")
      return
    }
    println("app smoke: device \{dev.capabilities().device_name}")
    let sc = dev.create_swapchain_desc(
      @rhi.SwapchainDesc::new(
        "tycho-app-smoke",
        128,
        128,
        clear_color=clear,
        enable_readback=true,
      ),
    )
    // Three frames, each a clear. Nothing here branches on the target: the
    // native pace is zero, so this runs as fast as the driver allows.
    let frames = @app.run(
      sc,
      fn(cb) {
        cb.begin_swapchain_pass(sc, @rhi.LoadOp::Clear, clear)
        cb.end_swapchain_pass()
      },
      max_frames=3,
    )
    println("app smoke: frames=\{frames}")
    let pixels = sc.readback()
    if pixels.length() < 4 {
      println("app smoke: readback unavailable")
    } else {
      // BGRA8 swapchain: (0.2, 0.4, 0.8) lands as b=204 g=102 r=51.
      let b = pixels[0].to_int()
      let g = pixels[1].to_int()
      let r = pixels[2].to_int()
      let a = pixels[3].to_int()
      println("app smoke: texel b=\{b} g=\{g} r=\{r} a=\{a}")
      if near(b, 204) && near(g, 102) && near(r, 51) && near(a, 255) {
        println("app smoke: OK")
      } else {
        println("app smoke: FAIL expected b=204 g=102 r=51 a=255")
      }
    }
    sc.destroy()
    dev.destroy()
  } catch {
    e => println("app smoke: SKIP (\{e})")
  }
}
