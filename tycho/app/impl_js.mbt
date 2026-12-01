// Browser frame pacing: one 60 Hz frame.
//
// Two things need it, and they are the same thing:
//
//   - the device starts *pending*; `requestAdapter` / `requestDevice` resolve on
//     a microtask, which never runs while synchronous code holds the stack;
//   - a canvas shows nothing until the browser reaches its next frame, so the
//     loop has to return to the event loop between presents.
//
// 16 ms is one frame at 60 Hz. `@async.sleep` reaches the real timer on js
// (setTimeout), which is exactly the "give the browser a turn" this needs.
fn frame_pace_ms() -> Int32 {
  16
}
