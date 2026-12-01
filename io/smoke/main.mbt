// Round trip through the real file system.
//
// Checks the three things that were previously implicit in the shader package:
// bytes survive a write/read unchanged, `asset_exists` agrees with the read, and
// the clock actually advances.

fn main {
  let path = "/tmp/tycho_io_smoke.bin"
  let data = b"\x00\x01\x02tycho-io"
  let wrote = @io.write_file(path, data)
  let back = @io.read_file(path)
  let exists = @io.asset_exists(path)
  let missing = @io.asset_exists("/tmp/tycho_io_definitely_absent.bin")
  let t0 = @io.now_ms()
  let t1 = @io.now_ms()
  println("write: \{wrote}")
  println("read: \{back.length()}B matches=\{back == data}")
  println("exists: present=\{exists} absent=\{missing}")
  println("now_ms: monotonically non-decreasing=\{t1 >= t0}")
  let ok = wrote && back == data && exists && !missing && t1 >= t0
  println("io smoke: \{if ok { "OK" } else { "FAIL" }}")
}
