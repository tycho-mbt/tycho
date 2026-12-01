// Native frame pacing: none.
//
// The native backend is synchronous end to end -- `Device::new_desc` returns a
// working device, `begin_frame` blocks until the driver accepted the submission,
// and `end_frame` presents inside that call. There is nothing to yield to, and
// sleeping here would only slow down a loop that used to run flat out.
//
// A zero also tells `wait_device_ready` that a pending device is a real failure
// rather than something to wait for.
fn frame_pace_ms() -> Int32 {
  0
}
