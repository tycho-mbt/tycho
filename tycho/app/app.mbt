// The single authority for frame driving (ADR-005 D5).
//
// Everything below the ABI is synchronous: `Device::create_*, `begin_frame`,
// `end_frame` all return before the GPU is done, because a virtual package can
// only carry `UInt64` handles and `Int32` codes. That works on native, where the
// calls block until the driver accepted them.
//
// A browser has no such luck. `requestAdapter` and `requestDevice` are promises,
// so the js backend hands out a *pending* device: `capabilities()` and
// `create_swapchain()` return zero until the adapter resolves, and a busy-wait
// keeps the promise from ever running (roadmap/spikes/m0-v5-js-webgpu-binding.md).
// A canvas also only shows what was written after the browser reaches its next
// frame, so a loop that never returns to the event loop presents nothing.
//
// Both problems are the same problem: the loop has to yield. These three
// functions are where it yields, so that examples contain no target conditions
// and no polling loops of their own.
//
// The yielding is done with `@async.sleep`, which is implemented for both
// targets by `moonbitlang/core/async`; only the frame interval comes from a
// per-target file. Callers therefore need `async fn main`, which both targets
// support.

///|
/// Wait until the backend reports a usable device.
///
/// Native creates the device inside `Device::new_desc`, so this is a single
/// `capabilities()` call that never fails. On the browser the adapter resolves
/// on a microtask, so this polls and yields until `device_name` is non-empty.
///
/// Returns `false` only when `budget_ms` elapsed without a device -- the js
/// backend reports "not ready yet" the same way it reports nothing else, so a
/// timeout is the only failure this can distinguish.
pub async fn wait_device_ready(
  dev : @rhi.Device,
  budget_ms? : Int = 5000,
) -> Bool {
  let step = frame_pace_ms()
  let caps = dev.capabilities()
  if caps.device_name != "" {
    return true
  }
  if step <= 0 {
    // Native: a pending device is not a timing problem, it is a failure.
    return false
  }
  let mut waited = 0
  while waited < budget_ms {
    @async.sleep(step)
    waited = waited + step
    if dev.capabilities().device_name != "" {
      return true
    }
  }
  false
}

///|
/// Whether this batch of events asks the loop to pause rendering: the host
/// surface went away or the app entered background (Android lifecycle). Desktop
/// and browser targets never emit these, so the check is a no-op there.
fn lifecycle_paused(events : Array[@plat.Event]) -> Bool {
  for ev in events {
    match ev {
      @plat.Event::AppSuspended | @plat.Event::SurfaceDestroyed => return true
      _ => ()
    }
  }
  false
}

///|
/// Block until the host brings the surface back (or asks to quit). Returns
/// `false` on quit. On Android `wait_events` parks on the ALooper, so this
/// costs no CPU while the app is in background.
fn wait_resume(sc : @rhi.Swapchain) -> Bool {
  let mut paused = true
  while paused {
    @plat.wait_events(100)
    for ev in sc.poll_events() {
      match ev {
        @plat.Event::CloseRequested => return false
        @plat.Event::KeyDown(k, _) =>
          if k == @plat.KeyCode::Escape {
            return false
          }
        @plat.Event::AppResumed | @plat.Event::SurfaceCreated => paused = false
        _ => ()
      }
    }
  }
  true
}

///|
/// Begin a frame: drain events, adopt a resize, and yield for frame pacing.
///
/// Returns the events seen this frame, or `None` once the window was closed or
/// Esc was pressed -- the two quit conditions every example honours.
///
/// The loop body still owns `begin_frame` / `end_frame`, because it owns what is
/// drawn between them; use `run` to skip the boilerplate.
pub async fn next_frame(sc : @rhi.Swapchain) -> Array[@plat.Event]? noraise {
  let mut quit = sc.should_close()
  let events = sc.poll_events()
  for ev in events {
    match ev {
      @plat.Event::CloseRequested => quit = true
      @plat.Event::KeyDown(k, _) => if k == @plat.KeyCode::Escape { quit = true }
      _ => ()
    }
  }
  if quit {
    return None
  }
  if lifecycle_paused(events) && !wait_resume(sc) {
    return None
  }
  // A resize only needs to be adopted, not to abort the frame: the next
  // `begin_frame` recreates the swapchain against the new extent.
  try {
    sc.sync_size()
  } catch {
    _ => ()
  }
  let step = frame_pace_ms()
  if step > 0 {
    @async.sleep(step)
  }
  // Android AChoreographer pacing (no-op unless TYCHO_ANDROID_CHOREOGRAPHER=1).
  @plat.wait_frame()
  Some(events)
}

///|
/// Run `update` once per frame until the window closes, and return the number of
/// frames presented.
///
/// `max_frames` stops the loop early, which is what a test or a `--frames N`
/// still image needs; negative means "until quit". The callback receives the
/// frame's command buffer and must leave it ready to present -- this function
/// calls `end_frame`, so a callback that also presents would double-present.
pub async fn run(
  sc : @rhi.Swapchain,
  update : (@rhi.CommandBuffer) -> Unit raise @rhi.RhiError,
  max_frames? : Int = -1,
) -> Int raise @rhi.RhiError {
  let mut frames = 0
  let mut running = true
  while running && (max_frames < 0 || frames < max_frames) {
    match next_frame(sc) {
      None => running = false
      Some(_) => {
        let mut cb_opt : @rhi.CommandBuffer? = None
        try {
          cb_opt = Some(sc.begin_frame())
        } catch {
          err => {
            // The host surface can disappear between frames (Android
            // background). The driver reports it deterministically; wait for
            // the lifecycle to bring it back instead of aborting the app.
            if @rhi.last_backend_error().contains("surface unavailable") {
              if !wait_resume(sc) {
                running = false
              }
            } else {
              raise err
            }
          }
        }
        match cb_opt {
          Some(cb) => {
            update(cb)
            sc.end_frame(cb)
            frames = frames + 1
          }
          None => ()
        }
      }
    }
  }
  frames
}

///|
/// Read a texture's pixels, waiting for them if the backend needs to.
///
/// Native answers on the first call. A browser copies the texture into a buffer and
/// maps it, and `mapAsync` is a promise, so the backend reports "queued" until the
/// mapping resolves; this retries and yields until it does. That is the same split
/// as `wait_device_ready`: the asynchronous part of the ABI lives here, and callers
/// above see one `async` function.
///
/// Returns `None` when the backend cannot deliver within `budget_ms` -- a
/// multisampled attachment, a texture with no copy source usage, or a device that
/// went away.
pub async fn read_texture(
  tex : @rhi.Texture,
  budget_ms? : Int = 3000,
) -> FixedArray[Byte]? {
  let step = frame_pace_ms()
  let mut waited = 0
  let mut first = true
  while first || (step > 0 && waited < budget_ms) {
    first = false
    let got = try {
      Some(tex.readback())
    } catch {
      _ => None
    }
    match got {
      Some(px) => return Some(px)
      None => ()
    }
    if step <= 0 {
      // Native: a failure is not a timing problem, so retrying cannot help.
      return None
    }
    @async.sleep(step)
    waited = waited + step
  }
  None
}
