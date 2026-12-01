// Same contract as the native smoke, against the in-page virtual file system.
//
// Nothing here touches a disk: the point is that the ABI keeps its shape on the
// browser target and that a write is visible to a later read.

fn main {
  let path = "assets/tycho_io_smoke.bin"
  let data = b"\x00\x01\x02tycho-io"
  let before = @io.asset_exists(path)
  let wrote = @io.write_file(path, data)
  let back = @io.read_file(path)
  let exists = @io.asset_exists(path)
  let t0 = @io.now_ms()
  let t1 = @io.now_ms()
  println("write: \{wrote}")
  println("read: \{back.length()}B matches=\{back == data}")
  println("exists: before=\{before} after=\{exists}")
  println("now_ms: non-decreasing=\{t1 >= t0}")
  let ok = wrote && back == data && !before && exists && t1 >= t0
  println("io js smoke: \{if ok { "OK" } else { "FAIL" }}")
}
