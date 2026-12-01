// Browser implementation of the tycho_plat backend ABI.
//
// The ABI is synchronous while several browser APIs are not; see
// `roadmap/spikes/m3-plat-js-backend.md` for the contract mapping. The three
// places where that shows are marked `DEGRADED` below, and none of them sits on
// the render path: poll / next_event / size / surface are all synchronous.
//
// Windows are kept in a JS-side registry so the ABI can stay primitive-only
// (Int / UInt64 handles, no concrete types).

extern "js" fn js_init() -> Int32 =
  "() => (typeof document !== 'undefined' && document.body) ? 0 : -1"

extern "js" fn js_win_create(w : Int, h : Int, title : String) -> Int =
  "(w, h, title) => { if (typeof document === 'undefined') return -1; const g = globalThis; if (!g.__tycho) { g.__tycho = { wins: [], dpr: (typeof devicePixelRatio !== 'undefined' ? devicePixelRatio : 1) }; } const dpr = g.__tycho.dpr; const c = document.createElement('canvas'); c.width = Math.round(w * dpr); c.height = Math.round(h * dpr); c.style.width = w + 'px'; c.style.height = h + 'px'; if (title) { document.title = title; } document.body.appendChild(c); const st = { c, w: Math.round(w * dpr), h: Math.round(h * dpr), close: false, ev: [], mx: 0, my: 0, btn: new Set() }; st.push = (k, a, b, d) => st.ev.push([k, a, b, d]); c.addEventListener('pointermove', (e) => { st.mx = e.clientX; st.my = e.clientY; }); c.addEventListener('pointerdown', (e) => { st.btn.add(e.button); st.push(2, Math.round(e.clientX), Math.round(e.clientY), e.button); }); c.addEventListener('pointerup', (e) => { st.btn.delete(e.button); st.push(3, Math.round(e.clientX), Math.round(e.clientY), e.button); }); if (typeof window !== 'undefined') { window.addEventListener('beforeunload', () => { st.close = true; }); } g.__tycho.wins.push(st); return g.__tycho.wins.length - 1; }"

extern "js" fn js_win_destroy(id : Int) -> Unit =
  "(id) => { const g = globalThis.__tycho; if (!g || !g.wins[id]) return; g.wins[id].c.remove(); g.wins[id] = null; }"

extern "js" fn js_win_width(id : Int) -> Int =
  "(id) => globalThis.__tycho.wins[id].w"

extern "js" fn js_win_height(id : Int) -> Int =
  "(id) => globalThis.__tycho.wins[id].h"

extern "js" fn js_dpi_scale(id : Int) -> Double =
  "(id) => globalThis.__tycho.dpr"

extern "js" fn js_should_close(id : Int) -> Bool =
  "(id) => globalThis.__tycho.wins[id].close"

extern "js" fn js_set_should_close(id : Int, v : Bool) -> Unit =
  "(id, v) => { globalThis.__tycho.wins[id].close = v; }"

extern "js" fn js_set_title(id : Int, t : String) -> Unit =
  "(id, t) => { document.title = t; }"

extern "js" fn js_set_fullscreen(id : Int, on : Bool) -> Unit =
  "(id, on) => { const c = globalThis.__tycho.wins[id].c; if (on) { if (c.requestFullscreen) c.requestFullscreen().catch(() => {}); } else if (document.exitFullscreen && document.fullscreenElement) { document.exitFullscreen().catch(() => {}); } }"

///|
pub fn backend_init() -> Int32 {
  js_init()
}

///|
pub fn backend_win_create(w : Int, h : Int, title : String) -> UInt64 {
  let id = js_win_create(w, h, title)
  if id < 0 {
    (0 : UInt64)
  } else {
    (id + 1).to_uint64()
  }
}

///|
pub fn backend_win_destroy(handle : UInt64) -> Unit {
  js_win_destroy(handle.to_int() - 1)
}

///|
pub fn backend_win_width(handle : UInt64) -> Int {
  js_win_width(handle.to_int() - 1)
}

///|
pub fn backend_win_height(handle : UInt64) -> Int {
  js_win_height(handle.to_int() - 1)
}

///|
pub fn backend_win_dpi_scale(handle : UInt64) -> Double {
  js_dpi_scale(handle.to_int() - 1)
}

///|
pub fn backend_win_should_close(handle : UInt64) -> Bool {
  js_should_close(handle.to_int() - 1)
}

///|
pub fn backend_win_set_should_close(handle : UInt64, value : Bool) -> Unit {
  js_set_should_close(handle.to_int() - 1, value)
}

///|
pub fn backend_win_set_title(handle : UInt64, title : String) -> Unit {
  js_set_title(handle.to_int() - 1, title)
}

///|
pub fn backend_win_set_fullscreen(handle : UInt64, on : Bool) -> Unit {
  js_set_fullscreen(handle.to_int() - 1, on)
}

///|
/// `SurfaceKind::CanvasGpu`, the code `plat` decodes to the canvas surface.
pub fn backend_win_surface_kind(_handle : UInt64) -> Int {
  5
}

///|
/// The canvas id, which is what `rhi/backend/js` needs to build a surface.
pub fn backend_win_surface_a(handle : UInt64) -> UInt64 {
  (handle.to_int() - 1).to_uint64()
}

///|
/// Browser surfaces have a single handle; the native backends use two
/// (display + window).
pub fn backend_win_surface_b(_handle : UInt64) -> UInt64 {
  (0 : UInt64)
}

///|
/// `Os::Web`.
pub fn backend_plat_os() -> Int {
  5
}

///|
/// `WindowSystem::Canvas`.
pub fn backend_plat_window_system() -> Int {
  6
}

extern "js" fn js_poll(id : Int) -> Unit =
  "(id) => { const st = globalThis.__tycho.wins[id]; if (!st) return; st.ready = (st.ready || []).concat(st.ev); st.ev = []; }"

///|
/// Moves freshly delivered DOM events into the queue `next_event` reads.
pub fn backend_win_poll() -> Unit {
  let count = js_win_count()
  for i = 0; i < count; i = i + 1 {
    js_poll(i)
  }
}

extern "js" fn js_win_count() -> Int =
  "() => (globalThis.__tycho ? globalThis.__tycho.wins.length : 0)"

extern "js" fn js_next_event(id : Int, out : FixedArray[Int32]) -> Int32 =
  "(id, out) => { const st = globalThis.__tycho.wins[id]; if (!st || !st.ready || st.ready.length === 0) return 0; const e = st.ready.shift(); out[0] = e[0]; out[1] = e[1]; out[2] = e[2]; out[3] = e[3]; return 1; }"

///|
/// Pops one event into `out` as `[kind, a, b, c]`, returning 1 when one was
/// written -- the same encoding the native backends produce.
pub fn backend_win_next_event(handle : UInt64, out : FixedArray[Int32]) -> Int32 {
  js_next_event(handle.to_int() - 1, out)
}

extern "js" fn js_wait(ms : Int) -> Unit =
  "(ms) => { if (typeof setTimeout === 'function' && ms > 0) setTimeout(() => {}, 0); }"

///|
/// DEGRADED: the ABI is synchronous but a browser can only wait asynchronously,
/// so this returns immediately. Event-driven loops poll once per animation frame
/// instead of blocking here.
pub fn backend_win_wait_events(_ms : Int) -> Unit {
  js_wait(0)
}

pub fn backend_win_wait_frame() -> Unit {
  // The browser already paces presentation via requestAnimationFrame.
}

pub fn backend_win_refresh_rate() -> Double {
  60.0
}

extern "js" fn js_mouse_x(id : Int) -> Double =
  "(id) => globalThis.__tycho.wins[id].mx"

extern "js" fn js_mouse_y(id : Int) -> Double =
  "(id) => globalThis.__tycho.wins[id].my"

///|
pub fn backend_win_mouse_x(handle : UInt64) -> Double {
  js_mouse_x(handle.to_int() - 1)
}

///|
pub fn backend_win_mouse_y(handle : UInt64) -> Double {
  js_mouse_y(handle.to_int() - 1)
}

extern "js" fn js_mouse_down(id : Int, button : Int) -> Bool =
  "(id, b) => globalThis.__tycho.wins[id].btn.has(b)"

///|
pub fn backend_win_mouse_button(handle : UInt64, button : Int) -> Bool {
  js_mouse_down(handle.to_int() - 1, button)
}

extern "js" fn js_cursor_mode(id : Int, mode : Int) -> Unit =
  "(id, mode) => { const c = globalThis.__tycho.wins[id].c; if (mode === 1) { if (c.requestPointerLock) c.requestPointerLock(); } else if (document.exitPointerLock && document.pointerLockElement) { document.exitPointerLock(); } }"

///|
pub fn backend_win_set_cursor_mode(handle : UInt64, mode : Int) -> Unit {
  js_cursor_mode(handle.to_int() - 1, mode)
}

extern "js" fn js_cursor_shape(id : Int, shape : Int) -> Unit =
  "(id, shape) => { const names = ['default', 'default', 'pointer', 'text', 'crosshair', 'move', 'ew-resize', 'ns-resize', 'not-allowed']; const c = globalThis.__tycho.wins[id].c; c.style.cursor = names[shape] || 'default'; }"

///|
/// DEGRADED: there is no cursor-shape protocol in the browser, only a CSS
/// `cursor` keyword, so the closest keyword is used.
pub fn backend_win_set_cursor_shape(handle : UInt64, shape : Int) -> Unit {
  js_cursor_shape(handle.to_int() - 1, shape)
}

///|
/// DEGRADED: `navigator.clipboard.readText()` returns a Promise and the ABI
/// returns a `String`, so this reports empty. Paste arrives as a DOM `paste`
/// event payload instead.
pub fn backend_win_clipboard(_handle : UInt64) -> String {
  ""
}

extern "js" fn js_set_clipboard(text : String) -> Unit =
  "(t) => { if (navigator.clipboard && navigator.clipboard.writeText) navigator.clipboard.writeText(t).catch(() => {}); }"

///|
pub fn backend_win_set_clipboard(_handle : UInt64, text : String) -> Unit {
  js_set_clipboard(text)
}
