// Browser side of tycho_io.
//
// A browser has no synchronous disk read: `fetch` is a promise, and blocking on
// it would freeze the page (the same lesson as the js RHI backend, see
// roadmap/spikes/m0-v5-js-webgpu-binding.md §4a). So the synchronous API is
// served from an in-page file map, and callers that have real URLs preload them
// into that map before the synchronous read.
//
// The map is the honest part of this design: within one page, what `write_file`
// wrote is what `read_file` reads back; across page loads nothing persists.

extern "js" fn js_read(path : String) -> Bytes =
  "(p) => { const g = globalThis.__tycho_io; if (!g || !g.files) return new Uint8Array(0); const v = g.files[p]; if (!v) return new Uint8Array(0); return v instanceof Uint8Array ? v : new Uint8Array(v); }"

extern "js" fn js_write(path : String, data : Bytes) -> Int =
  "(p, d) => { const g = globalThis; if (!g.__tycho_io) g.__tycho_io = { files: Object.create(null) }; g.__tycho_io.files[p] = d; return 1; }"

extern "js" fn js_exists(path : String) -> Int =
  "(p) => { const g = globalThis.__tycho_io; return (g && g.files && Object.prototype.hasOwnProperty.call(g.files, p)) ? 1 : 0; }"

// `Date.now()` is wall-clock, but it is the only millisecond source available
// without adding a worker; callers use it to measure elapsed time, which is
// correct as long as the clock is not stepped during the measurement.
extern "js" fn js_now_ms() -> Double =
  "() => Date.now()"

fn c_read_file(path : String) -> Bytes {
  js_read(path)
}

fn c_write_file(path : String, data : Bytes) -> Int32 {
  js_write(path, data)
}

fn c_asset_exists(path : String) -> Int32 {
  js_exists(path)
}

fn c_now_ms() -> UInt64 {
  js_now_ms().to_uint64()
}
