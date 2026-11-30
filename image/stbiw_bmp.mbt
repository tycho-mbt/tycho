// Pure MoonBit port of stb_image_write v1.19 BMP writer
// (24-bit BMP for 1/2/3 channels, 32-bit BITFIELDS V4 BMP for 4 channels).

///|
/// Encode 8-bit pixels as a BMP file in memory.
///
/// `comp != 4` writes a 24-bit RGB bitmap; `comp == 4` writes a 32-bit
/// BI_BITFIELDS bitmap with an alpha mask (V4 header), matching upstream.
pub fn stbi_write_bmp_to_memory(
  width : Int,
  height : Int,
  comp : Int,
  data : Bytes,
  stride_in_bytes? : Int = 0,
  options? : StbiwOptions,
) -> Bytes? {
  let opts = match options {
    Some(o) => o
    None => StbiwOptions::default()
  }
  let stride = match stbiw_resolve_byte_stride(
    width,
    height,
    comp,
    stride_in_bytes,
    data.length(),
  ) {
    Some(s) => s
    None => return None
  }
  let w = StbiwWriter::new(capacity=128)
  if comp != 4 {
    let pad = (-width * 3) & 3
    w.write_u8(66) // 'B'
    w.write_u8(77) // 'M'
    w.write_u32le(14 + 40 + (width * 3 + pad) * height)
    w.write_u16le(0)
    w.write_u16le(0)
    w.write_u32le(14 + 40)
    w.write_u32le(40)
    w.write_u32le(width)
    w.write_u32le(height)
    w.write_u16le(1)
    w.write_u16le(24)
    for _i = 0; _i < 6; _i = _i + 1 {
      w.write_u32le(0)
    }
    stbiw_write_pixels(
      w,
      data,
      width,
      height,
      comp,
      stride,
      opts.flip_vertically,
      -1,
      -1,
      false,
      pad,
      true,
    )
  } else {
    w.write_u8(66)
    w.write_u8(77)
    w.write_u32le(14 + 108 + width * height * 4)
    w.write_u16le(0)
    w.write_u16le(0)
    w.write_u32le(14 + 108)
    w.write_u32le(108)
    w.write_u32le(width)
    w.write_u32le(height)
    w.write_u16le(1)
    w.write_u16le(32)
    w.write_u32le(3) // BI_BITFIELDS
    for _i = 0; _i < 5; _i = _i + 1 {
      w.write_u32le(0)
    }
    w.write_u32le(0xFF0000)
    w.write_u32le(0xFF00)
    w.write_u32le(0xFF)
    w.write_u32le(0xFF000000)
    w.write_u32le(0x73524742) // 'sRGB'
    for _i = 0; _i < 9; _i = _i + 1 {
      w.write_u32le(0) // endpoints
    }
    for _i = 0; _i < 3; _i = _i + 1 {
      w.write_u32le(0) // gamma
    }
    stbiw_write_pixels(
      w,
      data,
      width,
      height,
      comp,
      stride,
      opts.flip_vertically,
      -1,
      -1,
      true,
      0,
      true,
    )
  }
  Some(w.to_bytes())
}
