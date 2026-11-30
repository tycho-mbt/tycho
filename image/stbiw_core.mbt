// Pure MoonBit port of stb_image_write v1.19 core infrastructure:
// per-call options, growable byte writer, dimension/stride validation,
// and pixel format/alpha helpers.

///|
const STBIW_ZHASH : Int = 16384

///|
/// Per-call encode options (replaces stb_image_write's global mutable flags cleanly).
pub(all) struct StbiwOptions {
  flip_vertically : Bool
  tga_with_rle : Bool
  png_compression_level : Int
  force_png_filter : Int
  jpg_quality : Int
}

///|
pub fn StbiwOptions::default() -> StbiwOptions {
  {
    flip_vertically: false,
    tga_with_rle: true,
    png_compression_level: 8,
    force_png_filter: -1,
    jpg_quality: 90,
  }
}

///|
/// Growable byte writer matching `stbi__write_context`.
priv struct StbiwWriter {
  buf : Array[Byte]
}

///|
fn StbiwWriter::new(capacity? : Int = 256) -> StbiwWriter {
  { buf: Array::new(capacity~) }
}

///|
fn StbiwWriter::length(self : StbiwWriter) -> Int {
  self.buf.length()
}

///|
fn StbiwWriter::truncate(self : StbiwWriter, new_len : Int) -> Unit {
  if new_len >= 0 && new_len < self.buf.length() {
    self.buf.truncate(new_len)
  }
}

///|
fn StbiwWriter::write_byte(self : StbiwWriter, b : Byte) -> Unit {
  self.buf.push(b)
}

///|
fn StbiwWriter::write_u8(self : StbiwWriter, v : Int) -> Unit {
  self.buf.push((v & 0xFF).to_byte())
}

///|
fn StbiwWriter::write_u16le(self : StbiwWriter, v : Int) -> Unit {
  self.buf.push((v & 0xFF).to_byte())
  self.buf.push(((v >> 8) & 0xFF).to_byte())
}

///|
fn StbiwWriter::write_u32le(self : StbiwWriter, v : Int) -> Unit {
  self.write_u32le_u(v.reinterpret_as_uint())
}

///|
fn StbiwWriter::write_u32le_u(self : StbiwWriter, v : UInt) -> Unit {
  self.buf.push((v & (0xFF : UInt)).reinterpret_as_int().to_byte())
  self.buf.push(((v >> 8) & (0xFF : UInt)).reinterpret_as_int().to_byte())
  self.buf.push(((v >> 16) & (0xFF : UInt)).reinterpret_as_int().to_byte())
  self.buf.push(((v >> 24) & (0xFF : UInt)).reinterpret_as_int().to_byte())
}

///|
fn StbiwWriter::write_u32be(self : StbiwWriter, v : Int) -> Unit {
  self.write_u32be_u(v.reinterpret_as_uint())
}

///|
fn StbiwWriter::write_u32be_u(self : StbiwWriter, v : UInt) -> Unit {
  self.buf.push(((v >> 24) & (0xFF : UInt)).reinterpret_as_int().to_byte())
  self.buf.push(((v >> 16) & (0xFF : UInt)).reinterpret_as_int().to_byte())
  self.buf.push(((v >> 8) & (0xFF : UInt)).reinterpret_as_int().to_byte())
  self.buf.push((v & (0xFF : UInt)).reinterpret_as_int().to_byte())
}

///|
fn StbiwWriter::write_zeros(self : StbiwWriter, count : Int) -> Unit {
  for _i = 0; _i < count; _i = _i + 1 {
    self.buf.push((0 : Byte))
  }
}

///|
fn StbiwWriter::write_bytes(self : StbiwWriter, src : Bytes) -> Unit {
  for i = 0; i < src.length(); i = i + 1 {
    self.buf.push(src[i])
  }
}

///|
fn StbiwWriter::write_bytes_slice(
  self : StbiwWriter,
  src : Bytes,
  start : Int,
  len : Int,
) -> Unit {
  for i = 0; i < len; i = i + 1 {
    self.buf.push(src[start + i])
  }
}

///|
fn StbiwWriter::write_fixed_bytes(
  self : StbiwWriter,
  src : FixedArray[Byte],
  start : Int,
  len : Int,
) -> Unit {
  for i = 0; i < len; i = i + 1 {
    self.buf.push(src[start + i])
  }
}

///|
fn StbiwWriter::write_ascii(self : StbiwWriter, s : String) -> Unit {
  for i = 0; i < s.length(); i = i + 1 {
    self.buf.push((s[i].to_int() & 0xFF).to_byte())
  }
}

///|
fn StbiwWriter::to_bytes(self : StbiwWriter) -> Bytes {
  Bytes::from_array(self.buf[:])
}

///|
/// Validate image dimensions and channel count matching `stbiw__validate_dimensions`.
fn stbiw_validate_dimensions(width : Int, height : Int, comp : Int) -> Bool {
  if comp < 1 || comp > 4 {
    return false
  }
  if width <= 0 || width > STBI_INT_MAX / 4 {
    return false
  }
  if height <= 0 || height > STBI_INT_MAX / 4 {
    return false
  }
  true
}

///|
/// Validate dimensions, stride, and byte buffer bounds; return effective row stride.
fn stbiw_resolve_byte_stride(
  width : Int,
  height : Int,
  comp : Int,
  stride_in_bytes : Int,
  data_len : Int,
) -> Int? {
  if !stbiw_validate_dimensions(width, height, comp) {
    return None
  }
  let stride = if stride_in_bytes == 0 { width * comp } else { stride_in_bytes }
  if stride < 0 {
    return None
  }
  let row_bytes = width.to_int64() * comp.to_int64()
  let last_row = (height - 1).to_int64() * stride.to_int64()
  if last_row + row_bytes > data_len.to_int64() {
    return None
  }
  Some(stride)
}

///|
/// Validate dimensions, float stride, and float buffer bounds; return effective row stride in floats.
fn stbiw_resolve_float_stride(
  width : Int,
  height : Int,
  comp : Int,
  stride_in_floats : Int,
  data_len : Int,
) -> Int? {
  if !stbiw_validate_dimensions(width, height, comp) {
    return None
  }
  let stride = if stride_in_floats == 0 {
    width * comp
  } else {
    stride_in_floats
  }
  if stride < 0 {
    return None
  }
  let row_floats = width.to_int64() * comp.to_int64()
  let last_row = (height - 1).to_int64() * stride.to_int64()
  if last_row + row_floats > data_len.to_int64() {
    return None
  }
  Some(stride)
}

///|
/// Write one pixel matching `stbiw__write_pixel` (channel order, alpha, pink matte).
fn stbiw_write_pixel(
  w : StbiwWriter,
  data : Bytes,
  offset : Int,
  rgb_dir : Int,
  comp : Int,
  write_alpha : Bool,
  expand_mono : Bool,
) -> Unit {
  if comp == 1 || comp == 2 {
    let y = data[offset]
    if expand_mono {
      w.write_byte(y)
      w.write_byte(y)
      w.write_byte(y)
    } else {
      w.write_byte(y)
    }
  } else if comp == 4 && !write_alpha {
    // Composite against pink background (255, 0, 255), matching stb_image_write.h.
    let d0 = data[offset].to_int()
    let d1 = data[offset + 1].to_int()
    let d2 = data[offset + 2].to_int()
    let d3 = data[offset + 3].to_int()
    let p0 = 255 + ((d0 - 255) * d3) / 255
    let p1 = 0 + ((d1 - 0) * d3) / 255
    let p2 = 255 + ((d2 - 255) * d3) / 255
    if rgb_dir < 0 {
      w.write_u8(p2)
      w.write_u8(p1)
      w.write_u8(p0)
    } else {
      w.write_u8(p0)
      w.write_u8(p1)
      w.write_u8(p2)
    }
  } else {
    w.write_byte(data[offset + (1 - rgb_dir)])
    w.write_byte(data[offset + 1])
    w.write_byte(data[offset + (1 + rgb_dir)])
  }
  if write_alpha {
    w.write_byte(data[offset + comp - 1])
  }
}

///|
/// Write all scanlines matching `stbiw__write_pixels`.
fn stbiw_write_pixels(
  w : StbiwWriter,
  data : Bytes,
  width : Int,
  height : Int,
  comp : Int,
  stride : Int,
  flip_vertically : Bool,
  rgb_dir : Int,
  vdir_in : Int,
  write_alpha : Bool,
  scanline_pad : Int,
  expand_mono : Bool,
) -> Unit {
  let vdir = if flip_vertically { -vdir_in } else { vdir_in }
  let mut j = if vdir < 0 { height - 1 } else { 0 }
  let j_end = if vdir < 0 { -1 } else { height }
  while j != j_end {
    let row_off = j * stride
    for i = 0; i < width; i = i + 1 {
      stbiw_write_pixel(
        w,
        data,
        row_off + i * comp,
        rgb_dir,
        comp,
        write_alpha,
        expand_mono,
      )
    }
    w.write_zeros(scanline_pad)
    j += vdir
  }
}
