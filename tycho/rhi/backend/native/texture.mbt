// Native backend — texture and sampler dispatch skeleton.
//
// Holds `NativeTexture` / `NativeSampler`, both tables, the peek views and the
// ABI entries. The Vulkan implementations are in `vk_texture.mbt` (formats,
// image and view creation, uploads, mips, readback) and `vk_sampler.mbt`; the
// WebGPU ones in `wgpu_texture.mbt` and `wgpu_sampler.mbt`.
fn store_texture(state : VkTextureState) -> UInt64 {
  g_textures.val.push(Some(NativeTexture::Vk(state)))
  g_textures.val.length().to_uint64()
}

fn store_wgpu_texture(state : WgpuTextureState) -> UInt64 {
  g_textures.val.push(Some(NativeTexture::Wgpu(state)))
  g_textures.val.length().to_uint64()
}

fn peek_native_texture(id : UInt64) -> NativeTexture? {
  let index = id.to_int() - 1
  if index < 0 || index >= g_textures.val.length() {
    None
  } else {
    g_textures.val[index]
  }
}

fn peek_vk_texture(id : UInt64) -> VkTextureState? {
  match peek_native_texture(id) {
    Some(Vk(state)) => Some(state)
    Some(Wgpu(_)) => {
      set_error(
        "texture \{id} belongs to a webgpu device: this entry point is Vulkan-only so far",
      )
      None
    }
    None => None
  }
}

fn store_sampler(state : VkSamplerState) -> UInt64 {
  g_samplers.val.push(Some(NativeSampler::Vk(state)))
  g_samplers.val.length().to_uint64()
}

fn store_wgpu_sampler(state : WgpuSamplerState) -> UInt64 {
  g_samplers.val.push(Some(NativeSampler::Wgpu(state)))
  g_samplers.val.length().to_uint64()
}

fn peek_native_sampler(id : UInt64) -> NativeSampler? {
  let index = id.to_int() - 1
  if index < 0 || index >= g_samplers.val.length() {
    None
  } else {
    g_samplers.val[index]
  }
}

fn peek_vk_sampler(id : UInt64) -> VkSamplerState? {
  match peek_native_sampler(id) {
    Some(Vk(state)) => Some(state)
    Some(Wgpu(_)) => {
      set_error(
        "sampler \{id} belongs to a webgpu device: this entry point is Vulkan-only so far",
      )
      None
    }
    None => None
  }
}

// ---------------------------------------------------------------- ABI

pub fn backend_device_create_texture(
  dev : UInt64,
  width : Int32,
  height : Int32,
  pixels : Bytes,
) -> UInt64 {
  backend_device_create_texture_format(
    dev,
    width,
    height,
    @types.TextureFormat::RGBA8,
    pixels,
  )
}

pub fn backend_device_create_texture_format(
  dev : UInt64,
  width : Int32,
  height : Int32,
  format : @types.TextureFormat,
  pixels : Bytes,
) -> UInt64 {
  let desc = @types.TextureDesc::new(
    width,
    height,
    format,
    usage=@types.TextureUsage::sampled()
      .combine(@types.TextureUsage::copy_src())
      .combine(@types.TextureUsage::copy_dst()),
  )
  backend_device_create_texture_desc(dev, desc, pixels)
}

pub fn backend_device_create_texture_desc(
  dev : UInt64,
  desc : @types.TextureDesc,
  data : Bytes,
) -> UInt64 {
  match peek_native(dev) {
    Some(Vulkan(d)) => create_texture_from_desc(d, desc, data)
    Some(Wgpu(state)) => create_wgpu_texture(state, desc, data)
    None => {
      set_error("create_texture_desc: unknown device id")
      (0 : UInt64)
    }
  }
}

pub fn backend_device_create_texture_array(
  dev : UInt64,
  width : Int32,
  height : Int32,
  layers : Int32,
  format : @types.TextureFormat,
  pixels : Bytes,
) -> UInt64 {
  match peek_vulkan(dev) {
    Some(d) => {
      let desc = @types.TextureDesc::new(
        width,
        height,
        format,
        usage=@types.TextureUsage::sampled()
          .combine(@types.TextureUsage::copy_src())
          .combine(@types.TextureUsage::copy_dst()),
        dimension=@types.TextureDimension::D2Array(layers.to_int()),
      )
      create_texture_from_desc(d, desc, pixels)
    }
    None => {
      set_error("create_texture_array: unknown device id")
      (0 : UInt64)
    }
  }
}

///|
// A cube with a full mip chain: `levels[mip][face]`, which is the shape
// `tycho_3d` produces when it filters the environment map on the GPU (one pass
// per mip, six viewports per pass).
pub fn backend_device_create_cubemap_mipmapped(
  dev : UInt64,
  size : Int32,
  format : @types.TextureFormat,
  levels : Array[Array[Bytes]],
) -> UInt64 {
  match peek_vulkan(dev) {
    Some(d) => {
      let mips = if levels.length() < 1 { 1 } else { levels.length() }
      let desc = @types.TextureDesc::new(
        size,
        size,
        format,
        usage=@types.TextureUsage::sampled()
          .combine(@types.TextureUsage::copy_src())
          .combine(@types.TextureUsage::copy_dst()),
        dimension=@types.TextureDimension::Cube,
        mip_levels=mips,
      )
      let tex = create_texture_from_desc(d, desc, b"")
      if tex == (0 : UInt64) {
        return 0
      }
      let mut m = 0
      while m < mips {
        let divisor = 1 << m
        let dim = if size / divisor < 1 { 1 } else { size / divisor }
        let faces = levels[m]
        let mut f = 0
        while f < 6 && f < faces.length() {
          let rc = backend_texture_upload_subregion(tex, 0, 0, dim, dim, faces[f], f, m)
          if rc != (0 : Int32) {
            set_error(
              "create_cubemap_mipmapped: uploading mip \{m} face \{f} failed with rc \{rc}",
            )
            return 0
          }
          f = f + 1
        }
        m = m + 1
      }
      tex
    }
    None => {
      set_error("create_cubemap_mipmapped: unknown device id")
      (0 : UInt64)
    }
  }
}

///|
// Six square faces, one upload each.
//
// The image itself is created through `create_texture_from_desc`, which already
// maps `TextureDimension::Cube` to 6 layers, a CUBE view and the
// CUBE_COMPATIBLE flag -- so the only cube-specific work here is walking the
// faces. This used to be a stub that returned 0 without recording anything,
// which surfaced as a bare `RhiError:` the first time `tycho_3d` built its
// environment map.
pub fn backend_device_create_cubemap(
  dev : UInt64,
  size : Int32,
  format : @types.TextureFormat,
  faces : Array[Bytes],
) -> UInt64 {
  match peek_vulkan(dev) {
    Some(d) => {
      let desc = @types.TextureDesc::new(
        size,
        size,
        format,
        usage=@types.TextureUsage::sampled()
          .combine(@types.TextureUsage::copy_src())
          .combine(@types.TextureUsage::copy_dst()),
        dimension=@types.TextureDimension::Cube,
        mip_levels=1,
      )
      let tex = create_texture_from_desc(d, desc, b"")
      if tex == (0 : UInt64) {
        return 0
      }
      let mut i = 0
      while i < 6 && i < faces.length() {
        let rc = backend_texture_upload_subregion(tex, 0, 0, size, size, faces[i], i, 0)
        if rc != (0 : Int32) {
          // The rc is the only thing that says *what* went wrong, and returning
          // 0 without it surfaces as a bare `RhiError:` at the call site.
          set_error("create_cubemap: uploading face \{i} failed with rc \{rc}")
          return 0
        }
        i = i + 1
      }
      tex
    }
    None => {
      set_error("create_cubemap: unknown device id")
      (0 : UInt64)
    }
  }
}

pub fn backend_device_create_texture_mipmapped(
  dev : UInt64,
  width : Int32,
  height : Int32,
  format : @types.TextureFormat,
  pixels : Bytes,
) -> UInt64 {
  match peek_vulkan(dev) {
    Some(d) => create_texture_mipmapped(d, width, height, format, pixels)
    None => {
      set_error("create_texture_mipmapped: unknown device id")
      (0 : UInt64)
    }
  }
}

pub fn backend_texture_upload_subregion(
  id : UInt64,
  x : Int32,
  y : Int32,
  width : Int32,
  height : Int32,
  pixels : Bytes,
  layer : Int32,
  mip_level : Int32,
) -> Int32 {
  match peek_vk_texture(id) {
    None => {
      set_error("texture upload: unknown texture id")
      (-1 : Int32)
    }
    Some(t) => {
      if x < 0 || y < 0 || width <= 0 || height <= 0 {
        set_error("subregion offset/size invalid")
        return (-1 : Int32)
      }
      if layer < 0 || layer >= t.layers || mip_level < 0 || mip_level >= t.mip_levels {
        set_error("subregion layer or mip_level out of range")
        return (-1 : Int32)
      }
      if is_depth_format(t.format) {
        set_error("cannot upload pixels to a depth texture")
        return (-1 : Int32)
      }
      if upload_region(t, x, y, width, height, pixels, layer, mip_level) {
        0
      } else {
        (-1 : Int32)
      }
    }
  }
}

pub fn backend_texture_readback(id : UInt64, out : FixedArray[FixedArray[Byte]]) -> Int32 {
  backend_texture_readback_mip(id, 0, out)
}

pub fn backend_texture_readback_mip(
  id : UInt64,
  level : Int32,
  out : FixedArray[FixedArray[Byte]],
) -> Int32 {
  match peek_native_texture(id) {
    Some(Wgpu(t)) => {
      // Only level 0 exists on the WebGPU path; anything else is a caller bug.
      if level != (0 : Int32) {
        set_error("the WebGPU backend has no mip levels to read back")
        return (-1 : Int32)
      }
      let bytes = readback_wgpu_texture(t)
      if bytes.length() == 0 {
        return (-1 : Int32)
      }
      if out.length() > 0 {
        out[0] = bytes
      }
      (0 : Int32)
    }
    None => {
      set_error("texture readback: unknown texture id")
      (-1 : Int32)
    }
    Some(Vk(t)) =>
      match readback_mip(t, level) {
        Some(bytes) => {
          if out.length() > 0 {
            out[0] = FixedArray::makei(bytes.length(), fn(i) { bytes[i] })
          }
          (0 : Int32)
        }
        None => (-1 : Int32)
      }
  }
}

pub fn backend_texture_width(id : UInt64) -> Int32 {
  match peek_native_texture(id) {
    Some(Vk(t)) => t.width
    Some(Wgpu(t)) => t.width
    None => (0 : Int32)
  }
}

pub fn backend_texture_height(id : UInt64) -> Int32 {
  match peek_native_texture(id) {
    Some(Vk(t)) => t.height
    Some(Wgpu(t)) => t.height
    None => (0 : Int32)
  }
}

pub fn backend_texture_layers(id : UInt64) -> Int32 {
  match peek_vk_texture(id) {
    Some(t) => t.layers
    None => (0 : Int32)
  }
}

pub fn backend_texture_mip_levels(id : UInt64) -> Int32 {
  match peek_vk_texture(id) {
    Some(t) => t.mip_levels
    None => (0 : Int32)
  }
}

pub fn backend_texture_format(id : UInt64) -> @types.TextureFormat {
  match peek_native_texture(id) {
    Some(Vk(t)) => t.format
    Some(Wgpu(t)) => t.format
    None => @types.TextureFormat::RGBA8
  }
}

pub fn backend_texture_destroy(id : UInt64) -> Unit {
  match peek_native_texture(id) {
    Some(Wgpu(t)) => {
      destroy_wgpu_texture(t)
      g_textures.val[id.to_int() - 1] = None
      return
    }
    _ => ()
  }
  match peek_vk_texture(id) {
    None => set_error("texture destroy: unknown texture id")
    Some(t) => {
      let na = @vk.VkAllocationCallbacks::null()
      match t.sample_view {
        Some(v) => (t.d.dfn.vkDestroyImageView)(t.d.dev, v, na)
        None => ()
      }
      (t.d.dfn.vkDestroyImageView)(t.d.dev, t.view, na)
      (t.d.dfn.vkDestroyImage)(t.d.dev, t.image, na)
      t.d.alloc.free(t.alloc)
      g_textures.val[id.to_int() - 1] = None
    }
  }
}

pub fn backend_device_create_sampler(dev : UInt64) -> UInt64 {
  backend_device_create_sampler_desc(dev, @types.SamplerDesc::new())
}

pub fn backend_device_create_sampler_desc(
  dev : UInt64,
  desc : @types.SamplerDesc,
) -> UInt64 {
  match peek_native(dev) {
    Some(Vulkan(d)) => create_sampler(d, desc)
    Some(Wgpu(state)) => create_wgpu_sampler(state, desc)
    None => {
      set_error("create_sampler_desc: unknown device id")
      (0 : UInt64)
    }
  }
}

pub fn backend_sampler_destroy(id : UInt64) -> Unit {
  match peek_native_sampler(id) {
    Some(Wgpu(s)) => {
      destroy_wgpu_sampler(s)
      g_samplers.val[id.to_int() - 1] = None
      return
    }
    _ => ()
  }
  match peek_vk_sampler(id) {
    None => set_error("sampler destroy: unknown sampler id")
    Some(s) => {
      (s.d.dfn.vkDestroySampler)(
        s.d.dev,
        s.sampler,
        @vk.VkAllocationCallbacks::null(),
      )
      g_samplers.val[id.to_int() - 1] = None
    }
  }
}
