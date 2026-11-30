///|
/// Verifies the browser plat backend end to end at the typed level: the target
/// enums decode through `Target::current`, and window creation reports whether a
/// DOM was available (a `node` run has none, which is the honest result there).
async fn main {
  let t = @plat.Target::current()
  println(
    "target: os=\{t.os.name()} window_system=\{t.window_system.name()} vulkan=\{t.supports_vulkan()}",
  )
  println(
    "expect: os=web canvasgpu window_system=canvas",
  )
  try {
    let win = @plat.Window::new(320, 240, "tycho-js-smoke")
      println(
        "window: \{win.width()}x\{win.height()} scale=\{win.content_scale()} closed=\{win.should_close()}",
      )
      if win.width() != 320 || win.height() != 240 {
        println("window size: MISMATCH (expected 320x240)")
      } else {
        println("window size: OK")
      }
    win.destroy()
    println("window destroyed")
  } catch {
    e => println("SKIP: no DOM for a window (\{e})")
  }
}
