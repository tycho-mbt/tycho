# `laplaceliu/tycho_image`

Typed image IO with a pure MoonBit `stb_image` v2.34 decoder and a pure MoonBit
`stb_image_write` v1.19 encoder for the Tycho stack.

## What it provides

- **Pure MoonBit `stb_image` v2.34 decoder** (no C FFI for decoding):
  - Formats: **PNG** (1/2/4/8/16-bit, all color types, PLTE, tRNS, all 5 filters, Adam7 interlacing, iPhone CgBI), **JPEG** (baseline & progressive, 1/3/4 components, YCbCr, Adobe RGB, CMYK, YCCK, restart markers, arbitrary integer subsampling), **BMP** (1/4/8/16/24/32-bit, OS/2 & Windows v1/v3/v4/v5 headers, `BI_RGB` & `BI_BITFIELDS`), **TGA** (uncompressed & RLE, grayscale/truecolor/color-mapped, 8/15/16/24/32-bit), **GIF** (87a/89a, LZW, transparency, interlacing, single-frame & multi-frame animation with disposal modes), **PSD** (8/16-bit raw & 8-bit PackBits RLE), **HDR** (Radiance RGBE raw & RLE), **PNM** (P2/P3 ASCII and P5/P6 binary PGM/PPM, 8/16-bit), plus **zlib/DEFLATE**.
  - `stbi_*` entry points: `stbi_load_from_memory`, `stbi_load_16_from_memory`, `stbi_loadf_from_memory`, `stbi_load_gif_from_memory`, `stbi_info_from_memory`, `stbi_is_16_bit_from_memory`, `stbi_is_hdr_from_memory`, `stbi_zlib_decode`, `stbi_zlib_decode_noheader`.
  - Behavior is locked down against upstream C `stb_image.h` v2.34 via binary golden data (`testdata/golden.bin`).
- **Pure MoonBit `stb_image_write` v1.19 encoder** (no C FFI for encoding):
  - Formats: **PNG** (adaptive or forced filter, zlib/DEFLATE with LZ77 matching), **BMP** (24-bit, and 32-bit `BI_BITFIELDS` V4 for RGBA), **TGA** (uncompressed & RLE, grayscale/truecolor), **JPEG** (baseline, standard quant/Huffman tables, 4:2:0 above quality 90 and 4:4:4 above that), **HDR** (Radiance RGBE with scanline RLE).
  - `stbi_write_*_to_memory` entry points for every format, plus `stbi_zlib_compress`.
  - `StbiwOptions` replaces the upstream global flags: `flip_vertically`, `tga_with_rle`, `png_compression_level`, `force_png_filter`, `jpg_quality`.
- **High-level Tycho image API**:
  - `Image { width, height, format, data : Bytes }` with `ImageFormat` (`RGBA8` / `RGBA8Srgb` / `R32Float`) — row-major, tightly packed pixels.
  - `HdrImage { width, height, pixels : FixedArray[Float] }` for linear Radiance `.hdr` content.
  - `ImageError` (`DecodeFailed` / `IoFailed` / `EncodeFailed`).
  - Decoding: `decode_rgba(bytes)`, `load_rgba(path)`, `load_image(path)`, `decode_hdr(bytes)`, `load_hdr(path)`.
  - Encoding: `image.encode(EncodeFormat::Png|Bmp|Tga|Jpg)`, `hdr.encode()`, and the writers `save_image(path, image, format)`, `save_hdr_image(path, image)`, `save_png(path, image, bgra?)`, `save_png_rgba(path, w, h, data)`.
  - File access: `read_file_bytes(path)` and `read_file_bytes_checked(path) raise ImageError`.

## Example

```moonbit
let img = @image.load_rgba("assets/logo.png")
let tex = dev.create_texture_format(img.width, img.height, @tycho.TextureFormat::RGBA8, img.data)
```
