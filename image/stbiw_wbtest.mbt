// White-box tests for the pure MoonBit stb_image_write encoder.
// Every format is validated by decoding the result with the pure MoonBit
// decoder in this same package.

///|
/// Deterministic RGBA test pattern.
fn stbiw_test_pixels(w : Int, h : Int) -> FixedArray[Byte] {
  let px : FixedArray[Byte] = FixedArray::make(w * h * 4, (0 : Byte))
  for y = 0; y < h; y = y + 1 {
    for x = 0; x < w; x = x + 1 {
      let i = (y * w + x) * 4
      px[i] = ((x * 17 + y * 3) & 0xFF).to_byte()
      px[i + 1] = ((x * 5 + y * 29) & 0xFF).to_byte()
      px[i + 2] = ((x * 11 + y * 7) & 0xFF).to_byte()
      px[i + 3] = ((x * 3 + y * 13 + 40) & 0xFF).to_byte()
    }
  }
  px
}

///|
fn stbiw_some_or_abort(bytes : Bytes?, what : String) -> Bytes {
  match bytes {
    Some(b) => b
    None => abort("encoder returned None for " + what)
  }
}

///|
fn stbiw_decode8(bytes : Bytes, channels : Int) -> StbiImage8 {
  match stbi_load_from_memory(bytes, desired_channels=channels) {
    Some(img) => img
    None => abort("decoder rejected encoder output")
  }
}

///|
test "png encoder round-trips rgba exactly" {
  let w = 16
  let h = 9
  let px = stbiw_test_pixels(w, h)
  let png = stbiw_some_or_abort(
    stbi_write_png_to_memory(w, h, 4, Bytes::from_array(px[:])),
    "png",
  )
  assert_eq(png[0].to_int(), 137)
  assert_eq(png[1].to_int(), 80)
  assert_eq(png[2].to_int(), 78)
  assert_eq(png[3].to_int(), 71)
  let img = stbiw_decode8(png, 4)
  assert_eq(img.width, w)
  assert_eq(img.height, h)
  assert_eq(img.channels, 4)
  for i = 0; i < w * h * 4; i = i + 1 {
    assert_eq(img.data[i], px[i])
  }
}

///|
test "png encoder honours flip_vertically" {
  let w = 3
  let h = 4
  let px = stbiw_test_pixels(w, h)
  let opts : StbiwOptions = { ..StbiwOptions::default(), flip_vertically: true }
  let png = stbiw_some_or_abort(
    stbi_write_png_to_memory(w, h, 4, Bytes::from_array(px[:]), options=opts),
    "flipped png",
  )
  let img = stbiw_decode8(png, 4)
  for x = 0; x < w * 4; x = x + 1 {
    assert_eq(img.data[x], px[(h - 1) * w * 4 + x])
  }
}

///|
test "png encoder writes 3-channel images" {
  let w = 5
  let h = 5
  let rgba = stbiw_test_pixels(w, h)
  let rgb : FixedArray[Byte] = FixedArray::make(w * h * 3, (0 : Byte))
  for i = 0; i < w * h; i = i + 1 {
    rgb[i * 3] = rgba[i * 4]
    rgb[i * 3 + 1] = rgba[i * 4 + 1]
    rgb[i * 3 + 2] = rgba[i * 4 + 2]
  }
  let png = stbiw_some_or_abort(
    stbi_write_png_to_memory(w, h, 3, Bytes::from_array(rgb[:])),
    "rgb png",
  )
  let img = stbiw_decode8(png, 3)
  assert_eq(img.channels, 3)
  for i = 0; i < w * h * 3; i = i + 1 {
    assert_eq(img.data[i], rgb[i])
  }
}

///|
test "bmp encoder round-trips rgba and rgb" {
  let w = 7
  let h = 5
  let px = stbiw_test_pixels(w, h)
  let bmp = stbiw_some_or_abort(
    stbi_write_bmp_to_memory(w, h, 4, Bytes::from_array(px[:])),
    "bmp32",
  )
  let img = stbiw_decode8(bmp, 4)
  assert_eq(img.width, w)
  assert_eq(img.height, h)
  for i = 0; i < w * h * 4; i = i + 1 {
    assert_eq(img.data[i], px[i])
  }
  let rgb : FixedArray[Byte] = FixedArray::make(w * h * 3, (0 : Byte))
  for i = 0; i < w * h; i = i + 1 {
    rgb[i * 3] = px[i * 4]
    rgb[i * 3 + 1] = px[i * 4 + 1]
    rgb[i * 3 + 2] = px[i * 4 + 2]
  }
  let bmp24 = stbiw_some_or_abort(
    stbi_write_bmp_to_memory(w, h, 3, Bytes::from_array(rgb[:])),
    "bmp24",
  )
  let img24 = stbiw_decode8(bmp24, 4)
  assert_eq(img24.width, w)
  assert_eq(img24.height, h)
  for i = 0; i < w * h; i = i + 1 {
    assert_eq(img24.data[i * 4], rgb[i * 3])
    assert_eq(img24.data[i * 4 + 1], rgb[i * 3 + 1])
    assert_eq(img24.data[i * 4 + 2], rgb[i * 3 + 2])
  }
}

///|
test "tga encoder round-trips rle and non-rle" {
  let w = 20
  let h = 6
  let px = stbiw_test_pixels(w, h)
  let rle = stbiw_some_or_abort(
    stbi_write_tga_to_memory(w, h, 4, Bytes::from_array(px[:])),
    "tga rle",
  )
  let img = stbiw_decode8(rle, 4)
  assert_eq(img.width, w)
  assert_eq(img.height, h)
  for i = 0; i < w * h * 4; i = i + 1 {
    assert_eq(img.data[i], px[i])
  }
  let opts : StbiwOptions = { ..StbiwOptions::default(), tga_with_rle: false }
  let plain = stbiw_some_or_abort(
    stbi_write_tga_to_memory(w, h, 4, Bytes::from_array(px[:]), options=opts),
    "tga plain",
  )
  let img2 = stbiw_decode8(plain, 4)
  for i = 0; i < w * h * 4; i = i + 1 {
    assert_eq(img2.data[i], px[i])
  }
}

///|
test "jpg encoder round-trips within a lossy tolerance" {
  let w = 32
  let h = 32
  let px : FixedArray[Byte] = FixedArray::make(w * h * 4, (255 : Byte))
  for y = 0; y < h; y = y + 1 {
    for x = 0; x < w; x = x + 1 {
      let i = (y * w + x) * 4
      px[i] = (x * 8).to_byte()
      px[i + 1] = (y * 8).to_byte()
      px[i + 2] = (((x + y) * 4) & 0xFF).to_byte()
      px[i + 3] = (255 : Byte)
    }
  }
  let jpg = stbiw_some_or_abort(
    stbi_write_jpg_to_memory(w, h, 4, Bytes::from_array(px[:]), quality=95),
    "jpg",
  )
  assert_eq(jpg[0].to_int(), 0xFF)
  assert_eq(jpg[1].to_int(), 0xD8)
  assert_eq(jpg[jpg.length() - 2].to_int(), 0xFF)
  assert_eq(jpg[jpg.length() - 1].to_int(), 0xD9)
  let img = stbiw_decode8(jpg, 4)
  assert_eq(img.width, w)
  assert_eq(img.height, h)
  let mut total = 0
  for i = 0; i < w * h; i = i + 1 {
    for c = 0; c < 3; c = c + 1 {
      let d = (img.data[i * 4 + c].to_int() - px[i * 4 + c].to_int()).abs()
      total = total + d
    }
  }
  // Mean absolute error per channel must stay small for a quality-95 encode.
  assert_true(total / (w * h * 3) < 6)
  // Alpha is not part of baseline JPEG; the decoder yields opaque pixels.
  assert_eq(img.data[3].to_int(), 255)
}

///|
test "jpg encoder without subsampling round-trips within tolerance" {
  let w = 16
  let h = 16
  let px = stbiw_test_pixels(w, h)
  let jpg = stbiw_some_or_abort(
    stbi_write_jpg_to_memory(w, h, 4, Bytes::from_array(px[:]), quality=100),
    "jpg 4:4:4",
  )
  // Sampling factors 0x11 (no chroma subsampling) in the SOF0 segment.
  let mut saw_444 = false
  for i = 0; i + 1 < jpg.length(); i = i + 1 {
    if jpg[i].to_int() == 0xFF &&
      jpg[i + 1].to_int() == 0xC0 &&
      i + 13 < jpg.length() {
      if jpg[i + 11] == (0x11 : Byte) {
        saw_444 = true
      }
    }
  }
  assert_true(saw_444)
  let img = stbiw_decode8(jpg, 4)
  let mut total = 0
  for i = 0; i < w * h; i = i + 1 {
    for c = 0; c < 3; c = c + 1 {
      total = total + (img.data[i * 4 + c].to_int() - px[i * 4 + c].to_int()).abs()
    }
  }
  assert_true(total / (w * h * 3) < 6)
}

///|
test "single-channel encoders round-trip grayscale" {
  let w = 9
  let h = 5
  let gray : FixedArray[Byte] = FixedArray::make(w * h, (0 : Byte))
  for i = 0; i < w * h; i = i + 1 {
    gray[i] = ((i * 37) & 0xFF).to_byte()
  }
  let data = Bytes::from_array(gray[:])
  let png = stbiw_some_or_abort(stbi_write_png_to_memory(w, h, 1, data), "gray png")
  let png_img = stbiw_decode8(png, 1)
  assert_eq(png_img.channels, 1)
  for i = 0; i < w * h; i = i + 1 {
    assert_eq(png_img.data[i], gray[i])
  }
  let tga = stbiw_some_or_abort(stbi_write_tga_to_memory(w, h, 1, data), "gray tga")
  let tga_img = stbiw_decode8(tga, 1)
  for i = 0; i < w * h; i = i + 1 {
    assert_eq(tga_img.data[i], gray[i])
  }
  let bmp = stbiw_some_or_abort(stbi_write_bmp_to_memory(w, h, 1, data), "gray bmp")
  let bmp_img = stbiw_decode8(bmp, 3)
  for i = 0; i < w * h; i = i + 1 {
    assert_eq(bmp_img.data[i * 3], gray[i])
    assert_eq(bmp_img.data[i * 3 + 1], gray[i])
    assert_eq(bmp_img.data[i * 3 + 2], gray[i])
  }
}

///|
test "hdr encoder round-trips linear floats" {
  let px : FixedArray[Float] = [
    1.0, 0.5, 0.25, 1.0, 0.0, 2.0, 0.125, 1.0, 4.0, 1.0, 1.0, 1.0,
  ]
  let hdr = stbiw_some_or_abort(
    stbi_write_hdr_to_memory(3, 1, 4, px),
    "hdr",
  )
  let text = "x"
  let _ = text
  match stbi_loadf_from_memory(hdr, desired_channels=4) {
    Some(img) => {
      assert_eq(img.width, 3)
      assert_eq(img.height, 1)
      for i = 0; i < 3; i = i + 1 {
        for c = 0; c < 3; c = c + 1 {
          let want = px[i * 4 + c]
          let got = img.data[i * 4 + c]
          let denom : Float = if want.abs() > (1.0 : Float) { want.abs() } else { (1.0 : Float) }
          assert_true((got - want).abs() <= (0.02 : Float) * denom)
        }
      }
    }
    None => abort("decoder rejected hdr output")
  }
}

///|
test "encoder rejects invalid dimensions and channel counts" {
  let px = stbiw_test_pixels(2, 2)
  let data = Bytes::from_array(px[:])
  assert_true(stbi_write_png_to_memory(0, 2, 4, data) is None)
  assert_true(stbi_write_png_to_memory(2, 2, 5, data) is None)
  assert_true(stbi_write_bmp_to_memory(2, 0, 4, data) is None)
  assert_true(stbi_write_tga_to_memory(-1, 2, 4, data) is None)
  assert_true(stbi_write_jpg_to_memory(2, 2, 0, data) is None)
  // A short buffer for the declared stride must be rejected too.
  assert_true(stbi_write_png_to_memory(4, 4, 4, data) is None)
}

///|
test "save_image writes png/bmp/tga/jpg through the pure encoder" {
  let w = 6
  let h = 4
  let px = stbiw_test_pixels(w, h)
  let img = Image::rgba8(w, h, Bytes::from_array(px[:]))
  let formats : Array[(EncodeFormat, String)] = [
    (EncodeFormat::Png, "/tmp/tycho_image_encode.png"),
    (EncodeFormat::Bmp, "/tmp/tycho_image_encode.bmp"),
    (EncodeFormat::Tga, "/tmp/tycho_image_encode.tga"),
    (EncodeFormat::Jpg, "/tmp/tycho_image_encode.jpg"),
  ]
  for i = 0; i < formats.length(); i = i + 1 {
    let (format, path) = formats[i]
    save_image(path, img, format)
    let bytes = read_file_bytes(path)
    assert_true(bytes.length() > 0)
    let back = load_rgba(path)
    assert_eq(back.width, w)
    assert_eq(back.height, h)
  }
}

///|
test "save_hdr_image writes a decodable radiance file" {
  let px : FixedArray[Float] = [0.25, 0.5, 0.75, 1.0, 1.0, 1.0, 1.0, 1.0]
  let hdr = HdrImage::{ width: 2, height: 1, pixels: px }
  let path = "/tmp/tycho_image_encode_roundtrip.hdr"
  save_hdr_image(path, hdr)
  let back = load_hdr(path)
  assert_eq(back.width, 2)
  assert_eq(back.height, 1)
  assert_true((back.pixels[0] - (0.25 : Float)).abs() < (0.01 : Float))
  assert_true((back.pixels[1] - (0.5 : Float)).abs() < (0.01 : Float))
  assert_true((back.pixels[2] - (0.75 : Float)).abs() < (0.01 : Float))
}
