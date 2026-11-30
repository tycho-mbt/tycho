// Smoke test for the platform layer: reports the resolved target, opens one
// window, drains its events and exercises the input queries. Hosts without a
// display print SKIP instead of failing, matching the rest of the repo.

fn main {
  let target = @plat.Target::current()
  println(
    "target: os=\{target.os.name()} window_system=\{target.window_system.name()}",
  )
  println("supports_vulkan=\{target.supports_vulkan()}")
  try {
    let win = @plat.Window::new(320, 200, "tycho-plat smoke")
    let (w, h) = win.framebuffer_size()
    let surface = win.surface()
    println(
      "window: \{w}x\{h} scale=\{win.content_scale()} surface=\{surface.kind.name()}",
    )
    println("surface handles: a=\{surface.a} b=\{surface.b}")

    let events = win.poll_events()
    println("events drained: \{events.length()}")
    let (mx, my) = win.mouse_pos()
    println(
      "mouse: \{mx},\{my} left_down=\{win.is_mouse_down(@plat.MouseButton::Left)}",
    )
    win.set_cursor_shape(@plat.CursorShape::Crosshair)
    win.set_cursor_mode(@plat.CursorMode::Normal)
    win.set_clipboard_text("tycho")
    println("clipboard: \{win.clipboard_text()}")
    @plat.wait_events(1)
    win.destroy()
  } catch {
    _ => println("SKIP: no window backend on this host")
  }
}
