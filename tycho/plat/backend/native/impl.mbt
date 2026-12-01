// Native implementation of `laplaceliu/tycho_plat/backend`.
//
// Everything here is a plain forward to `tycho_window`; the split exists so the
// typed API above (`laplaceliu/tycho_plat`) can compile for every target while
// the concrete windowing stays native-only.

pub fn backend_init() -> Int32 {
  @win.initialize()
}

pub fn backend_win_create(w : Int, h : Int, title : String) -> UInt64 {
  let _ = @win.initialize()
  @win.create(w, h, title)
}

pub fn backend_win_destroy(win : UInt64) -> Unit {
  @win.destroy(win)
}

pub fn backend_win_width(win : UInt64) -> Int {
  @win.width(win)
}

pub fn backend_win_height(win : UInt64) -> Int {
  @win.height(win)
}

pub fn backend_win_dpi_scale(win : UInt64) -> Double {
  @win.content_scale(win)
}

pub fn backend_win_should_close(win : UInt64) -> Bool {
  @win.should_close(win) != 0
}

pub fn backend_win_set_should_close(win : UInt64, close : Bool) -> Unit {
  @win.set_should_close(win, close)
}

pub fn backend_win_set_title(win : UInt64, title : String) -> Unit {
  @win.set_title(win, title)
}

pub fn backend_win_set_fullscreen(win : UInt64, on : Bool) -> Unit {
  @win.set_fullscreen(win, on)
}

pub fn backend_win_surface_kind(_win : UInt64) -> Int {
  match @win.platform() {
    @win.Platform::Windows => 2
    @win.Platform::MacOS => 3
    @win.Platform::Android => 4
    _ =>
      if @win.is_wayland() {
        1
      } else {
        0
      }
  }
}

pub fn backend_win_surface_a(win : UInt64) -> UInt64 {
  @win.native_display(win)
}

pub fn backend_win_surface_b(win : UInt64) -> UInt64 {
  @win.native_handle(win)
}

pub fn backend_plat_os() -> Int {
  match @win.platform() {
    @win.Platform::Windows => 1
    @win.Platform::MacOS => 2
    @win.Platform::Android => 3
    _ => 0
  }
}

pub fn backend_plat_window_system() -> Int {
  match @win.platform() {
    @win.Platform::Windows => 2
    @win.Platform::MacOS => 3
    @win.Platform::Android => 5
    _ =>
      if @win.is_wayland() {
        1
      } else {
        0
      }
  }
}

pub fn backend_win_poll() -> Unit {
  @win.poll()
}

pub fn backend_win_next_event(win : UInt64, out4 : FixedArray[Int32]) -> Int32 {
  if @win.next_event_raw(win, out4) {
    (1 : Int32)
  } else {
    (0 : Int32)
  }
}

pub fn backend_win_wait_events(timeout_ms : Int) -> Unit {
  @win.wait_events(timeout_ms)
}

pub fn backend_win_wait_frame() -> Unit {
  @win.wait_frame()
}

pub fn backend_win_refresh_rate() -> Double {
  @win.refresh_rate()
}

pub fn backend_win_mouse_x(win : UInt64) -> Double {
  let (x, _) = @win.mouse_pos(win)
  x
}

pub fn backend_win_mouse_y(win : UInt64) -> Double {
  let (_, y) = @win.mouse_pos(win)
  y
}

pub fn backend_win_mouse_button(win : UInt64, button : Int) -> Bool {
  @win.is_mouse_down(win, @win.MouseButton::from_index(button))
}

pub fn backend_win_set_cursor_mode(win : UInt64, mode : Int) -> Unit {
  let cursor_mode = match mode {
    1 => @win.CursorMode::Hidden
    2 => @win.CursorMode::Locked
    _ => @win.CursorMode::Normal
  }
  @win.set_cursor_mode(win, cursor_mode)
}

pub fn backend_win_set_cursor_shape(win : UInt64, shape : Int) -> Unit {
  let cursor_shape = match shape {
    1 => @win.CursorShape::Pointer
    2 => @win.CursorShape::IBeam
    3 => @win.CursorShape::Crosshair
    4 => @win.CursorShape::HResize
    5 => @win.CursorShape::VResize
    _ => @win.CursorShape::Default
  }
  @win.set_cursor_shape(win, cursor_shape)
}

pub fn backend_win_clipboard(win : UInt64) -> String {
  @win.clipboard_text(win)
}

pub fn backend_win_set_clipboard(win : UInt64, text : String) -> Unit {
  @win.set_clipboard_text(win, text)
}
