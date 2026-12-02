// Native Apple Metal L0 C99 runtime bridge for laplaceliu/tycho_metal.
// Pure C99 using dlopen + libobjc.A.dylib (objc_msgSend) — zero Objective-C
// compiler flags and zero `-framework Metal` / `-framework QuartzCore` linker
// flags required. Compiles cleanly as no-op stubs on non-Apple platforms.

#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include "moonbit.h"

static char g_mtl_last_error[1024] = {0};

static void mtl_set_error(const char *msg) {
  if (!msg) {
    g_mtl_last_error[0] = '\0';
    return;
  }
  size_t n = strlen(msg);
  if (n >= sizeof(g_mtl_last_error)) n = sizeof(g_mtl_last_error) - 1;
  memcpy(g_mtl_last_error, msg, n);
  g_mtl_last_error[n] = '\0';
}

MOONBIT_FFI_EXPORT int32_t tycho_mtl_last_error_len(void) {
  return (int32_t)strlen(g_mtl_last_error);
}

MOONBIT_FFI_EXPORT void tycho_mtl_last_error_copy(uint8_t *dst, int32_t cap) {
  int32_t n = (int32_t)strlen(g_mtl_last_error);
  if (n > cap) n = cap;
  if (n > 0) memcpy(dst, g_mtl_last_error, (size_t)n);
}

#if defined(__APPLE__)

#include <dlfcn.h>
#include <time.h>

// ---- Metal ABI constants (macOS / iOS SDK) ----

enum {
  TYCHO_MTL_PF_INVALID = 0,
  TYCHO_MTL_PF_R8_UNORM = 10,
  TYCHO_MTL_PF_RG16_FLOAT = 65,
  TYCHO_MTL_PF_RGBA8_UNORM = 70,
  TYCHO_MTL_PF_RGBA8_SRGB = 71,
  TYCHO_MTL_PF_BGRA8_UNORM = 80,
  TYCHO_MTL_PF_BGRA8_SRGB = 81,
  TYCHO_MTL_PF_RGBA16_FLOAT = 115,
  TYCHO_MTL_PF_RGBA32_FLOAT = 125,
  TYCHO_MTL_PF_DEPTH32_FLOAT = 252,
  TYCHO_MTL_PF_DEPTH24_STENCIL8 = 255,
  TYCHO_MTL_PF_DEPTH32_STENCIL8 = 260,
};

enum {
  TYCHO_MTL_STORAGE_SHARED = 0,
  TYCHO_MTL_STORAGE_MANAGED = 1,
  TYCHO_MTL_STORAGE_PRIVATE = 2,
};

enum {
  TYCHO_MTL_RES_STORAGE_SHARED = 0 << 4,
  TYCHO_MTL_RES_STORAGE_MANAGED = 1 << 4,
  TYCHO_MTL_RES_STORAGE_PRIVATE = 2 << 4,
};

enum {
  TYCHO_MTL_TEX_TYPE_2D = 2,
  TYCHO_MTL_TEX_TYPE_2D_ARRAY = 3,
  TYCHO_MTL_TEX_TYPE_2D_MS = 4,
  TYCHO_MTL_TEX_TYPE_CUBE = 5,
};

enum {
  TYCHO_MTL_TEX_USAGE_SHADER_READ = 1,
  TYCHO_MTL_TEX_USAGE_SHADER_WRITE = 2,
  TYCHO_MTL_TEX_USAGE_RENDER_TARGET = 4,
  TYCHO_MTL_TEX_USAGE_PIXEL_FORMAT_VIEW = 16,
};

enum {
  TYCHO_MTL_DATA_TYPE_TEXTURE = 58,
  TYCHO_MTL_DATA_TYPE_SAMPLER = 59,
};

enum {
  TYCHO_MTL_VERTEX_BUFFER_BASE = 22,
  TYCHO_MTL_BINDLESS_BUFFER_IDX = 21,
  TYCHO_MTL_PUSH_BUFFER_IDX = 30,
  TYCHO_MTL_BINDLESS_MAX = 1024,
  TYCHO_MTL_MAX_BLIT_CACHE = 32,
};

typedef struct { double width, height; } TychoCGSize;
typedef struct { double red, green, blue, alpha; } TychoMTLClearColor;
typedef struct { double originX, originY, width, height, znear, zfar; } TychoMTLViewport;
typedef struct { unsigned long x, y, width, height; } TychoMTLScissorRect;
typedef struct { unsigned long x, y, z; } TychoMTLOrigin;
typedef struct { unsigned long width, height, depth; } TychoMTLSize;
typedef struct { TychoMTLOrigin origin; TychoMTLSize size; } TychoMTLRegion;

static struct {
  int initialized;
  int ok;
  void *objc;
  void *foundation;
  void *metal;
  void *quartz;
  void *(*objc_getClass)(const char *);
  void *(*sel_registerName)(const char *);
  void *msgSend;
  void *msgSend_fpret;
  void *msgSend_stret;
  void *(*MTLCreateSystemDefaultDevice)(void);
} M;

static int mtl_load_runtime(void) {
  if (M.initialized) return M.ok;
  M.initialized = 1;
  M.objc = dlopen("/usr/lib/libobjc.A.dylib", RTLD_NOW | RTLD_LOCAL);
  M.foundation = dlopen("/System/Library/Frameworks/Foundation.framework/Foundation", RTLD_NOW | RTLD_LOCAL);
  M.metal = dlopen("/System/Library/Frameworks/Metal.framework/Metal", RTLD_NOW | RTLD_LOCAL);
  M.quartz = dlopen("/System/Library/Frameworks/QuartzCore.framework/QuartzCore", RTLD_NOW | RTLD_LOCAL);
  if (!M.objc || !M.foundation || !M.metal || !M.quartz) {
    mtl_set_error("failed to dlopen Metal/Foundation/QuartzCore/libobjc");
    return 0;
  }
  *(void **)&M.objc_getClass = dlsym(M.objc, "objc_getClass");
  *(void **)&M.sel_registerName = dlsym(M.objc, "sel_registerName");
  M.msgSend = dlsym(M.objc, "objc_msgSend");
#if defined(__x86_64__)
  M.msgSend_fpret = dlsym(M.objc, "objc_msgSend_fpret");
  M.msgSend_stret = dlsym(M.objc, "objc_msgSend_stret");
#endif
  *(void **)&M.MTLCreateSystemDefaultDevice = dlsym(M.metal, "MTLCreateSystemDefaultDevice");
  if (!M.objc_getClass || !M.sel_registerName || !M.msgSend || !M.MTLCreateSystemDefaultDevice) {
    mtl_set_error("missing Metal or libobjc symbols");
    return 0;
  }
  M.ok = 1;
  return 1;
}

static void *mcls(const char *name) { return M.objc_getClass(name); }
static void *msel(const char *name) { return M.sel_registerName(name); }

static void *m_call0(void *obj, const char *s) {
  typedef void *(*F)(void *, void *);
  return ((F)M.msgSend)(obj, msel(s));
}
static void m_call0_void(void *obj, const char *s) {
  typedef void (*F)(void *, void *);
  ((F)M.msgSend)(obj, msel(s));
}
static unsigned long m_call0_ulong(void *obj, const char *s) {
  typedef unsigned long (*F)(void *, void *);
  return ((F)M.msgSend)(obj, msel(s));
}
static int m_call0_bool(void *obj, const char *s) {
  typedef signed char (*F)(void *, void *);
  return (int)((F)M.msgSend)(obj, msel(s));
}
static double m_call0_double(void *obj, const char *s) {
#if defined(__x86_64__)
  typedef double (*F)(void *, void *);
  return ((F)M.msgSend_fpret)(obj, msel(s));
#else
  typedef double (*F)(void *, void *);
  return ((F)M.msgSend)(obj, msel(s));
#endif
}
static void *m_call1_ptr(void *obj, const char *s, void *a) {
  typedef void *(*F)(void *, void *, void *);
  return ((F)M.msgSend)(obj, msel(s), a);
}
static void m_call1_ptr_void(void *obj, const char *s, void *a) {
  typedef void (*F)(void *, void *, void *);
  ((F)M.msgSend)(obj, msel(s), a);
}
static void *m_call1_ulong(void *obj, const char *s, unsigned long a) {
  typedef void *(*F)(void *, void *, unsigned long);
  return ((F)M.msgSend)(obj, msel(s), a);
}
static void m_call1_ulong_void(void *obj, const char *s, unsigned long a) {
  typedef void (*F)(void *, void *, unsigned long);
  ((F)M.msgSend)(obj, msel(s), a);
}
static void m_call1_uint_void(void *obj, const char *s, uint32_t a) {
  typedef void (*F)(void *, void *, uint32_t);
  ((F)M.msgSend)(obj, msel(s), a);
}
static void m_call1_bool_void(void *obj, const char *s, int a) {
  typedef void (*F)(void *, void *, signed char);
  ((F)M.msgSend)(obj, msel(s), (signed char)(a ? 1 : 0));
}
static int m_call1_ulong_bool(void *obj, const char *s, unsigned long a) {
  typedef signed char (*F)(void *, void *, unsigned long);
  return (int)((F)M.msgSend)(obj, msel(s), a);
}
static void m_call1_float_void(void *obj, const char *s, float a) {
  typedef void (*F)(void *, void *, float);
  ((F)M.msgSend)(obj, msel(s), a);
}
static void m_call1_double_void(void *obj, const char *s, double a) {
  typedef void (*F)(void *, void *, double);
  ((F)M.msgSend)(obj, msel(s), a);
}
static void m_call2_ptr_ulong_void(void *obj, const char *s, void *a, unsigned long b) {
  typedef void (*F)(void *, void *, void *, unsigned long);
  ((F)M.msgSend)(obj, msel(s), a, b);
}
static void m_call3_ptr_ulong_ulong_void(void *obj, const char *s, void *a, unsigned long b, unsigned long c) {
  typedef void (*F)(void *, void *, void *, unsigned long, unsigned long);
  ((F)M.msgSend)(obj, msel(s), a, b, c);
}

static void *m_retain(void *obj) {
  if (!obj) return NULL;
  return m_call0(obj, "retain");
}
static void m_release(void *obj) {
  if (obj) m_call0_void(obj, "release");
}
static void *m_pool_push(void) {
  void *c = mcls("NSAutoreleasePool");
  return c ? m_call0(c, "new") : NULL;
}
static void m_pool_pop(void *pool) {
  if (pool) m_call0_void(pool, "drain");
}

static void *m_nsstring(const char *s) {
  void *c = mcls("NSString");
  if (!c || !s) return NULL;
  return m_call1_ptr(c, "stringWithUTF8String:", (void *)s);
}

static const char *m_nsstring_utf8(void *ns) {
  if (!ns) return "";
  const char *p = (const char *)m_call0(ns, "UTF8String");
  return p ? p : "";
}

static const char *m_nserror_desc(void *err) {
  if (!err) return "unknown Metal error";
  void *desc = m_call0(err, "localizedDescription");
  return m_nsstring_utf8(desc);
}

// ---- Format helpers ----

static unsigned long mtl_pixel_format(int32_t fmt_code, int d24s8_ok) {
  switch (fmt_code) {
    case 0: return TYCHO_MTL_PF_RGBA8_UNORM;
    case 1: return TYCHO_MTL_PF_BGRA8_UNORM;
    case 2: return TYCHO_MTL_PF_RGBA8_SRGB;
    case 3: return TYCHO_MTL_PF_BGRA8_SRGB;
    case 4: return TYCHO_MTL_PF_RGBA16_FLOAT;
    case 5: return TYCHO_MTL_PF_RG16_FLOAT;
    case 6: return TYCHO_MTL_PF_R8_UNORM;
    case 7: return TYCHO_MTL_PF_RGBA32_FLOAT;
    case 8: return TYCHO_MTL_PF_DEPTH32_FLOAT;
    case 9: return d24s8_ok ? TYCHO_MTL_PF_DEPTH24_STENCIL8 : TYCHO_MTL_PF_DEPTH32_STENCIL8;
    default: return TYCHO_MTL_PF_RGBA8_UNORM;
  }
}

static int32_t mtl_format_bpp(int32_t fmt_code) {
  switch (fmt_code) {
    case 6: return 1;
    case 4: return 8;
    case 7: return 16;
    default: return 4;
  }
}

static int mtl_is_depth_code(int32_t fmt_code) {
  return fmt_code == 8 || fmt_code == 9;
}

static int mtl_is_srgb_code(int32_t fmt_code) {
  return fmt_code == 2 || fmt_code == 3;
}

static unsigned long mtl_blend_factor(int32_t f) {
  switch (f) {
    case 0: return 0; // Zero
    case 1: return 1; // One
    case 2: return 2; // SrcColor
    case 3: return 3; // OneMinusSrcColor
    case 4: return 6; // DstColor
    case 5: return 7; // OneMinusDstColor
    case 6: return 4; // SrcAlpha
    case 7: return 5; // OneMinusSrcAlpha
    case 8: return 8; // DstAlpha
    case 9: return 9; // OneMinusDstAlpha
    default: return 1;
  }
}

static unsigned long mtl_vertex_format(int32_t f) {
  switch (f) {
    case 0: return 28; // Float
    case 1: return 29; // Float2
    case 2: return 30; // Float3
    case 3: return 31; // Float4
    case 4: return 36; // Uint
    case 5: return 37; // Uint2
    case 6: return 39; // Uint4
    case 7: return 32; // Sint
    case 8: return 33; // Sint2
    case 9: return 35; // Sint4
    case 10: return 9;  // UChar4Normalized (Unorm8x4)
    case 11: return 12; // Char4Normalized (Snorm8x4)
    case 12: return 25; // Half2 (Float16x2)
    case 13: return 27; // Half4 (Float16x4)
    case 14: return 15; // UShort4 (Uint16x4)
    default: return 31;
  }
}

static unsigned long mtl_primitive_type(int32_t topo) {
  switch (topo) {
    case 0: return 3; // TriangleList -> MTLPrimitiveTypeTriangle
    case 1: return 4; // TriangleStrip -> MTLPrimitiveTypeTriangleStrip
    case 2: return 1; // LineList -> MTLPrimitiveTypeLine
    case 3: return 2; // LineStrip -> MTLPrimitiveTypeLineStrip
    case 4: return 0; // PointList -> MTLPrimitiveTypePoint
    default: return 3;
  }
}

static unsigned long mtl_address_mode(int32_t m) {
  switch (m) {
    case 0: return 2; // Repeat -> MTLSamplerAddressModeRepeat
    case 1: return 3; // MirroredRepeat -> MTLSamplerAddressModeMirrorRepeat
    case 2: return 0; // ClampToEdge -> MTLSamplerAddressModeClampToEdge
    case 3: return 5; // ClampToBorder -> MTLSamplerAddressModeClampToBorderColor
    default: return 0;
  }
}

// ---- Core structs ----

typedef struct TychoBlitCacheEntry {
  unsigned long pixel_format;
  void *pso;
} TychoBlitCacheEntry;

typedef struct TychoMtlDevice {
  void *dev;
  void *queue;
  char name[256];
  int32_t is_discrete;
  int32_t arg_buf_tier;
  int32_t d24s8_supported;
  int32_t max_samples;
  int32_t supports_raytracing;
  int32_t supports_mesh;
  int32_t supports_border_color;
  int32_t counter_mask;
  int32_t validation;
  int32_t validation_errors;
  uint64_t allocated_bytes;
  int32_t active_allocs;
  // Built-in blit shader & pipeline cache
  void *blit_vs;
  void *blit_fs;
  void *blit_smp_nearest;
  void *blit_smp_linear;
  TychoBlitCacheEntry blit_cache[TYCHO_MTL_MAX_BLIT_CACHE];
  int blit_cache_count;
} TychoMtlDevice;

typedef struct TychoMtlBuffer {
  TychoMtlDevice *dev;
  void *buf;
  int32_t size;
  int32_t is_private;
} TychoMtlBuffer;

typedef struct TychoMtlTexture {
  TychoMtlDevice *dev;
  void *tex;
  int32_t width;
  int32_t height;
  int32_t format_code;
  unsigned long pixel_format;
  int32_t mip_levels;
  int32_t layers;
  int32_t samples;
  int32_t is_depth;
  int32_t is_cube;
  int32_t owns_tex;
} TychoMtlTexture;

typedef struct TychoMtlSampler {
  void *smp;
} TychoMtlSampler;

typedef struct TychoMtlRenderPipeline {
  void *pso;
  void *dss; // MTLDepthStencilState (optional)
  unsigned long primitive_type;
  unsigned long cull_mode;
  unsigned long front_winding;
  int32_t depth_bias_enable;
  float depth_bias_const;
  float depth_bias_slope;
  int32_t has_stencil_ref;
  uint32_t stencil_ref;
} TychoMtlRenderPipeline;

typedef struct TychoMtlComputePipeline {
  void *pso;
  uint32_t local_x;
  uint32_t local_y;
  uint32_t local_z;
} TychoMtlComputePipeline;

typedef struct TychoMtlBindlessHeap {
  TychoMtlDevice *dev;
  void *arg_encoder;
  void *arg_buf;
  int32_t capacity;
  void **textures; // retained MTLTexture* per slot (NULL if free)
  void **samplers; // retained MTLSamplerState* per slot (NULL if free)
  uint8_t *occupied;
} TychoMtlBindlessHeap;

typedef struct TychoMtlSwapchain {
  TychoMtlDevice *dev;
  void *layer; // CAMetalLayer* (unowned)
  TychoMtlTexture *depth;
  TychoMtlTexture *fallback_color;
  int32_t width;
  int32_t height;
  int32_t has_depth;
  int32_t depth_format;
  int32_t enable_readback;
  void *readback_buf;
  int32_t readback_bytes;
  // Current frame drawable
  void *cur_drawable;
  TychoMtlTexture cur_tex_wrap;
} TychoMtlSwapchain;

typedef struct TychoMtlTimestampPool {
  int32_t count;
  double *ns; // resolved timestamps in nanoseconds
} TychoMtlTimestampPool;

typedef struct TychoMtlFence {
  int32_t signaled;
  void *pending_cbs[32];
  int pending_count;
} TychoMtlFence;

typedef struct TychoMtlCommandBuffer {
  TychoMtlDevice *dev;
  void *cb; // id<MTLCommandBuffer>
  void *render_enc;
  void *compute_enc;
  void *blit_enc;
  int32_t target_w;
  int32_t target_h;
  TychoMtlRenderPipeline *bound_gfx;
  TychoMtlComputePipeline *bound_comp;
  // Bound index buffer
  TychoMtlBuffer *idx_buf;
  int32_t idx_offset;
  unsigned long idx_type;
  // Bound push constants (cached so push_constants works before/after bind_pipeline)
  uint8_t push_data[4096];
  int32_t push_len;
  // Swapchain association (if any)
  TychoMtlSwapchain *swapchain;
  // Timestamp pools touched by this command buffer
  TychoMtlTimestampPool *ts_pools[8];
  int32_t ts_indices[8];
  int32_t ts_is_end[8];
  int ts_count;
} TychoMtlCommandBuffer;

// ---- Built-in blit shader ----

static const char *g_blit_msl =
  "#include <metal_stdlib>\n"
  "using namespace metal;\n"
  "struct BlitOut { float4 pos [[position]]; float2 uv; };\n"
  "vertex BlitOut tycho_blit_vs(uint vid [[vertex_id]]) {\n"
  "  BlitOut o;\n"
  "  float2 uv = float2((vid << 1) & 2, vid & 2);\n"
  "  o.pos = float4(uv * 2.0 - 1.0, 0.0, 1.0);\n"
  "  o.pos.y = -o.pos.y;\n"
  "  o.uv = uv;\n"
  "  return o;\n"
  "}\n"
  "fragment float4 tycho_blit_fs(BlitOut in [[stage_in]], texture2d<float> src [[texture(0)]], sampler smp [[sampler(0)]]) {\n"
  "  return src.sample(smp, in.uv);\n"
  "}\n";

static void *mtl_compile_library(TychoMtlDevice *dev, const char *src, char *err_buf, size_t err_cap) {
  void *ns_src = m_nsstring(src);
  if (!ns_src) return NULL;
  void *opts_cls = mcls("MTLCompileOptions");
  void *opts = opts_cls ? m_call0(opts_cls, "new") : NULL;
  if (opts) {
    // MTLLanguageVersion2_4 = (2 << 16) + 4 = 0x20004
    m_call1_ulong_void(opts, "setLanguageVersion:", 0x20004ul);
  }
  void *nserr = NULL;
  typedef void *(*NewLibFn)(void *, void *, void *, void *, void **);
  void *lib = ((NewLibFn)M.msgSend)(dev->dev, msel("newLibraryWithSource:options:error:"), ns_src, opts, &nserr);
  if (opts) m_release(opts);
  if (!lib) {
    const char *desc = m_nserror_desc(nserr);
    if (err_buf && err_cap > 0) {
      snprintf(err_buf, err_cap, "Metal shader compile error: %s", desc);
    }
    dev->validation_errors++;
    fprintf(stderr, "[tycho_rhi/metal] SHADER ERROR: %s\n", desc);
  }
  return lib;
}

static void *mtl_get_blit_pso(TychoMtlDevice *dev, unsigned long pf) {
  for (int i = 0; i < dev->blit_cache_count; i++) {
    if (dev->blit_cache[i].pixel_format == pf) return dev->blit_cache[i].pso;
  }
  if (!dev->blit_vs || !dev->blit_fs) return NULL;
  void *pool = m_pool_push();
  void *pdesc = m_call0(mcls("MTLRenderPipelineDescriptor"), "new");
  m_call1_ptr_void(pdesc, "setVertexFunction:", dev->blit_vs);
  m_call1_ptr_void(pdesc, "setFragmentFunction:", dev->blit_fs);
  void *cas = m_call0(pdesc, "colorAttachments");
  void *ca0 = m_call1_ulong(cas, "objectAtIndexedSubscript:", 0);
  m_call1_ulong_void(ca0, "setPixelFormat:", pf);
  void *nserr = NULL;
  typedef void *(*NewPsoFn)(void *, void *, void *, void **);
  void *pso = ((NewPsoFn)M.msgSend)(dev->dev, msel("newRenderPipelineStateWithDescriptor:error:"), pdesc, &nserr);
  m_release(pdesc);
  if (!pso) {
    dev->validation_errors++;
    fprintf(stderr, "[tycho_rhi/metal] blit PSO error: %s\n", m_nserror_desc(nserr));
  } else if (dev->blit_cache_count < TYCHO_MTL_MAX_BLIT_CACHE) {
    dev->blit_cache[dev->blit_cache_count].pixel_format = pf;
    dev->blit_cache[dev->blit_cache_count].pso = pso;
    dev->blit_cache_count++;
  }
  m_pool_pop(pool);
  return pso;
}

static int mtl_commit_and_wait(TychoMtlDevice *dev, void *cb) {
  m_call0_void(cb, "commit");
  m_call0_void(cb, "waitUntilCompleted");
  unsigned long status = m_call0_ulong(cb, "status");
  if (status == 5ul /* MTLCommandBufferStatusError */) {
    void *err = m_call0(cb, "error");
    const char *desc = m_nserror_desc(err);
    dev->validation_errors++;
    mtl_set_error(desc);
    fprintf(stderr, "[tycho_rhi/metal] GPU ERROR: %s\n", desc);
    return 0;
  }
  return 1;
}

static void mtl_cmd_end_encoders(TychoMtlCommandBuffer *cmd) {
  if (cmd->render_enc) {
    m_call0_void(cmd->render_enc, "endEncoding");
    m_release(cmd->render_enc);
    cmd->render_enc = NULL;
  }
  if (cmd->compute_enc) {
    m_call0_void(cmd->compute_enc, "endEncoding");
    m_release(cmd->compute_enc);
    cmd->compute_enc = NULL;
  }
  if (cmd->blit_enc) {
    m_call0_void(cmd->blit_enc, "endEncoding");
    m_release(cmd->blit_enc);
    cmd->blit_enc = NULL;
  }
}

static void mtl_ensure_compute_encoder(TychoMtlCommandBuffer *cmd) {
  if (cmd->compute_enc) return;
  mtl_cmd_end_encoders(cmd);
  void *pool = m_pool_push();
  void *enc = m_call0(cmd->cb, "computeCommandEncoder");
  if (enc) cmd->compute_enc = m_retain(enc);
  m_pool_pop(pool);
}

static void mtl_ensure_blit_encoder(TychoMtlCommandBuffer *cmd) {
  if (cmd->blit_enc) return;
  mtl_cmd_end_encoders(cmd);
  void *pool = m_pool_push();
  void *enc = m_call0(cmd->cb, "blitCommandEncoder");
  if (enc) cmd->blit_enc = m_retain(enc);
  m_pool_pop(pool);
}

// ---- Device API ----

MOONBIT_FFI_EXPORT int32_t tycho_mtl_is_available(void) {
  if (!mtl_load_runtime()) return 0;
  void *pool = m_pool_push();
  void *dev = M.MTLCreateSystemDefaultDevice();
  int ok = dev != NULL ? 1 : 0;
  if (dev) m_release(dev);
  m_pool_pop(pool);
  return ok;
}

MOONBIT_FFI_EXPORT uint64_t tycho_mtl_device_create(int32_t validation) {
  if (!mtl_load_runtime()) return 0;
  void *pool = m_pool_push();
  void *dev = M.MTLCreateSystemDefaultDevice();
  if (!dev) {
    mtl_set_error("MTLCreateSystemDefaultDevice returned nil");
    m_pool_pop(pool);
    return 0;
  }
  void *queue = m_call0(dev, "newCommandQueue");
  if (!queue) {
    m_release(dev);
    mtl_set_error("MTLDevice newCommandQueue returned nil");
    m_pool_pop(pool);
    return 0;
  }
  TychoMtlDevice *d = (TychoMtlDevice *)calloc(1, sizeof(TychoMtlDevice));
  d->dev = dev;
  d->queue = queue;
  d->validation = validation;

  void *ns_name = m_call0(dev, "name");
  const char *cname = m_nsstring_utf8(ns_name);
  snprintf(d->name, sizeof(d->name), "%s", cname);

  d->is_discrete = m_call0_bool(dev, "hasUnifiedMemory") ? 0 : 1;
  d->arg_buf_tier = (int32_t)m_call0_ulong(dev, "argumentBuffersSupport");
  d->d24s8_supported = m_call0_bool(dev, "isDepth24Stencil8PixelFormatSupported") ? 1 : 0;
  if (m_call1_ulong_bool(dev, "supportsTextureSampleCount:", 8)) d->max_samples = 8;
  else if (m_call1_ulong_bool(dev, "supportsTextureSampleCount:", 4)) d->max_samples = 4;
  else if (m_call1_ulong_bool(dev, "supportsTextureSampleCount:", 2)) d->max_samples = 2;
  else d->max_samples = 1;

  int rt = m_call0_bool(dev, "supportsRaytracing");
  int rt_render = m_call0_bool(dev, "supportsRaytracingFromRender");
  d->supports_raytracing = (rt && rt_render) ? 1 : 0;
  int fam_apple7 = m_call1_ulong_bool(dev, "supportsFamily:", 1007ul /* MTLGPUFamilyApple7 */);
  int fam_metal3 = m_call1_ulong_bool(dev, "supportsFamily:", 5001ul /* MTLGPUFamilyMetal3 */);
  int fam_mac2 = m_call1_ulong_bool(dev, "supportsFamily:", 2002ul /* MTLGPUFamilyMac2 */);
  d->supports_mesh = fam_metal3 ? 1 : 0;
  // ClampToBorderColor + MTLSamplerBorderColor is supported on Apple7+, Metal3+,
  // and physical Mac2 GPUs, but rejected by Metal API Validation on Apple Paravirtual
  // GPUs (Mac2=1, Apple7=0, Metal3=0) and pre-Apple7 iOS GPUs.
  d->supports_border_color = (fam_apple7 || fam_metal3 || (fam_mac2 && strstr(d->name, "Paravirtual") == NULL)) ? 1 : 0;

  // Compile built-in blit library + samplers
  char err_buf[256] = {0};
  void *blib = mtl_compile_library(d, g_blit_msl, err_buf, sizeof(err_buf));
  if (blib) {
    void *vs_name = m_nsstring("tycho_blit_vs");
    void *fs_name = m_nsstring("tycho_blit_fs");
    d->blit_vs = m_call1_ptr(blib, "newFunctionWithName:", vs_name);
    d->blit_fs = m_call1_ptr(blib, "newFunctionWithName:", fs_name);
    m_release(blib);
  }
  void *sd = m_call0(mcls("MTLSamplerDescriptor"), "new");
  if (sd) {
    m_call1_ulong_void(sd, "setMinFilter:", 0);
    m_call1_ulong_void(sd, "setMagFilter:", 0);
    m_call1_ulong_void(sd, "setSAddressMode:", 0);
    m_call1_ulong_void(sd, "setTAddressMode:", 0);
    d->blit_smp_nearest = m_call1_ptr(dev, "newSamplerStateWithDescriptor:", sd);
    m_call1_ulong_void(sd, "setMinFilter:", 1);
    m_call1_ulong_void(sd, "setMagFilter:", 1);
    d->blit_smp_linear = m_call1_ptr(dev, "newSamplerStateWithDescriptor:", sd);
    m_release(sd);
  }

  m_pool_pop(pool);
  return (uint64_t)(uintptr_t)d;
}

MOONBIT_FFI_EXPORT void tycho_mtl_device_destroy(uint64_t p) {
  TychoMtlDevice *d = (TychoMtlDevice *)(uintptr_t)p;
  if (!d) return;
  void *pool = m_pool_push();
  for (int i = 0; i < d->blit_cache_count; i++) {
    m_release(d->blit_cache[i].pso);
  }
  m_release(d->blit_smp_nearest);
  m_release(d->blit_smp_linear);
  m_release(d->blit_vs);
  m_release(d->blit_fs);
  m_release(d->queue);
  m_release(d->dev);
  m_pool_pop(pool);
  free(d);
}

MOONBIT_FFI_EXPORT int32_t tycho_mtl_device_name_len(uint64_t p) {
  TychoMtlDevice *d = (TychoMtlDevice *)(uintptr_t)p;
  return d ? (int32_t)strlen(d->name) : 0;
}

MOONBIT_FFI_EXPORT void tycho_mtl_device_name_copy(uint64_t p, uint8_t *dst, int32_t cap) {
  TychoMtlDevice *d = (TychoMtlDevice *)(uintptr_t)p;
  if (!d) return;
  int32_t n = (int32_t)strlen(d->name);
  if (n > cap) n = cap;
  if (n > 0) memcpy(dst, d->name, (size_t)n);
}

MOONBIT_FFI_EXPORT void tycho_mtl_device_caps(uint64_t p, int32_t *out8) {
  TychoMtlDevice *d = (TychoMtlDevice *)(uintptr_t)p;
  if (!d || !out8) return;
  out8[0] = d->is_discrete;
  out8[1] = d->arg_buf_tier;        // 0=Tier1, 1=Tier2
  out8[2] = d->d24s8_supported;
  out8[3] = d->max_samples;
  out8[4] = d->supports_raytracing;
  out8[5] = d->supports_mesh;
  out8[6] = 16384;                  // max 2D texture dim
  out8[7] = 16;                     // max anisotropy
}

MOONBIT_FFI_EXPORT int32_t tycho_mtl_device_validation_errors(uint64_t p) {
  TychoMtlDevice *d = (TychoMtlDevice *)(uintptr_t)p;
  return d ? d->validation_errors : 0;
}

MOONBIT_FFI_EXPORT void tycho_mtl_device_wait_idle(uint64_t p) {
  TychoMtlDevice *d = (TychoMtlDevice *)(uintptr_t)p;
  if (!d) return;
  void *pool = m_pool_push();
  void *cb = m_call0(d->queue, "commandBuffer");
  if (cb) {
    m_call0_void(cb, "commit");
    m_call0_void(cb, "waitUntilCompleted");
  }
  m_pool_pop(pool);
}

MOONBIT_FFI_EXPORT int32_t tycho_mtl_device_active_allocs(uint64_t p) {
  TychoMtlDevice *d = (TychoMtlDevice *)(uintptr_t)p;
  return d ? d->active_allocs : 0;
}

MOONBIT_FFI_EXPORT uint64_t tycho_mtl_device_used_bytes(uint64_t p) {
  TychoMtlDevice *d = (TychoMtlDevice *)(uintptr_t)p;
  return d ? d->allocated_bytes : 0;
}

// ---- Buffer API ----

MOONBIT_FFI_EXPORT uint64_t tycho_mtl_buffer_create(uint64_t dev_p, int32_t size, int32_t storage_mode) {
  TychoMtlDevice *d = (TychoMtlDevice *)(uintptr_t)dev_p;
  if (!d) return 0;
  int32_t alloc_size = size > 0 ? size : 16;
  void *pool = m_pool_push();
  unsigned long opts = (storage_mode == 2) ? TYCHO_MTL_RES_STORAGE_PRIVATE : TYCHO_MTL_RES_STORAGE_SHARED;
  typedef void *(*NewBufFn)(void *, void *, unsigned long, unsigned long);
  void *buf = ((NewBufFn)M.msgSend)(d->dev, msel("newBufferWithLength:options:"), (unsigned long)alloc_size, opts);
  m_pool_pop(pool);
  if (!buf) {
    mtl_set_error("MTLDevice newBufferWithLength failed");
    return 0;
  }
  TychoMtlBuffer *b = (TychoMtlBuffer *)calloc(1, sizeof(TychoMtlBuffer));
  b->dev = d;
  b->buf = buf;
  b->size = alloc_size;
  b->is_private = (storage_mode == 2) ? 1 : 0;
  d->active_allocs++;
  d->allocated_bytes += (uint64_t)alloc_size;
  return (uint64_t)(uintptr_t)b;
}

MOONBIT_FFI_EXPORT void tycho_mtl_buffer_destroy(uint64_t p) {
  TychoMtlBuffer *b = (TychoMtlBuffer *)(uintptr_t)p;
  if (!b) return;
  if (b->dev) {
    if (b->dev->active_allocs > 0) b->dev->active_allocs--;
    if (b->dev->allocated_bytes >= (uint64_t)b->size) b->dev->allocated_bytes -= (uint64_t)b->size;
  }
  void *pool = m_pool_push();
  m_release(b->buf);
  m_pool_pop(pool);
  free(b);
}

MOONBIT_FFI_EXPORT int32_t tycho_mtl_buffer_upload(uint64_t p, const uint8_t *data, int32_t offset, int32_t len) {
  TychoMtlBuffer *b = (TychoMtlBuffer *)(uintptr_t)p;
  if (!b || !data || len < 0 || offset < 0 || offset + len > b->size) return -1;
  if (len == 0) return 0;
  if (!b->is_private) {
    void *ptr = m_call0(b->buf, "contents");
    if (!ptr) return -1;
    memcpy((uint8_t *)ptr + offset, data, (size_t)len);
    return 0;
  }
  // Private buffer: upload via transient Shared staging buffer + blit encoder.
  void *pool = m_pool_push();
  typedef void *(*NewBufBytesFn)(void *, void *, const void *, unsigned long, unsigned long);
  void *stg = ((NewBufBytesFn)M.msgSend)(
      b->dev->dev, msel("newBufferWithBytes:length:options:"), data, (unsigned long)len, TYCHO_MTL_RES_STORAGE_SHARED);
  if (!stg) {
    m_pool_pop(pool);
    return -1;
  }
  void *cb = m_call0(b->dev->queue, "commandBuffer");
  void *be = cb ? m_call0(cb, "blitCommandEncoder") : NULL;
  int ok = 0;
  if (be) {
    typedef void (*CopyBufFn)(void *, void *, void *, unsigned long, void *, unsigned long, unsigned long);
    ((CopyBufFn)M.msgSend)(be, msel("copyFromBuffer:sourceOffset:toBuffer:destinationOffset:size:"),
                           stg, 0ul, b->buf, (unsigned long)offset, (unsigned long)len);
    m_call0_void(be, "endEncoding");
    ok = mtl_commit_and_wait(b->dev, cb);
  }
  m_release(stg);
  m_pool_pop(pool);
  return ok ? 0 : -1;
}

MOONBIT_FFI_EXPORT int32_t tycho_mtl_buffer_upload_floats(uint64_t p, const float *data, int32_t offset_bytes, int32_t count) {
  return tycho_mtl_buffer_upload(p, (const uint8_t *)data, offset_bytes, count * 4);
}

MOONBIT_FFI_EXPORT int32_t tycho_mtl_buffer_download(uint64_t p, uint8_t *out, int32_t len) {
  TychoMtlBuffer *b = (TychoMtlBuffer *)(uintptr_t)p;
  if (!b || !out || len < 0 || len > b->size) return -1;
  if (len == 0) return 0;
  if (!b->is_private) {
    void *ptr = m_call0(b->buf, "contents");
    if (!ptr) return -1;
    memcpy(out, ptr, (size_t)len);
    return 0;
  }
  void *pool = m_pool_push();
  typedef void *(*NewBufFn)(void *, void *, unsigned long, unsigned long);
  void *stg = ((NewBufFn)M.msgSend)(b->dev->dev, msel("newBufferWithLength:options:"), (unsigned long)len, TYCHO_MTL_RES_STORAGE_SHARED);
  if (!stg) {
    m_pool_pop(pool);
    return -1;
  }
  void *cb = m_call0(b->dev->queue, "commandBuffer");
  void *be = cb ? m_call0(cb, "blitCommandEncoder") : NULL;
  int ok = 0;
  if (be) {
    typedef void (*CopyBufFn)(void *, void *, void *, unsigned long, void *, unsigned long, unsigned long);
    ((CopyBufFn)M.msgSend)(be, msel("copyFromBuffer:sourceOffset:toBuffer:destinationOffset:size:"),
                           b->buf, 0ul, stg, 0ul, (unsigned long)len);
    m_call0_void(be, "endEncoding");
    ok = mtl_commit_and_wait(b->dev, cb);
    if (ok) {
      void *ptr = m_call0(stg, "contents");
      if (ptr) memcpy(out, ptr, (size_t)len);
      else ok = 0;
    }
  }
  m_release(stg);
  m_pool_pop(pool);
  return ok ? 0 : -1;
}

// ---- Texture API ----

MOONBIT_FFI_EXPORT uint64_t tycho_mtl_texture_create(
    uint64_t dev_p, int32_t width, int32_t height, int32_t fmt_code,
    int32_t mip_levels, int32_t layers, int32_t samples, int32_t is_cube,
    int32_t usage_bits) {
  TychoMtlDevice *d = (TychoMtlDevice *)(uintptr_t)dev_p;
  if (!d || width <= 0 || height <= 0) return 0;
  void *pool = m_pool_push();
  void *td = m_call0(mcls("MTLTextureDescriptor"), "new");
  if (!td) {
    m_pool_pop(pool);
    return 0;
  }
  unsigned long pf = mtl_pixel_format(fmt_code, d->d24s8_supported);
  int is_depth = mtl_is_depth_code(fmt_code);
  int is_srgb = mtl_is_srgb_code(fmt_code);
  unsigned long ttype = TYCHO_MTL_TEX_TYPE_2D;
  if (samples > 1) ttype = TYCHO_MTL_TEX_TYPE_2D_MS;
  else if (is_cube) ttype = TYCHO_MTL_TEX_TYPE_CUBE;
  else if (layers > 1) ttype = TYCHO_MTL_TEX_TYPE_2D_ARRAY;

  unsigned long mtl_usage = 0;
  if (usage_bits & 1) mtl_usage |= TYCHO_MTL_TEX_USAGE_SHADER_READ;
  if ((usage_bits & 2) && !is_depth && !is_srgb && samples == 1) mtl_usage |= TYCHO_MTL_TEX_USAGE_SHADER_WRITE;
  if (usage_bits & 4) mtl_usage |= TYCHO_MTL_TEX_USAGE_RENDER_TARGET;
  if (mtl_usage == 0) mtl_usage = TYCHO_MTL_TEX_USAGE_SHADER_READ;
  // Always allow ShaderRead for non-MSAA textures so blit/sampling work seamlessly.
  if (samples == 1) mtl_usage |= TYCHO_MTL_TEX_USAGE_SHADER_READ;

  m_call1_ulong_void(td, "setTextureType:", ttype);
  m_call1_ulong_void(td, "setPixelFormat:", pf);
  m_call1_ulong_void(td, "setWidth:", (unsigned long)width);
  m_call1_ulong_void(td, "setHeight:", (unsigned long)height);
  m_call1_ulong_void(td, "setDepth:", 1ul);
  m_call1_ulong_void(td, "setMipmapLevelCount:", (unsigned long)(mip_levels > 0 ? mip_levels : 1));
  m_call1_ulong_void(td, "setSampleCount:", (unsigned long)(samples > 0 ? samples : 1));
  if (!is_cube) {
    m_call1_ulong_void(td, "setArrayLength:", (unsigned long)(layers > 0 ? layers : 1));
  } else {
    m_call1_ulong_void(td, "setArrayLength:", 1ul);
  }
  m_call1_ulong_void(td, "setStorageMode:", TYCHO_MTL_STORAGE_PRIVATE);
  m_call1_ulong_void(td, "setUsage:", mtl_usage);

  void *tex = m_call1_ptr(d->dev, "newTextureWithDescriptor:", td);
  m_release(td);
  m_pool_pop(pool);
  if (!tex) {
    mtl_set_error("MTLDevice newTextureWithDescriptor failed");
    return 0;
  }
  TychoMtlTexture *t = (TychoMtlTexture *)calloc(1, sizeof(TychoMtlTexture));
  t->dev = d;
  t->tex = tex;
  t->width = width;
  t->height = height;
  t->format_code = fmt_code;
  t->pixel_format = pf;
  t->mip_levels = mip_levels > 0 ? mip_levels : 1;
  t->layers = is_cube ? 6 : (layers > 0 ? layers : 1);
  t->samples = samples > 0 ? samples : 1;
  t->is_depth = is_depth;
  t->is_cube = is_cube;
  t->owns_tex = 1;
  return (uint64_t)(uintptr_t)t;
}

MOONBIT_FFI_EXPORT void tycho_mtl_texture_destroy(uint64_t p) {
  TychoMtlTexture *t = (TychoMtlTexture *)(uintptr_t)p;
  if (!t) return;
  void *pool = m_pool_push();
  if (t->owns_tex) m_release(t->tex);
  m_pool_pop(pool);
  free(t);
}

MOONBIT_FFI_EXPORT int32_t tycho_mtl_texture_upload_region(
    uint64_t tex_p, int32_t x, int32_t y, int32_t w, int32_t h,
    int32_t layer, int32_t mip, const uint8_t *data, int32_t data_len) {
  TychoMtlTexture *t = (TychoMtlTexture *)(uintptr_t)tex_p;
  if (!t || !data || w <= 0 || h <= 0) return -1;
  int32_t bpp = mtl_format_bpp(t->format_code);
  int32_t bpr = w * bpp;
  int32_t bpi = bpr * h;
  if (data_len < bpi) return -1;

  void *pool = m_pool_push();
  typedef void *(*NewBufBytesFn)(void *, void *, const void *, unsigned long, unsigned long);
  void *stg = ((NewBufBytesFn)M.msgSend)(
      t->dev->dev, msel("newBufferWithBytes:length:options:"), data, (unsigned long)bpi, TYCHO_MTL_RES_STORAGE_SHARED);
  if (!stg) {
    m_pool_pop(pool);
    return -1;
  }
  void *cb = m_call0(t->dev->queue, "commandBuffer");
  void *be = cb ? m_call0(cb, "blitCommandEncoder") : NULL;
  int ok = 0;
  if (be) {
    typedef void (*CopyToTexFn)(void *, void *, void *, unsigned long, unsigned long, unsigned long,
                                TychoMTLSize, void *, unsigned long, unsigned long, TychoMTLOrigin);
    TychoMTLSize sz = {(unsigned long)w, (unsigned long)h, 1ul};
    TychoMTLOrigin orig = {(unsigned long)x, (unsigned long)y, 0ul};
    ((CopyToTexFn)M.msgSend)(
        be,
        msel("copyFromBuffer:sourceOffset:sourceBytesPerRow:sourceBytesPerImage:sourceSize:toTexture:destinationSlice:destinationLevel:destinationOrigin:"),
        stg, 0ul, (unsigned long)bpr, (unsigned long)bpi, sz,
        t->tex, (unsigned long)layer, (unsigned long)mip, orig);
    m_call0_void(be, "endEncoding");
    ok = mtl_commit_and_wait(t->dev, cb);
  }
  m_release(stg);
  m_pool_pop(pool);
  return ok ? 0 : -1;
}

MOONBIT_FFI_EXPORT int32_t tycho_mtl_texture_generate_mipmaps(uint64_t tex_p) {
  TychoMtlTexture *t = (TychoMtlTexture *)(uintptr_t)tex_p;
  if (!t || t->mip_levels <= 1) return 0;
  void *pool = m_pool_push();
  void *cb = m_call0(t->dev->queue, "commandBuffer");
  void *be = cb ? m_call0(cb, "blitCommandEncoder") : NULL;
  int ok = 0;
  if (be) {
    m_call1_ptr_void(be, "generateMipmapsForTexture:", t->tex);
    m_call0_void(be, "endEncoding");
    ok = mtl_commit_and_wait(t->dev, cb);
  }
  m_pool_pop(pool);
  return ok ? 0 : -1;
}

MOONBIT_FFI_EXPORT int32_t tycho_mtl_texture_readback(
    uint64_t tex_p, int32_t mip, int32_t layer, uint8_t *out, int32_t out_len) {
  TychoMtlTexture *t = (TychoMtlTexture *)(uintptr_t)tex_p;
  if (!t || !out) return -1;
  int32_t mw = t->width >> mip;
  int32_t mh = t->height >> mip;
  if (mw < 1) mw = 1;
  if (mh < 1) mh = 1;
  int32_t bpp = mtl_format_bpp(t->format_code);
  int32_t row_bytes = mw * bpp;
  int32_t aligned_bpr = (row_bytes + 255) & ~255;
  int32_t total = aligned_bpr * mh;
  if (out_len < row_bytes * mh) return -1;

  void *pool = m_pool_push();
  typedef void *(*NewBufFn)(void *, void *, unsigned long, unsigned long);
  void *stg = ((NewBufFn)M.msgSend)(t->dev->dev, msel("newBufferWithLength:options:"), (unsigned long)total, TYCHO_MTL_RES_STORAGE_SHARED);
  if (!stg) {
    m_pool_pop(pool);
    return -1;
  }
  void *cb = m_call0(t->dev->queue, "commandBuffer");
  void *be = cb ? m_call0(cb, "blitCommandEncoder") : NULL;
  int ok = 0;
  if (be) {
    typedef void (*CopyFromTexFn)(void *, void *, void *, unsigned long, unsigned long,
                                  TychoMTLOrigin, TychoMTLSize, void *, unsigned long,
                                  unsigned long, unsigned long);
    TychoMTLOrigin orig = {0ul, 0ul, 0ul};
    TychoMTLSize sz = {(unsigned long)mw, (unsigned long)mh, 1ul};
    ((CopyFromTexFn)M.msgSend)(
        be,
        msel("copyFromTexture:sourceSlice:sourceLevel:sourceOrigin:sourceSize:toBuffer:destinationOffset:destinationBytesPerRow:destinationBytesPerImage:"),
        t->tex, (unsigned long)layer, (unsigned long)mip, orig, sz,
        stg, 0ul, (unsigned long)aligned_bpr, (unsigned long)total);
    m_call0_void(be, "endEncoding");
    ok = mtl_commit_and_wait(t->dev, cb);
    if (ok) {
      const uint8_t *src = (const uint8_t *)m_call0(stg, "contents");
      if (src) {
        for (int32_t y = 0; y < mh; y++) {
          memcpy(out + (size_t)y * (size_t)row_bytes, src + (size_t)y * (size_t)aligned_bpr, (size_t)row_bytes);
        }
      } else {
        ok = 0;
      }
    }
  }
  m_release(stg);
  m_pool_pop(pool);
  return ok ? 0 : -1;
}

// ---- Sampler API ----

MOONBIT_FFI_EXPORT uint64_t tycho_mtl_sampler_create(
    uint64_t dev_p, int32_t min_linear, int32_t mag_linear, int32_t mip_linear,
    int32_t addr_u, int32_t addr_v, int32_t addr_w, int32_t border_color,
    float max_aniso, float min_lod, float max_lod, int32_t compare_op) {
  TychoMtlDevice *d = (TychoMtlDevice *)(uintptr_t)dev_p;
  if (!d) return 0;
  void *pool = m_pool_push();
  void *sd = m_call0(mcls("MTLSamplerDescriptor"), "new");
  if (!sd) {
    m_pool_pop(pool);
    return 0;
  }
  m_call1_ulong_void(sd, "setMinFilter:", min_linear ? 1ul : 0ul);
  m_call1_ulong_void(sd, "setMagFilter:", mag_linear ? 1ul : 0ul);
  // mipFilter: 1=Nearest, 2=Linear
  m_call1_ulong_void(sd, "setMipFilter:", mip_linear ? 2ul : 1ul);
  int32_t eff_u = (addr_u == 3 && !d->supports_border_color) ? 2 : addr_u;
  int32_t eff_v = (addr_v == 3 && !d->supports_border_color) ? 2 : addr_v;
  int32_t eff_w = (addr_w == 3 && !d->supports_border_color) ? 2 : addr_w;
  m_call1_ulong_void(sd, "setSAddressMode:", mtl_address_mode(eff_u));
  m_call1_ulong_void(sd, "setTAddressMode:", mtl_address_mode(eff_v));
  m_call1_ulong_void(sd, "setRAddressMode:", mtl_address_mode(eff_w));
  int is_border = (eff_u == 3 || eff_v == 3 || eff_w == 3);
  if (is_border) {
    m_call1_ulong_void(sd, "setBorderColor:", (unsigned long)(border_color >= 0 && border_color <= 2 ? border_color : 0));
  }
  unsigned long aniso = (unsigned long)(max_aniso >= 1.0f ? max_aniso : 1.0f);
  if (aniso > 16) aniso = 16;
  m_call1_ulong_void(sd, "setMaxAnisotropy:", aniso);
  m_call1_float_void(sd, "setLodMinClamp:", min_lod);
  m_call1_float_void(sd, "setLodMaxClamp:", max_lod);
  if (compare_op >= 0 && compare_op <= 7) {
    m_call1_ulong_void(sd, "setCompareFunction:", (unsigned long)compare_op);
  }
  // Metal API Validation on Mac2/Paravirtual disallows supportArgumentBuffers=YES
  // combined with non-transparent border colors; only enable it for samplers that
  // can be encoded in BindlessHeap argument buffers.
  if (!is_border && compare_op < 0) {
    m_call1_bool_void(sd, "setSupportArgumentBuffers:", 1);
  }

  void *smp = m_call1_ptr(d->dev, "newSamplerStateWithDescriptor:", sd);
  m_release(sd);
  m_pool_pop(pool);
  if (!smp) {
    mtl_set_error("MTLDevice newSamplerStateWithDescriptor failed");
    return 0;
  }
  TychoMtlSampler *s = (TychoMtlSampler *)calloc(1, sizeof(TychoMtlSampler));
  s->smp = smp;
  return (uint64_t)(uintptr_t)s;
}

MOONBIT_FFI_EXPORT void tycho_mtl_sampler_destroy(uint64_t p) {
  TychoMtlSampler *s = (TychoMtlSampler *)(uintptr_t)p;
  if (!s) return;
  void *pool = m_pool_push();
  m_release(s->smp);
  m_pool_pop(pool);
  free(s);
}

// ---- Render Pipeline API ----

static void *mtl_find_function(void *lib, const char *entry) {
  void *fn = NULL;
  if (entry && entry[0]) {
    fn = m_call1_ptr(lib, "newFunctionWithName:", m_nsstring(entry));
  }
  if (!fn) {
    fn = m_call1_ptr(lib, "newFunctionWithName:", m_nsstring("main0"));
  }
  if (!fn) {
    fn = m_call1_ptr(lib, "newFunctionWithName:", m_nsstring("main"));
  }
  return fn;
}

MOONBIT_FFI_EXPORT uint64_t tycho_mtl_render_pipeline_create(
    uint64_t dev_p,
    const uint32_t *vs_words, int32_t vs_word_count,
    const uint32_t *fs_words, int32_t fs_word_count,
    const uint8_t *vs_entry_bytes, int32_t vs_entry_len,
    const uint8_t *fs_entry_bytes, int32_t fs_entry_len,
    const int32_t *state, int32_t state_len,
    float bias_const, float bias_slope,
    const int32_t *color_formats, int32_t color_count,
    const int32_t *blend_params, int32_t blend_count,
    const int32_t *vtx_layouts, int32_t vtx_layout_count,
    const int32_t *vtx_attrs, int32_t vtx_attr_count) {
  TychoMtlDevice *d = (TychoMtlDevice *)(uintptr_t)dev_p;
  if (!d || !vs_words || vs_word_count <= 0 || !state || state_len < 22) return 0;

  char vs_entry[128] = {0};
  char fs_entry[128] = {0};
  if (vs_entry_bytes && vs_entry_len > 0) {
    int n = vs_entry_len < 127 ? vs_entry_len : 127;
    memcpy(vs_entry, vs_entry_bytes, (size_t)n);
  }
  if (fs_entry_bytes && fs_entry_len > 0) {
    int n = fs_entry_len < 127 ? fs_entry_len : 127;
    memcpy(fs_entry, fs_entry_bytes, (size_t)n);
  }

  // Ensure NUL-terminated copies of MSL sources
  size_t vs_bytes = (size_t)vs_word_count * 4;
  char *vs_src = (char *)malloc(vs_bytes + 1);
  memcpy(vs_src, vs_words, vs_bytes);
  vs_src[vs_bytes] = '\0';

  char *fs_src = NULL;
  if (fs_words && fs_word_count > 0) {
    size_t fs_bytes = (size_t)fs_word_count * 4;
    fs_src = (char *)malloc(fs_bytes + 1);
    memcpy(fs_src, fs_words, fs_bytes);
    fs_src[fs_bytes] = '\0';
  }

  void *pool = m_pool_push();
  char err_buf[512] = {0};
  void *vlib = mtl_compile_library(d, vs_src, err_buf, sizeof(err_buf));
  free(vs_src);
  if (!vlib) {
    free(fs_src);
    mtl_set_error(err_buf);
    m_pool_pop(pool);
    return 0;
  }
  void *vfn = mtl_find_function(vlib, vs_entry);
  m_release(vlib);
  if (!vfn) {
    free(fs_src);
    mtl_set_error("Metal vertex function not found in library");
    m_pool_pop(pool);
    return 0;
  }

  void *ffn = NULL;
  if (fs_src && fs_src[0]) {
    void *flib = mtl_compile_library(d, fs_src, err_buf, sizeof(err_buf));
    free(fs_src);
    if (!flib) {
      m_release(vfn);
      mtl_set_error(err_buf);
      m_pool_pop(pool);
      return 0;
    }
    ffn = mtl_find_function(flib, fs_entry);
    m_release(flib);
    if (!ffn) {
      m_release(vfn);
      mtl_set_error("Metal fragment function not found in library");
      m_pool_pop(pool);
      return 0;
    }
  } else {
    free(fs_src);
  }

  void *pdesc = m_call0(mcls("MTLRenderPipelineDescriptor"), "new");
  m_call1_ptr_void(pdesc, "setVertexFunction:", vfn);
  if (ffn) m_call1_ptr_void(pdesc, "setFragmentFunction:", ffn);

  int32_t topology = state[1];
  int32_t cull = state[2];
  int32_t front_ccw = state[3];
  int32_t samples = state[4] > 0 ? state[4] : 1;
  int32_t depth_enable = state[5];
  int32_t depth_write = state[6];
  int32_t depth_cmp = state[7];
  int32_t dsv_fmt = state[8];
  int32_t depth_only = state[9];
  int32_t stencil_enable = state[10];

  m_call1_ulong_void(pdesc, "setRasterSampleCount:", (unsigned long)samples);

  // Vertex descriptor: layouts = [slot, stride, step_inst], attrs = [loc, fmt, offset, slot]
  if (vtx_layout_count > 0 || vtx_attr_count > 0) {
    void *vd = m_call0(mcls("MTLVertexDescriptor"), "vertexDescriptor");
    void *layouts = m_call0(vd, "layouts");
    void *attrs = m_call0(vd, "attributes");
    for (int i = 0; i < vtx_layout_count; i++) {
      int32_t slot = vtx_layouts[i * 3 + 0];
      int32_t stride = vtx_layouts[i * 3 + 1];
      int32_t per_inst = vtx_layouts[i * 3 + 2];
      void *ld = m_call1_ulong(layouts, "objectAtIndexedSubscript:", (unsigned long)(TYCHO_MTL_VERTEX_BUFFER_BASE + slot));
      m_call1_ulong_void(ld, "setStride:", (unsigned long)stride);
      m_call1_ulong_void(ld, "setStepFunction:", per_inst ? 2ul : 1ul);
      m_call1_ulong_void(ld, "setStepRate:", 1ul);
    }
    for (int i = 0; i < vtx_attr_count; i++) {
      int32_t loc = vtx_attrs[i * 4 + 0];
      int32_t fmt = vtx_attrs[i * 4 + 1];
      int32_t off = vtx_attrs[i * 4 + 2];
      int32_t slot = vtx_attrs[i * 4 + 3];
      void *ad = m_call1_ulong(attrs, "objectAtIndexedSubscript:", (unsigned long)loc);
      m_call1_ulong_void(ad, "setFormat:", mtl_vertex_format(fmt));
      m_call1_ulong_void(ad, "setOffset:", (unsigned long)off);
      m_call1_ulong_void(ad, "setBufferIndex:", (unsigned long)(TYCHO_MTL_VERTEX_BUFFER_BASE + slot));
    }
    m_call1_ptr_void(pdesc, "setVertexDescriptor:", vd);
  }

  // Color attachments (blend_params: 8 ints per target: [en, srcRgb, dstRgb, opRgb, srcA, dstA, opA, mask])
  if (!depth_only && color_count > 0) {
    void *cas = m_call0(pdesc, "colorAttachments");
    for (int i = 0; i < color_count; i++) {
      void *ca = m_call1_ulong(cas, "objectAtIndexedSubscript:", (unsigned long)i);
      m_call1_ulong_void(ca, "setPixelFormat:", mtl_pixel_format(color_formats[i], d->d24s8_supported));
      if (i < blend_count) {
        const int32_t *bp = &blend_params[i * 8];
        m_call1_bool_void(ca, "setBlendingEnabled:", bp[0]);
        if (bp[0]) {
          m_call1_ulong_void(ca, "setSourceRGBBlendFactor:", mtl_blend_factor(bp[1]));
          m_call1_ulong_void(ca, "setDestinationRGBBlendFactor:", mtl_blend_factor(bp[2]));
          m_call1_ulong_void(ca, "setRgbBlendOperation:", (unsigned long)bp[3]);
          m_call1_ulong_void(ca, "setSourceAlphaBlendFactor:", mtl_blend_factor(bp[4]));
          m_call1_ulong_void(ca, "setDestinationAlphaBlendFactor:", mtl_blend_factor(bp[5]));
          m_call1_ulong_void(ca, "setAlphaBlendOperation:", (unsigned long)bp[6]);
        }
        m_call1_ulong_void(ca, "setWriteMask:", (unsigned long)bp[7]);
      }
    }
  }

  // Depth & Stencil attachment pixel formats
  if (dsv_fmt >= 0) {
    unsigned long dpf = mtl_pixel_format(dsv_fmt, d->d24s8_supported);
    m_call1_ulong_void(pdesc, "setDepthAttachmentPixelFormat:", dpf);
    if (dsv_fmt == 9 /* Depth24Stencil8 */) {
      m_call1_ulong_void(pdesc, "setStencilAttachmentPixelFormat:", dpf);
    }
  }

  void *nserr = NULL;
  typedef void *(*NewPsoFn)(void *, void *, void *, void **);
  void *pso = ((NewPsoFn)M.msgSend)(d->dev, msel("newRenderPipelineStateWithDescriptor:error:"), pdesc, &nserr);
  m_release(pdesc);
  m_release(vfn);
  if (ffn) m_release(ffn);

  if (!pso) {
    const char *desc = m_nserror_desc(nserr);
    d->validation_errors++;
    mtl_set_error(desc);
    fprintf(stderr, "[tycho_rhi/metal] PSO ERROR: %s\n", desc);
    m_pool_pop(pool);
    return 0;
  }

  // Build MTLDepthStencilState if depth or stencil is active
  void *dss = NULL;
  if (dsv_fmt >= 0 || depth_enable || depth_write || stencil_enable) {
    void *dsd = m_call0(mcls("MTLDepthStencilDescriptor"), "new");
    m_call1_ulong_void(dsd, "setDepthCompareFunction:", depth_enable ? (unsigned long)depth_cmp : 7ul /* Always */);
    m_call1_bool_void(dsd, "setDepthWriteEnabled:", depth_write ? 1 : 0);
    if (stencil_enable) {
      void *fsd = m_call0(mcls("MTLStencilDescriptor"), "new");
      m_call1_uint_void(fsd, "setReadMask:", (uint32_t)state[11]);
      m_call1_uint_void(fsd, "setWriteMask:", (uint32_t)state[12]);
      m_call1_ulong_void(fsd, "setStencilFailureOperation:", (unsigned long)state[13]);
      m_call1_ulong_void(fsd, "setDepthFailureOperation:", (unsigned long)state[14]);
      m_call1_ulong_void(fsd, "setDepthStencilPassOperation:", (unsigned long)state[15]);
      m_call1_ulong_void(fsd, "setStencilCompareFunction:", (unsigned long)state[16]);
      m_call1_ptr_void(dsd, "setFrontFaceStencil:", fsd);
      m_release(fsd);

      void *bsd = m_call0(mcls("MTLStencilDescriptor"), "new");
      m_call1_uint_void(bsd, "setReadMask:", (uint32_t)state[11]);
      m_call1_uint_void(bsd, "setWriteMask:", (uint32_t)state[12]);
      m_call1_ulong_void(bsd, "setStencilFailureOperation:", (unsigned long)state[17]);
      m_call1_ulong_void(bsd, "setDepthFailureOperation:", (unsigned long)state[18]);
      m_call1_ulong_void(bsd, "setDepthStencilPassOperation:", (unsigned long)state[19]);
      m_call1_ulong_void(bsd, "setStencilCompareFunction:", (unsigned long)state[20]);
      m_call1_ptr_void(dsd, "setBackFaceStencil:", bsd);
      m_release(bsd);
    }
    dss = m_call1_ptr(d->dev, "newDepthStencilStateWithDescriptor:", dsd);
    m_release(dsd);
  }

  m_pool_pop(pool);

  TychoMtlRenderPipeline *rp = (TychoMtlRenderPipeline *)calloc(1, sizeof(TychoMtlRenderPipeline));
  rp->pso = pso;
  rp->dss = dss;
  rp->primitive_type = mtl_primitive_type(topology);
  rp->cull_mode = (cull == 1) ? 2ul /* Back */ : ((cull == 2) ? 1ul /* Front */ : 0ul /* None */);
  rp->front_winding = front_ccw ? 1ul /* CCW */ : 0ul /* CW */;
  rp->depth_bias_enable = state[21];
  rp->depth_bias_const = bias_const;
  rp->depth_bias_slope = bias_slope;
  if (state_len >= 24 && state[22]) {
    rp->has_stencil_ref = 1;
    rp->stencil_ref = (uint32_t)state[23];
  }
  return (uint64_t)(uintptr_t)rp;
}

MOONBIT_FFI_EXPORT void tycho_mtl_render_pipeline_destroy(uint64_t p) {
  TychoMtlRenderPipeline *rp = (TychoMtlRenderPipeline *)(uintptr_t)p;
  if (!rp) return;
  void *pool = m_pool_push();
  m_release(rp->pso);
  m_release(rp->dss);
  m_pool_pop(pool);
  free(rp);
}

// ---- Compute Pipeline API ----

MOONBIT_FFI_EXPORT uint64_t tycho_mtl_compute_pipeline_create(
    uint64_t dev_p, const uint32_t *cs_words, int32_t cs_word_count,
    int32_t local_x, int32_t local_y, int32_t local_z) {
  TychoMtlDevice *d = (TychoMtlDevice *)(uintptr_t)dev_p;
  if (!d || !cs_words || cs_word_count <= 0) return 0;

  size_t cs_bytes = (size_t)cs_word_count * 4;
  char *cs_src = (char *)malloc(cs_bytes + 1);
  memcpy(cs_src, cs_words, cs_bytes);
  cs_src[cs_bytes] = '\0';

  void *pool = m_pool_push();
  char err_buf[512] = {0};
  void *lib = mtl_compile_library(d, cs_src, err_buf, sizeof(err_buf));
  free(cs_src);
  if (!lib) {
    mtl_set_error(err_buf);
    m_pool_pop(pool);
    return 0;
  }
  void *fn = mtl_find_function(lib, "main0");
  m_release(lib);
  if (!fn) {
    mtl_set_error("Metal compute function not found in library");
    m_pool_pop(pool);
    return 0;
  }
  void *nserr = NULL;
  typedef void *(*NewCompPsoFn)(void *, void *, void *, void **);
  void *pso = ((NewCompPsoFn)M.msgSend)(d->dev, msel("newComputePipelineStateWithFunction:error:"), fn, &nserr);
  m_release(fn);
  if (!pso) {
    const char *desc = m_nserror_desc(nserr);
    d->validation_errors++;
    mtl_set_error(desc);
    fprintf(stderr, "[tycho_rhi/metal] COMPUTE PSO ERROR: %s\n", desc);
    m_pool_pop(pool);
    return 0;
  }
  m_pool_pop(pool);

  TychoMtlComputePipeline *cp = (TychoMtlComputePipeline *)calloc(1, sizeof(TychoMtlComputePipeline));
  cp->pso = pso;
  cp->local_x = (uint32_t)(local_x > 0 ? local_x : 1);
  cp->local_y = (uint32_t)(local_y > 0 ? local_y : 1);
  cp->local_z = (uint32_t)(local_z > 0 ? local_z : 1);
  return (uint64_t)(uintptr_t)cp;
}

MOONBIT_FFI_EXPORT void tycho_mtl_compute_pipeline_destroy(uint64_t p) {
  TychoMtlComputePipeline *cp = (TychoMtlComputePipeline *)(uintptr_t)p;
  if (!cp) return;
  void *pool = m_pool_push();
  m_release(cp->pso);
  m_pool_pop(pool);
  free(cp);
}

// ---- BindlessHeap API (Metal Argument Buffers) ----

MOONBIT_FFI_EXPORT uint64_t tycho_mtl_bindless_create(uint64_t dev_p, int32_t capacity) {
  TychoMtlDevice *d = (TychoMtlDevice *)(uintptr_t)dev_p;
  if (!d) return 0;
  if (capacity <= 0) capacity = 64;
  if (capacity > TYCHO_MTL_BINDLESS_MAX) capacity = TYCHO_MTL_BINDLESS_MAX;

  void *pool = m_pool_push();
  void *ad_cls = mcls("MTLArgumentDescriptor");
  void *d0 = m_call0(ad_cls, "argumentDescriptor");
  m_call1_ulong_void(d0, "setIndex:", 0ul);
  m_call1_ulong_void(d0, "setDataType:", TYCHO_MTL_DATA_TYPE_TEXTURE);
  m_call1_ulong_void(d0, "setTextureType:", TYCHO_MTL_TEX_TYPE_2D);
  m_call1_ulong_void(d0, "setArrayLength:", (unsigned long)TYCHO_MTL_BINDLESS_MAX);
  m_call1_ulong_void(d0, "setAccess:", 0ul /* ReadOnly */);

  void *d1 = m_call0(ad_cls, "argumentDescriptor");
  m_call1_ulong_void(d1, "setIndex:", (unsigned long)TYCHO_MTL_BINDLESS_MAX);
  m_call1_ulong_void(d1, "setDataType:", TYCHO_MTL_DATA_TYPE_SAMPLER);
  m_call1_ulong_void(d1, "setArrayLength:", (unsigned long)TYCHO_MTL_BINDLESS_MAX);
  m_call1_ulong_void(d1, "setAccess:", 0ul /* ReadOnly */);

  void *arr_objs[2] = {d0, d1};
  typedef void *(*ArrWithObjsFn)(void *, void *, void **, unsigned long);
  void *ns_arr = ((ArrWithObjsFn)M.msgSend)(mcls("NSArray"), msel("arrayWithObjects:count:"), arr_objs, 2ul);
  void *enc = m_call1_ptr(d->dev, "newArgumentEncoderWithArguments:", ns_arr);
  if (!enc) {
    mtl_set_error("MTLDevice newArgumentEncoderWithArguments failed");
    m_pool_pop(pool);
    return 0;
  }
  unsigned long enc_len = m_call0_ulong(enc, "encodedLength");
  if (enc_len < 16) enc_len = 16;
  typedef void *(*NewBufFn)(void *, void *, unsigned long, unsigned long);
  void *buf = ((NewBufFn)M.msgSend)(d->dev, msel("newBufferWithLength:options:"), enc_len, TYCHO_MTL_RES_STORAGE_SHARED);
  if (!buf) {
    m_release(enc);
    mtl_set_error("Bindless argument buffer allocation failed");
    m_pool_pop(pool);
    return 0;
  }
  m_call2_ptr_ulong_void(enc, "setArgumentBuffer:offset:", buf, 0ul);
  m_pool_pop(pool);

  TychoMtlBindlessHeap *h = (TychoMtlBindlessHeap *)calloc(1, sizeof(TychoMtlBindlessHeap));
  h->dev = d;
  h->arg_encoder = enc;
  h->arg_buf = buf;
  h->capacity = capacity;
  h->textures = (void **)calloc((size_t)capacity, sizeof(void *));
  h->samplers = (void **)calloc((size_t)capacity, sizeof(void *));
  h->occupied = (uint8_t *)calloc((size_t)capacity, sizeof(uint8_t));
  return (uint64_t)(uintptr_t)h;
}

MOONBIT_FFI_EXPORT void tycho_mtl_bindless_destroy(uint64_t p) {
  TychoMtlBindlessHeap *h = (TychoMtlBindlessHeap *)(uintptr_t)p;
  if (!h) return;
  void *pool = m_pool_push();
  for (int i = 0; i < h->capacity; i++) {
    if (h->textures[i]) m_release(h->textures[i]);
    if (h->samplers[i]) m_release(h->samplers[i]);
  }
  m_release(h->arg_buf);
  m_release(h->arg_encoder);
  m_pool_pop(pool);
  free(h->textures);
  free(h->samplers);
  free(h->occupied);
  free(h);
}

MOONBIT_FFI_EXPORT int32_t tycho_mtl_bindless_register(uint64_t heap_p, uint64_t tex_p, uint64_t smp_p) {
  TychoMtlBindlessHeap *h = (TychoMtlBindlessHeap *)(uintptr_t)heap_p;
  TychoMtlTexture *t = (TychoMtlTexture *)(uintptr_t)tex_p;
  TychoMtlSampler *s = (TychoMtlSampler *)(uintptr_t)smp_p;
  if (!h || !t || !s) return -1;
  int32_t slot = -1;
  for (int32_t i = 0; i < h->capacity; i++) {
    if (!h->occupied[i]) {
      slot = i;
      break;
    }
  }
  if (slot < 0) return -1;
  void *pool = m_pool_push();
  m_call2_ptr_ulong_void(h->arg_encoder, "setArgumentBuffer:offset:", h->arg_buf, 0ul);
  m_call2_ptr_ulong_void(h->arg_encoder, "setTexture:atIndex:", t->tex, (unsigned long)slot);
  m_call2_ptr_ulong_void(h->arg_encoder, "setSamplerState:atIndex:", s->smp, (unsigned long)(TYCHO_MTL_BINDLESS_MAX + slot));
  if (h->textures[slot]) m_release(h->textures[slot]);
  if (h->samplers[slot]) m_release(h->samplers[slot]);
  h->textures[slot] = m_retain(t->tex);
  h->samplers[slot] = m_retain(s->smp);
  h->occupied[slot] = 1;
  m_pool_pop(pool);
  return slot;
}

MOONBIT_FFI_EXPORT void tycho_mtl_bindless_unregister(uint64_t heap_p, int32_t slot) {
  TychoMtlBindlessHeap *h = (TychoMtlBindlessHeap *)(uintptr_t)heap_p;
  if (!h || slot < 0 || slot >= h->capacity) return;
  void *pool = m_pool_push();
  if (h->textures[slot]) {
    m_release(h->textures[slot]);
    h->textures[slot] = NULL;
  }
  if (h->samplers[slot]) {
    m_release(h->samplers[slot]);
    h->samplers[slot] = NULL;
  }
  h->occupied[slot] = 0;
  m_pool_pop(pool);
}

// ---- Swapchain API (CAMetalLayer) ----

static void mtl_swapchain_alloc_aux(TychoMtlSwapchain *sc) {
  if (sc->depth) {
    tycho_mtl_texture_destroy((uint64_t)(uintptr_t)sc->depth);
    sc->depth = NULL;
  }
  if (sc->fallback_color) {
    tycho_mtl_texture_destroy((uint64_t)(uintptr_t)sc->fallback_color);
    sc->fallback_color = NULL;
  }
  if (sc->readback_buf) {
    m_release(sc->readback_buf);
    sc->readback_buf = NULL;
    sc->readback_bytes = 0;
  }
  if (sc->has_depth) {
    sc->depth = (TychoMtlTexture *)(uintptr_t)tycho_mtl_texture_create(
        (uint64_t)(uintptr_t)sc->dev, sc->width, sc->height, sc->depth_format, 1, 1, 1, 0, 4);
  }
  if (sc->enable_readback) {
    int32_t bpr = ((sc->width * 4) + 255) & ~255;
    int32_t total = bpr * sc->height;
    typedef void *(*NewBufFn)(void *, void *, unsigned long, unsigned long);
    sc->readback_buf = ((NewBufFn)M.msgSend)(
        sc->dev->dev, msel("newBufferWithLength:options:"), (unsigned long)total, TYCHO_MTL_RES_STORAGE_SHARED);
    sc->readback_bytes = total;
  }
}

MOONBIT_FFI_EXPORT uint64_t tycho_mtl_swapchain_create(
    uint64_t dev_p, uint64_t layer_p, int32_t width, int32_t height,
    int32_t has_depth, int32_t depth_format, int32_t enable_readback, int32_t vsync) {
  TychoMtlDevice *d = (TychoMtlDevice *)(uintptr_t)dev_p;
  void *layer = (void *)(uintptr_t)layer_p;
  if (!d || !layer || width <= 0 || height <= 0) return 0;

  void *pool = m_pool_push();
  m_call1_ptr_void(layer, "setDevice:", d->dev);
  m_call1_ulong_void(layer, "setPixelFormat:", TYCHO_MTL_PF_BGRA8_UNORM);
  m_call1_bool_void(layer, "setFramebufferOnly:", 0); // allow readback copy
  typedef void (*SetSizeFn)(void *, void *, TychoCGSize);
  TychoCGSize sz = {(double)width, (double)height};
  ((SetSizeFn)M.msgSend)(layer, msel("setDrawableSize:"), sz);
  m_call1_bool_void(layer, "setDisplaySyncEnabled:", vsync ? 1 : 0);

  TychoMtlSwapchain *sc = (TychoMtlSwapchain *)calloc(1, sizeof(TychoMtlSwapchain));
  sc->dev = d;
  sc->layer = layer;
  sc->width = width;
  sc->height = height;
  sc->has_depth = has_depth;
  sc->depth_format = depth_format;
  sc->enable_readback = enable_readback;
  mtl_swapchain_alloc_aux(sc);
  m_pool_pop(pool);
  return (uint64_t)(uintptr_t)sc;
}

MOONBIT_FFI_EXPORT void tycho_mtl_swapchain_destroy(uint64_t p) {
  TychoMtlSwapchain *sc = (TychoMtlSwapchain *)(uintptr_t)p;
  if (!sc) return;
  void *pool = m_pool_push();
  if (sc->cur_drawable) m_release(sc->cur_drawable);
  if (sc->depth) tycho_mtl_texture_destroy((uint64_t)(uintptr_t)sc->depth);
  if (sc->fallback_color) tycho_mtl_texture_destroy((uint64_t)(uintptr_t)sc->fallback_color);
  if (sc->readback_buf) m_release(sc->readback_buf);
  m_pool_pop(pool);
  free(sc);
}

MOONBIT_FFI_EXPORT int32_t tycho_mtl_swapchain_resize(uint64_t p, int32_t width, int32_t height) {
  TychoMtlSwapchain *sc = (TychoMtlSwapchain *)(uintptr_t)p;
  if (!sc || width <= 0 || height <= 0) return -1;
  void *pool = m_pool_push();
  sc->width = width;
  sc->height = height;
  typedef void (*SetSizeFn)(void *, void *, TychoCGSize);
  TychoCGSize sz = {(double)width, (double)height};
  ((SetSizeFn)M.msgSend)(sc->layer, msel("setDrawableSize:"), sz);
  mtl_swapchain_alloc_aux(sc);
  m_pool_pop(pool);
  return 0;
}

static TychoMtlTexture *mtl_swapchain_acquire_target(TychoMtlSwapchain *sc) {
  if (sc->cur_drawable) {
    m_release(sc->cur_drawable);
    sc->cur_drawable = NULL;
  }
  void *drawable = m_call0(sc->layer, "nextDrawable");
  if (drawable) {
    sc->cur_drawable = m_retain(drawable);
    void *tex = m_call0(drawable, "texture");
    sc->cur_tex_wrap.dev = sc->dev;
    sc->cur_tex_wrap.tex = tex;
    sc->cur_tex_wrap.width = (int32_t)m_call0_ulong(tex, "width");
    sc->cur_tex_wrap.height = (int32_t)m_call0_ulong(tex, "height");
    sc->cur_tex_wrap.format_code = 1; // BGRA8
    sc->cur_tex_wrap.pixel_format = TYCHO_MTL_PF_BGRA8_UNORM;
    sc->cur_tex_wrap.mip_levels = 1;
    sc->cur_tex_wrap.layers = 1;
    sc->cur_tex_wrap.samples = 1;
    sc->cur_tex_wrap.is_depth = 0;
    sc->cur_tex_wrap.is_cube = 0;
    sc->cur_tex_wrap.owns_tex = 0;
    return &sc->cur_tex_wrap;
  }
  // Headless fallback if CAMetalLayer has no display drawable available
  if (!sc->fallback_color) {
    sc->fallback_color = (TychoMtlTexture *)(uintptr_t)tycho_mtl_texture_create(
        (uint64_t)(uintptr_t)sc->dev, sc->width, sc->height, 1 /* BGRA8 */, 1, 1, 1, 0, 5);
  }
  return sc->fallback_color;
}

MOONBIT_FFI_EXPORT int32_t tycho_mtl_swapchain_readback(uint64_t p, uint8_t *out, int32_t out_len) {
  TychoMtlSwapchain *sc = (TychoMtlSwapchain *)(uintptr_t)p;
  if (!sc || !sc->readback_buf || !out) return -1;
  int32_t row_bytes = sc->width * 4;
  int32_t aligned_bpr = (row_bytes + 255) & ~255;
  if (out_len < row_bytes * sc->height) return -1;
  const uint8_t *src = (const uint8_t *)m_call0(sc->readback_buf, "contents");
  if (!src) return -1;
  for (int32_t y = 0; y < sc->height; y++) {
    memcpy(out + (size_t)y * (size_t)row_bytes, src + (size_t)y * (size_t)aligned_bpr, (size_t)row_bytes);
  }
  return 0;
}

// ---- Timestamp Pool & Fence API ----

MOONBIT_FFI_EXPORT uint64_t tycho_mtl_timestamp_pool_create(int32_t count) {
  if (count <= 0) count = 2;
  TychoMtlTimestampPool *tp = (TychoMtlTimestampPool *)calloc(1, sizeof(TychoMtlTimestampPool));
  tp->count = count;
  tp->ns = (double *)calloc((size_t)count, sizeof(double));
  return (uint64_t)(uintptr_t)tp;
}

MOONBIT_FFI_EXPORT void tycho_mtl_timestamp_pool_destroy(uint64_t p) {
  TychoMtlTimestampPool *tp = (TychoMtlTimestampPool *)(uintptr_t)p;
  if (!tp) return;
  free(tp->ns);
  free(tp);
}

MOONBIT_FFI_EXPORT void tycho_mtl_timestamp_pool_read(uint64_t p, double *out, int32_t count) {
  TychoMtlTimestampPool *tp = (TychoMtlTimestampPool *)(uintptr_t)p;
  if (!tp || !out) return;
  int32_t n = count < tp->count ? count : tp->count;
  for (int32_t i = 0; i < n; i++) out[i] = tp->ns[i];
}

MOONBIT_FFI_EXPORT uint64_t tycho_mtl_fence_create(int32_t signaled) {
  TychoMtlFence *f = (TychoMtlFence *)calloc(1, sizeof(TychoMtlFence));
  f->signaled = signaled ? 1 : 0;
  return (uint64_t)(uintptr_t)f;
}

MOONBIT_FFI_EXPORT void tycho_mtl_fence_destroy(uint64_t p) {
  TychoMtlFence *f = (TychoMtlFence *)(uintptr_t)p;
  if (!f) return;
  void *pool = m_pool_push();
  for (int i = 0; i < f->pending_count; i++) {
    m_call0_void(f->pending_cbs[i], "waitUntilCompleted");
    m_release(f->pending_cbs[i]);
  }
  m_pool_pop(pool);
  free(f);
}

MOONBIT_FFI_EXPORT void tycho_mtl_fence_wait(uint64_t p) {
  TychoMtlFence *f = (TychoMtlFence *)(uintptr_t)p;
  if (!f) return;
  void *pool = m_pool_push();
  for (int i = 0; i < f->pending_count; i++) {
    m_call0_void(f->pending_cbs[i], "waitUntilCompleted");
    m_release(f->pending_cbs[i]);
  }
  f->pending_count = 0;
  f->signaled = 1;
  m_pool_pop(pool);
}

MOONBIT_FFI_EXPORT void tycho_mtl_fence_reset(uint64_t p) {
  TychoMtlFence *f = (TychoMtlFence *)(uintptr_t)p;
  if (!f) return;
  f->signaled = 0;
}

// ---- Command Buffer API ----

MOONBIT_FFI_EXPORT uint64_t tycho_mtl_cmd_begin(uint64_t dev_p) {
  TychoMtlDevice *d = (TychoMtlDevice *)(uintptr_t)dev_p;
  if (!d) return 0;
  void *pool = m_pool_push();
  void *cb = m_call0(d->queue, "commandBuffer");
  if (!cb) {
    mtl_set_error("MTLCommandQueue commandBuffer returned nil");
    m_pool_pop(pool);
    return 0;
  }
  TychoMtlCommandBuffer *cmd = (TychoMtlCommandBuffer *)calloc(1, sizeof(TychoMtlCommandBuffer));
  cmd->dev = d;
  cmd->cb = m_retain(cb);
  m_pool_pop(pool);
  return (uint64_t)(uintptr_t)cmd;
}

static void mtl_record_timestamps_from_cb(TychoMtlCommandBuffer *cmd) {
  if (cmd->ts_count <= 0) return;
  double t0 = m_call0_double(cmd->cb, "GPUStartTime") * 1e9;
  double t1 = m_call0_double(cmd->cb, "GPUEndTime") * 1e9;
  if (t1 < t0) t1 = t0;
  for (int i = 0; i < cmd->ts_count; i++) {
    TychoMtlTimestampPool *tp = cmd->ts_pools[i];
    int32_t idx = cmd->ts_indices[i];
    if (tp && idx >= 0 && idx < tp->count) {
      tp->ns[idx] = cmd->ts_is_end[i] ? t1 : t0;
    }
  }
}

MOONBIT_FFI_EXPORT int32_t tycho_mtl_cmd_end_wait(uint64_t cmd_p) {
  TychoMtlCommandBuffer *cmd = (TychoMtlCommandBuffer *)(uintptr_t)cmd_p;
  if (!cmd) return -1;
  void *pool = m_pool_push();
  mtl_cmd_end_encoders(cmd);
  int ok = mtl_commit_and_wait(cmd->dev, cmd->cb);
  mtl_record_timestamps_from_cb(cmd);
  m_release(cmd->cb);
  m_pool_pop(pool);
  free(cmd);
  return ok ? 0 : -1;
}

MOONBIT_FFI_EXPORT int32_t tycho_mtl_cmd_submit_async(uint64_t cmd_p, uint64_t fence_p) {
  TychoMtlCommandBuffer *cmd = (TychoMtlCommandBuffer *)(uintptr_t)cmd_p;
  TychoMtlFence *f = (TychoMtlFence *)(uintptr_t)fence_p;
  if (!cmd) return -1;
  void *pool = m_pool_push();
  mtl_cmd_end_encoders(cmd);
  m_call0_void(cmd->cb, "commit");
  if (f && f->pending_count < 32) {
    f->pending_cbs[f->pending_count++] = m_retain(cmd->cb);
    f->signaled = 0;
  } else {
    m_call0_void(cmd->cb, "waitUntilCompleted");
    if (f) f->signaled = 1;
  }
  m_release(cmd->cb);
  m_pool_pop(pool);
  free(cmd);
  return 0;
}

MOONBIT_FFI_EXPORT int32_t tycho_mtl_cmd_begin_render_pass(
    uint64_t cmd_p,
    const uint64_t *color_texs, const uint64_t *resolve_texs,
    const int32_t *color_load_ops, const int32_t *color_store_ops,
    const float *clear_rgba, const int32_t *color_layers, const int32_t *color_mips,
    int32_t color_count,
    uint64_t depth_tex_p, int32_t depth_load, int32_t depth_store,
    float clear_depth, int32_t stencil_load, int32_t stencil_store, uint32_t clear_stencil,
    int32_t depth_layer, int32_t depth_mip) {
  TychoMtlCommandBuffer *cmd = (TychoMtlCommandBuffer *)(uintptr_t)cmd_p;
  if (!cmd) return -1;
  mtl_cmd_end_encoders(cmd);

  void *pool = m_pool_push();
  void *rpd = m_call0(mcls("MTLRenderPassDescriptor"), "renderPassDescriptor");
  int32_t w = 0, h = 0;

  void *cas = m_call0(rpd, "colorAttachments");
  for (int32_t i = 0; i < color_count; i++) {
    TychoMtlTexture *ct = (TychoMtlTexture *)(uintptr_t)color_texs[i];
    if (!ct) continue;
    void *ca = m_call1_ulong(cas, "objectAtIndexedSubscript:", (unsigned long)i);
    m_call1_ptr_void(ca, "setTexture:", ct->tex);
    int32_t mip = color_mips ? color_mips[i] : 0;
    int32_t layer = color_layers ? color_layers[i] : 0;
    m_call1_ulong_void(ca, "setLevel:", (unsigned long)mip);
    m_call1_ulong_void(ca, "setSlice:", (unsigned long)layer);
    // LoadOp: 0=Clear->2, 1=Load->1, 2=DontCare->0
    unsigned long la = (color_load_ops[i] == 0) ? 2ul : ((color_load_ops[i] == 1) ? 1ul : 0ul);
    m_call1_ulong_void(ca, "setLoadAction:", la);
    typedef void (*SetClearFn)(void *, void *, TychoMTLClearColor);
    TychoMTLClearColor cc = {
        (double)clear_rgba[i * 4 + 0], (double)clear_rgba[i * 4 + 1],
        (double)clear_rgba[i * 4 + 2], (double)clear_rgba[i * 4 + 3]};
    ((SetClearFn)M.msgSend)(ca, msel("setClearColor:"), cc);

    TychoMtlTexture *rt = resolve_texs ? (TychoMtlTexture *)(uintptr_t)resolve_texs[i] : NULL;
    if (rt) {
      m_call1_ptr_void(ca, "setResolveTexture:", rt->tex);
      m_call1_ulong_void(ca, "setStoreAction:", 2ul /* MultisampleResolve */);
    } else {
      unsigned long sa = (color_store_ops[i] == 0) ? 1ul /* Store */ : 0ul /* DontCare */;
      m_call1_ulong_void(ca, "setStoreAction:", sa);
    }
    if (w == 0) {
      w = ct->width >> mip;
      h = ct->height >> mip;
      if (w < 1) w = 1;
      if (h < 1) h = 1;
    }
  }

  if (depth_tex_p != 0) {
    TychoMtlTexture *dt = (TychoMtlTexture *)(uintptr_t)depth_tex_p;
    void *da = m_call0(rpd, "depthAttachment");
    m_call1_ptr_void(da, "setTexture:", dt->tex);
    m_call1_ulong_void(da, "setLevel:", (unsigned long)depth_mip);
    m_call1_ulong_void(da, "setSlice:", (unsigned long)depth_layer);
    unsigned long dla = (depth_load == 0) ? 2ul : ((depth_load == 1) ? 1ul : 0ul);
    unsigned long dsa = (depth_store == 0) ? 1ul : 0ul;
    m_call1_ulong_void(da, "setLoadAction:", dla);
    m_call1_ulong_void(da, "setStoreAction:", dsa);
    m_call1_double_void(da, "setClearDepth:", (double)clear_depth);

    if (dt->format_code == 9 /* Depth24Stencil8 / Depth32Float_Stencil8 */) {
      void *sa_att = m_call0(rpd, "stencilAttachment");
      m_call1_ptr_void(sa_att, "setTexture:", dt->tex);
      m_call1_ulong_void(sa_att, "setLevel:", (unsigned long)depth_mip);
      m_call1_ulong_void(sa_att, "setSlice:", (unsigned long)depth_layer);
      unsigned long sla = (stencil_load == 0) ? 2ul : ((stencil_load == 1) ? 1ul : 0ul);
      unsigned long ssa = (stencil_store == 0) ? 1ul : 0ul;
      m_call1_ulong_void(sa_att, "setLoadAction:", sla);
      m_call1_ulong_void(sa_att, "setStoreAction:", ssa);
      m_call1_uint_void(sa_att, "setClearStencil:", clear_stencil);
    }
    if (w == 0) {
      w = dt->width >> depth_mip;
      h = dt->height >> depth_mip;
      if (w < 1) w = 1;
      if (h < 1) h = 1;
    }
  }

  void *enc = m_call1_ptr(cmd->cb, "renderCommandEncoderWithDescriptor:", rpd);
  if (!enc) {
    mtl_set_error("MTLCommandBuffer renderCommandEncoderWithDescriptor returned nil");
    m_pool_pop(pool);
    return -1;
  }
  cmd->render_enc = m_retain(enc);
  cmd->target_w = w;
  cmd->target_h = h;
  cmd->bound_gfx = NULL;
  cmd->bound_comp = NULL;

  // Set default full-target viewport & scissor
  if (w > 0 && h > 0) {
    typedef void (*SetVpFn)(void *, void *, TychoMTLViewport);
    TychoMTLViewport vp = {0.0, 0.0, (double)w, (double)h, 0.0, 1.0};
    ((SetVpFn)M.msgSend)(cmd->render_enc, msel("setViewport:"), vp);
    typedef void (*SetScFn)(void *, void *, TychoMTLScissorRect);
    TychoMTLScissorRect sr = {0ul, 0ul, (unsigned long)w, (unsigned long)h};
    ((SetScFn)M.msgSend)(cmd->render_enc, msel("setScissorRect:"), sr);
  }
  m_pool_pop(pool);
  return 0;
}

MOONBIT_FFI_EXPORT void tycho_mtl_cmd_end_render_pass(uint64_t cmd_p) {
  TychoMtlCommandBuffer *cmd = (TychoMtlCommandBuffer *)(uintptr_t)cmd_p;
  if (!cmd) return;
  if (cmd->render_enc) {
    void *pool = m_pool_push();
    m_call0_void(cmd->render_enc, "endEncoding");
    m_release(cmd->render_enc);
    cmd->render_enc = NULL;
    m_pool_pop(pool);
  }
}

MOONBIT_FFI_EXPORT uint64_t tycho_mtl_swapchain_begin_frame(uint64_t sc_p, int32_t begin_pass,
    float r, float g, float b, float a) {
  TychoMtlSwapchain *sc = (TychoMtlSwapchain *)(uintptr_t)sc_p;
  if (!sc) return 0;
  void *pool = m_pool_push();
  TychoMtlTexture *target = mtl_swapchain_acquire_target(sc);
  if (!target) {
    mtl_set_error("CAMetalLayer failed to acquire drawable");
    m_pool_pop(pool);
    return 0;
  }
  uint64_t cmd_p = tycho_mtl_cmd_begin((uint64_t)(uintptr_t)sc->dev);
  if (!cmd_p) {
    m_pool_pop(pool);
    return 0;
  }
  TychoMtlCommandBuffer *cmd = (TychoMtlCommandBuffer *)(uintptr_t)cmd_p;
  cmd->swapchain = sc;
  if (begin_pass) {
    uint64_t ct = (uint64_t)(uintptr_t)target;
    uint64_t rt = 0;
    int32_t lo = 0, so = 0, ly = 0, mp = 0;
    float rgba[4] = {r, g, b, a};
    uint64_t dt = (uint64_t)(uintptr_t)sc->depth;
    tycho_mtl_cmd_begin_render_pass(cmd_p, &ct, &rt, &lo, &so, rgba, &ly, &mp, 1,
                                    dt, 0, 0, 1.0f, 0, 0, 0, 0, 0);
  }
  m_pool_pop(pool);
  return cmd_p;
}

MOONBIT_FFI_EXPORT int32_t tycho_mtl_cmd_begin_swapchain_pass(
    uint64_t cmd_p, uint64_t sc_p, int32_t load_op, float r, float g, float b, float a) {
  TychoMtlCommandBuffer *cmd = (TychoMtlCommandBuffer *)(uintptr_t)cmd_p;
  TychoMtlSwapchain *sc = (TychoMtlSwapchain *)(uintptr_t)sc_p;
  if (!cmd || !sc) return -1;
  TychoMtlTexture *target = sc->cur_drawable ? &sc->cur_tex_wrap : sc->fallback_color;
  if (!target) target = mtl_swapchain_acquire_target(sc);
  if (!target) return -1;
  uint64_t ct = (uint64_t)(uintptr_t)target;
  uint64_t rt = 0;
  int32_t so = 0, ly = 0, mp = 0;
  float rgba[4] = {r, g, b, a};
  uint64_t dt = (uint64_t)(uintptr_t)sc->depth;
  return tycho_mtl_cmd_begin_render_pass(cmd_p, &ct, &rt, &load_op, &so, rgba, &ly, &mp, 1,
                                         dt, 0, 0, 1.0f, 0, 0, 0, 0, 0);
}

MOONBIT_FFI_EXPORT int32_t tycho_mtl_swapchain_end_frame(uint64_t sc_p, uint64_t cmd_p) {
  TychoMtlSwapchain *sc = (TychoMtlSwapchain *)(uintptr_t)sc_p;
  TychoMtlCommandBuffer *cmd = (TychoMtlCommandBuffer *)(uintptr_t)cmd_p;
  if (!sc || !cmd) return -1;
  void *pool = m_pool_push();
  mtl_cmd_end_encoders(cmd);

  TychoMtlTexture *target = sc->cur_drawable ? &sc->cur_tex_wrap : sc->fallback_color;
  if (sc->enable_readback && sc->readback_buf && target && target->tex) {
    int32_t cw = target->width < sc->width ? target->width : sc->width;
    int32_t ch = target->height < sc->height ? target->height : sc->height;
    int32_t aligned_bpr = ((sc->width * 4) + 255) & ~255;
    int32_t total = aligned_bpr * sc->height;
    void *be = m_call0(cmd->cb, "blitCommandEncoder");
    if (be) {
      typedef void (*CopyFromTexFn)(void *, void *, void *, unsigned long, unsigned long,
                                    TychoMTLOrigin, TychoMTLSize, void *, unsigned long,
                                    unsigned long, unsigned long);
      TychoMTLOrigin orig = {0ul, 0ul, 0ul};
      TychoMTLSize sz = {(unsigned long)cw, (unsigned long)ch, 1ul};
      ((CopyFromTexFn)M.msgSend)(
          be,
          msel("copyFromTexture:sourceSlice:sourceLevel:sourceOrigin:sourceSize:toBuffer:destinationOffset:destinationBytesPerRow:destinationBytesPerImage:"),
          target->tex, 0ul, 0ul, orig, sz,
          sc->readback_buf, 0ul, (unsigned long)aligned_bpr, (unsigned long)total);
      m_call0_void(be, "endEncoding");
    }
  }
  if (sc->cur_drawable) {
    m_call1_ptr_void(cmd->cb, "presentDrawable:", sc->cur_drawable);
  }
  int ok = mtl_commit_and_wait(sc->dev, cmd->cb);
  mtl_record_timestamps_from_cb(cmd);
  if (sc->cur_drawable) {
    m_release(sc->cur_drawable);
    sc->cur_drawable = NULL;
  }
  m_release(cmd->cb);
  m_pool_pop(pool);
  free(cmd);
  return ok ? 0 : -1;
}

static int mtl_cmd_blit_impl(TychoMtlCommandBuffer *cmd, TychoMtlTexture *src, TychoMtlTexture *dst, int32_t linear) {
  if (!cmd || !src || !dst) return -1;
  mtl_cmd_end_encoders(cmd);
  void *pso = mtl_get_blit_pso(cmd->dev, dst->pixel_format);
  if (!pso) return -1;
  void *pool = m_pool_push();
  void *rpd = m_call0(mcls("MTLRenderPassDescriptor"), "renderPassDescriptor");
  void *ca0 = m_call1_ulong(m_call0(rpd, "colorAttachments"), "objectAtIndexedSubscript:", 0);
  m_call1_ptr_void(ca0, "setTexture:", dst->tex);
  m_call1_ulong_void(ca0, "setLoadAction:", 0ul /* DontCare */);
  m_call1_ulong_void(ca0, "setStoreAction:", 1ul /* Store */);
  void *enc = m_call1_ptr(cmd->cb, "renderCommandEncoderWithDescriptor:", rpd);
  if (!enc) {
    m_pool_pop(pool);
    return -1;
  }
  m_call1_ptr_void(enc, "setRenderPipelineState:", pso);
  m_call2_ptr_ulong_void(enc, "setFragmentTexture:atIndex:", src->tex, 0ul);
  m_call2_ptr_ulong_void(enc, "setFragmentSamplerState:atIndex:",
                         linear ? cmd->dev->blit_smp_linear : cmd->dev->blit_smp_nearest, 0ul);
  typedef void (*SetVpFn)(void *, void *, TychoMTLViewport);
  TychoMTLViewport vp = {0.0, 0.0, (double)dst->width, (double)dst->height, 0.0, 1.0};
  ((SetVpFn)M.msgSend)(enc, msel("setViewport:"), vp);
  typedef void (*DrawFn)(void *, void *, unsigned long, unsigned long, unsigned long);
  ((DrawFn)M.msgSend)(enc, msel("drawPrimitives:vertexStart:vertexCount:"), 3ul, 0ul, 3ul);
  m_call0_void(enc, "endEncoding");
  m_pool_pop(pool);
  return 0;
}

MOONBIT_FFI_EXPORT int32_t tycho_mtl_swapchain_present_texture(uint64_t sc_p, uint64_t tex_p) {
  TychoMtlSwapchain *sc = (TychoMtlSwapchain *)(uintptr_t)sc_p;
  TychoMtlTexture *src = (TychoMtlTexture *)(uintptr_t)tex_p;
  if (!sc || !src) return -1;
  uint64_t cmd_p = tycho_mtl_swapchain_begin_frame(sc_p, 0, 0.0f, 0.0f, 0.0f, 1.0f);
  if (!cmd_p) return -1;
  TychoMtlCommandBuffer *cmd = (TychoMtlCommandBuffer *)(uintptr_t)cmd_p;
  TychoMtlTexture *dst = sc->cur_drawable ? &sc->cur_tex_wrap : sc->fallback_color;
  if (mtl_cmd_blit_impl(cmd, src, dst, 1) != 0) {
    tycho_mtl_swapchain_end_frame(sc_p, cmd_p);
    return -1;
  }
  return tycho_mtl_swapchain_end_frame(sc_p, cmd_p);
}

// ---- Render & Compute Command Encoding ----

MOONBIT_FFI_EXPORT void tycho_mtl_cmd_bind_render_pipeline(uint64_t cmd_p, uint64_t pipe_p) {
  TychoMtlCommandBuffer *cmd = (TychoMtlCommandBuffer *)(uintptr_t)cmd_p;
  TychoMtlRenderPipeline *rp = (TychoMtlRenderPipeline *)(uintptr_t)pipe_p;
  if (!cmd || !rp || !cmd->render_enc) return;
  cmd->bound_gfx = rp;
  cmd->bound_comp = NULL;
  m_call1_ptr_void(cmd->render_enc, "setRenderPipelineState:", rp->pso);
  if (rp->dss) {
    m_call1_ptr_void(cmd->render_enc, "setDepthStencilState:", rp->dss);
  }
  m_call1_ulong_void(cmd->render_enc, "setCullMode:", rp->cull_mode);
  m_call1_ulong_void(cmd->render_enc, "setFrontFacingWinding:", rp->front_winding);
  if (rp->depth_bias_enable) {
    typedef void (*BiasFn)(void *, void *, float, float, float);
    ((BiasFn)M.msgSend)(cmd->render_enc, msel("setDepthBias:slopeScale:clamp:"),
                        rp->depth_bias_const, rp->depth_bias_slope, 0.0f);
  } else {
    typedef void (*BiasFn)(void *, void *, float, float, float);
    ((BiasFn)M.msgSend)(cmd->render_enc, msel("setDepthBias:slopeScale:clamp:"), 0.0f, 0.0f, 0.0f);
  }
  if (rp->has_stencil_ref) {
    m_call1_uint_void(cmd->render_enc, "setStencilReferenceValue:", rp->stencil_ref);
  }
}

MOONBIT_FFI_EXPORT void tycho_mtl_cmd_bind_compute_pipeline(uint64_t cmd_p, uint64_t pipe_p) {
  TychoMtlCommandBuffer *cmd = (TychoMtlCommandBuffer *)(uintptr_t)cmd_p;
  TychoMtlComputePipeline *cp = (TychoMtlComputePipeline *)(uintptr_t)pipe_p;
  if (!cmd || !cp) return;
  mtl_ensure_compute_encoder(cmd);
  if (!cmd->compute_enc) return;
  cmd->bound_comp = cp;
  cmd->bound_gfx = NULL;
  m_call1_ptr_void(cmd->compute_enc, "setComputePipelineState:", cp->pso);
}

MOONBIT_FFI_EXPORT void tycho_mtl_cmd_bind_vertex(uint64_t cmd_p, int32_t slot, uint64_t buf_p, int32_t offset) {
  TychoMtlCommandBuffer *cmd = (TychoMtlCommandBuffer *)(uintptr_t)cmd_p;
  TychoMtlBuffer *b = (TychoMtlBuffer *)(uintptr_t)buf_p;
  if (!cmd || !b || !cmd->render_enc || slot < 0 || slot >= 8) return;
  m_call3_ptr_ulong_ulong_void(cmd->render_enc, "setVertexBuffer:offset:atIndex:",
                               b->buf, (unsigned long)(offset > 0 ? offset : 0),
                               (unsigned long)(TYCHO_MTL_VERTEX_BUFFER_BASE + slot));
}

MOONBIT_FFI_EXPORT void tycho_mtl_cmd_bind_index(uint64_t cmd_p, uint64_t buf_p, int32_t is_u32, int32_t offset) {
  TychoMtlCommandBuffer *cmd = (TychoMtlCommandBuffer *)(uintptr_t)cmd_p;
  TychoMtlBuffer *b = (TychoMtlBuffer *)(uintptr_t)buf_p;
  if (!cmd || !b) return;
  cmd->idx_buf = b;
  cmd->idx_type = is_u32 ? 1ul : 0ul;
  cmd->idx_offset = offset > 0 ? offset : 0;
}

MOONBIT_FFI_EXPORT void tycho_mtl_cmd_bind_buffer(uint64_t cmd_p, int32_t binding, uint64_t buf_p, int32_t offset, int32_t is_compute) {
  TychoMtlCommandBuffer *cmd = (TychoMtlCommandBuffer *)(uintptr_t)cmd_p;
  TychoMtlBuffer *b = (TychoMtlBuffer *)(uintptr_t)buf_p;
  if (!cmd || !b || binding < 0 || binding >= 31) return;
  unsigned long off = (unsigned long)(offset > 0 ? offset : 0);
  if (is_compute) {
    mtl_ensure_compute_encoder(cmd);
    if (cmd->compute_enc) {
      m_call3_ptr_ulong_ulong_void(cmd->compute_enc, "setBuffer:offset:atIndex:", b->buf, off, (unsigned long)binding);
    }
  } else if (cmd->render_enc) {
    m_call3_ptr_ulong_ulong_void(cmd->render_enc, "setVertexBuffer:offset:atIndex:", b->buf, off, (unsigned long)binding);
    m_call3_ptr_ulong_ulong_void(cmd->render_enc, "setFragmentBuffer:offset:atIndex:", b->buf, off, (unsigned long)binding);
  }
}

MOONBIT_FFI_EXPORT void tycho_mtl_cmd_bind_texture(
    uint64_t cmd_p, int32_t binding, uint64_t tex_p, uint64_t smp_p, int32_t is_compute) {
  TychoMtlCommandBuffer *cmd = (TychoMtlCommandBuffer *)(uintptr_t)cmd_p;
  TychoMtlTexture *t = (TychoMtlTexture *)(uintptr_t)tex_p;
  TychoMtlSampler *s = (TychoMtlSampler *)(uintptr_t)smp_p;
  if (!cmd || !t || binding < 0 || binding >= 31) return;
  if (is_compute) {
    mtl_ensure_compute_encoder(cmd);
    if (cmd->compute_enc) {
      m_call2_ptr_ulong_void(cmd->compute_enc, "setTexture:atIndex:", t->tex, (unsigned long)binding);
      if (s && binding < 16) {
        m_call2_ptr_ulong_void(cmd->compute_enc, "setSamplerState:atIndex:", s->smp, (unsigned long)binding);
      }
    }
  } else if (cmd->render_enc) {
    m_call2_ptr_ulong_void(cmd->render_enc, "setVertexTexture:atIndex:", t->tex, (unsigned long)binding);
    m_call2_ptr_ulong_void(cmd->render_enc, "setFragmentTexture:atIndex:", t->tex, (unsigned long)binding);
    if (s && binding < 16) {
      m_call2_ptr_ulong_void(cmd->render_enc, "setVertexSamplerState:atIndex:", s->smp, (unsigned long)binding);
      m_call2_ptr_ulong_void(cmd->render_enc, "setFragmentSamplerState:atIndex:", s->smp, (unsigned long)binding);
    }
  }
}

MOONBIT_FFI_EXPORT void tycho_mtl_cmd_bind_bindless(uint64_t cmd_p, uint64_t heap_p, int32_t is_compute) {
  TychoMtlCommandBuffer *cmd = (TychoMtlCommandBuffer *)(uintptr_t)cmd_p;
  TychoMtlBindlessHeap *h = (TychoMtlBindlessHeap *)(uintptr_t)heap_p;
  if (!cmd || !h) return;
  if (is_compute) {
    mtl_ensure_compute_encoder(cmd);
    if (!cmd->compute_enc) return;
    typedef void (*UseResCompFn)(void *, void *, void *, unsigned long);
    for (int32_t i = 0; i < h->capacity; i++) {
      if (h->occupied[i] && h->textures[i]) {
        ((UseResCompFn)M.msgSend)(cmd->compute_enc, msel("useResource:usage:"), h->textures[i], 5ul /* Read|Sample */);
      }
    }
    m_call3_ptr_ulong_ulong_void(cmd->compute_enc, "setBuffer:offset:atIndex:", h->arg_buf, 0ul, TYCHO_MTL_BINDLESS_BUFFER_IDX);
  } else if (cmd->render_enc) {
    typedef void (*UseResRenderFn)(void *, void *, void *, unsigned long, unsigned long);
    for (int32_t i = 0; i < h->capacity; i++) {
      if (h->occupied[i] && h->textures[i]) {
        ((UseResRenderFn)M.msgSend)(cmd->render_enc, msel("useResource:usage:stages:"),
                                    h->textures[i], 5ul /* Read|Sample */, 2ul /* Fragment */);
      }
    }
    m_call3_ptr_ulong_ulong_void(cmd->render_enc, "setFragmentBuffer:offset:atIndex:", h->arg_buf, 0ul, TYCHO_MTL_BINDLESS_BUFFER_IDX);
  }
}

MOONBIT_FFI_EXPORT void tycho_mtl_cmd_set_viewport(uint64_t cmd_p, float x, float y, float w, float h) {
  TychoMtlCommandBuffer *cmd = (TychoMtlCommandBuffer *)(uintptr_t)cmd_p;
  if (!cmd || !cmd->render_enc) return;
  if (w <= 0.0f) w = 1.0f;
  if (h <= 0.0f) h = 1.0f;
  typedef void (*SetVpFn)(void *, void *, TychoMTLViewport);
  TychoMTLViewport vp = {(double)x, (double)y, (double)w, (double)h, 0.0, 1.0};
  ((SetVpFn)M.msgSend)(cmd->render_enc, msel("setViewport:"), vp);
}

MOONBIT_FFI_EXPORT void tycho_mtl_cmd_set_scissor(uint64_t cmd_p, int32_t x, int32_t y, int32_t w, int32_t h) {
  TychoMtlCommandBuffer *cmd = (TychoMtlCommandBuffer *)(uintptr_t)cmd_p;
  if (!cmd || !cmd->render_enc) return;
  // Clamp strictly inside [0, target_w] x [0, target_h] for MTL_DEBUG_LAYER=1!
  int32_t tw = cmd->target_w > 0 ? cmd->target_w : 1;
  int32_t th = cmd->target_h > 0 ? cmd->target_h : 1;
  if (x < 0) { w += x; x = 0; }
  if (y < 0) { h += y; y = 0; }
  if (x >= tw) { x = tw - 1; w = 1; }
  if (y >= th) { y = th - 1; h = 1; }
  if (w <= 0) w = 1;
  if (h <= 0) h = 1;
  if (x + w > tw) w = tw - x;
  if (y + h > th) h = th - y;
  typedef void (*SetScFn)(void *, void *, TychoMTLScissorRect);
  TychoMTLScissorRect sr = {(unsigned long)x, (unsigned long)y, (unsigned long)w, (unsigned long)h};
  ((SetScFn)M.msgSend)(cmd->render_enc, msel("setScissorRect:"), sr);
}

MOONBIT_FFI_EXPORT void tycho_mtl_cmd_set_stencil_ref(uint64_t cmd_p, int32_t ref_val) {
  TychoMtlCommandBuffer *cmd = (TychoMtlCommandBuffer *)(uintptr_t)cmd_p;
  if (!cmd || !cmd->render_enc) return;
  m_call1_uint_void(cmd->render_enc, "setStencilReferenceValue:", (uint32_t)ref_val);
}

MOONBIT_FFI_EXPORT void tycho_mtl_cmd_push_constants(
    uint64_t cmd_p, const uint8_t *data, int32_t len, int32_t is_compute) {
  TychoMtlCommandBuffer *cmd = (TychoMtlCommandBuffer *)(uintptr_t)cmd_p;
  if (!cmd || !data || len <= 0 || len > 4096) return;
  memcpy(cmd->push_data, data, (size_t)len);
  cmd->push_len = len;
  typedef void (*SetBytesFn)(void *, void *, const void *, unsigned long, unsigned long);
  if (is_compute) {
    mtl_ensure_compute_encoder(cmd);
    if (cmd->compute_enc) {
      ((SetBytesFn)M.msgSend)(cmd->compute_enc, msel("setBytes:length:atIndex:"),
                              data, (unsigned long)len, TYCHO_MTL_PUSH_BUFFER_IDX);
    }
  } else if (cmd->render_enc) {
    ((SetBytesFn)M.msgSend)(cmd->render_enc, msel("setVertexBytes:length:atIndex:"),
                            data, (unsigned long)len, TYCHO_MTL_PUSH_BUFFER_IDX);
    ((SetBytesFn)M.msgSend)(cmd->render_enc, msel("setFragmentBytes:length:atIndex:"),
                            data, (unsigned long)len, TYCHO_MTL_PUSH_BUFFER_IDX);
  }
}

MOONBIT_FFI_EXPORT void tycho_mtl_cmd_push_constants_floats(
    uint64_t cmd_p, const float *data, int32_t count, int32_t is_compute) {
  tycho_mtl_cmd_push_constants(cmd_p, (const uint8_t *)data, count * 4, is_compute);
}

MOONBIT_FFI_EXPORT void tycho_mtl_cmd_draw(
    uint64_t cmd_p, int32_t vertex_count, int32_t instance_count,
    int32_t first_vertex, int32_t first_instance) {
  TychoMtlCommandBuffer *cmd = (TychoMtlCommandBuffer *)(uintptr_t)cmd_p;
  if (!cmd || !cmd->render_enc || !cmd->bound_gfx) return;
  if (vertex_count <= 0 || instance_count <= 0) return;
  typedef void (*DrawInstFn)(void *, void *, unsigned long, unsigned long, unsigned long, unsigned long, unsigned long);
  ((DrawInstFn)M.msgSend)(
      cmd->render_enc,
      msel("drawPrimitives:vertexStart:vertexCount:instanceCount:baseInstance:"),
      cmd->bound_gfx->primitive_type,
      (unsigned long)first_vertex,
      (unsigned long)vertex_count,
      (unsigned long)instance_count,
      (unsigned long)first_instance);
}

MOONBIT_FFI_EXPORT void tycho_mtl_cmd_draw_indexed(
    uint64_t cmd_p, int32_t index_count, int32_t instance_count,
    int32_t first_index, int32_t vertex_offset, int32_t first_instance) {
  TychoMtlCommandBuffer *cmd = (TychoMtlCommandBuffer *)(uintptr_t)cmd_p;
  if (!cmd || !cmd->render_enc || !cmd->bound_gfx || !cmd->idx_buf) return;
  if (index_count <= 0 || instance_count <= 0) return;
  unsigned long elem_size = (cmd->idx_type == 1ul) ? 4ul : 2ul;
  unsigned long ib_off = (unsigned long)cmd->idx_offset + (unsigned long)first_index * elem_size;
  typedef void (*DrawIdxFn)(void *, void *, unsigned long, unsigned long, unsigned long,
                            void *, unsigned long, unsigned long, long, unsigned long);
  ((DrawIdxFn)M.msgSend)(
      cmd->render_enc,
      msel("drawIndexedPrimitives:indexCount:indexType:indexBuffer:indexBufferOffset:instanceCount:baseVertex:baseInstance:"),
      cmd->bound_gfx->primitive_type,
      (unsigned long)index_count,
      cmd->idx_type,
      cmd->idx_buf->buf,
      ib_off,
      (unsigned long)instance_count,
      (long)vertex_offset,
      (unsigned long)first_instance);
}

MOONBIT_FFI_EXPORT void tycho_mtl_cmd_draw_indirect(
    uint64_t cmd_p, uint64_t buf_p, int32_t offset, int32_t draw_count, int32_t stride) {
  TychoMtlCommandBuffer *cmd = (TychoMtlCommandBuffer *)(uintptr_t)cmd_p;
  TychoMtlBuffer *b = (TychoMtlBuffer *)(uintptr_t)buf_p;
  if (!cmd || !cmd->render_enc || !cmd->bound_gfx || !b) return;
  if (stride <= 0) stride = 16;
  typedef void (*DrawIndFn)(void *, void *, unsigned long, void *, unsigned long);
  for (int32_t i = 0; i < draw_count; i++) {
    ((DrawIndFn)M.msgSend)(
        cmd->render_enc,
        msel("drawPrimitives:indirectBuffer:indirectBufferOffset:"),
        cmd->bound_gfx->primitive_type,
        b->buf,
        (unsigned long)(offset + i * stride));
  }
}

MOONBIT_FFI_EXPORT void tycho_mtl_cmd_draw_indexed_indirect(
    uint64_t cmd_p, uint64_t buf_p, int32_t offset, int32_t draw_count, int32_t stride) {
  TychoMtlCommandBuffer *cmd = (TychoMtlCommandBuffer *)(uintptr_t)cmd_p;
  TychoMtlBuffer *b = (TychoMtlBuffer *)(uintptr_t)buf_p;
  if (!cmd || !cmd->render_enc || !cmd->bound_gfx || !cmd->idx_buf || !b) return;
  if (stride <= 0) stride = 20;
  typedef void (*DrawIdxIndFn)(void *, void *, unsigned long, unsigned long, void *, unsigned long, void *, unsigned long);
  for (int32_t i = 0; i < draw_count; i++) {
    ((DrawIdxIndFn)M.msgSend)(
        cmd->render_enc,
        msel("drawIndexedPrimitives:indexType:indexBuffer:indexBufferOffset:indirectBuffer:indirectBufferOffset:"),
        cmd->bound_gfx->primitive_type,
        cmd->idx_type,
        cmd->idx_buf->buf,
        (unsigned long)cmd->idx_offset,
        b->buf,
        (unsigned long)(offset + i * stride));
  }
}

static int32_t mtl_read_draw_count(TychoMtlBuffer *cb, int32_t count_offset, int32_t max_draws) {
  if (max_draws <= 0) return 0;
  if (!cb) return max_draws;
  if (!cb->is_private && count_offset >= 0 && count_offset + 4 <= cb->size) {
    const uint8_t *ptr = (const uint8_t *)m_call0(cb->buf, "contents");
    if (ptr) {
      uint32_t n = 0;
      memcpy(&n, ptr + count_offset, 4);
      return ((int32_t)n < max_draws) ? (int32_t)n : max_draws;
    }
  }
  return max_draws;
}

MOONBIT_FFI_EXPORT void tycho_mtl_cmd_draw_indirect_count(
    uint64_t cmd_p, uint64_t buf_p, uint64_t count_buf_p,
    int32_t offset, int32_t count_offset, int32_t max_draws, int32_t stride) {
  TychoMtlBuffer *cb = (TychoMtlBuffer *)(uintptr_t)count_buf_p;
  int32_t n = mtl_read_draw_count(cb, count_offset, max_draws);
  if (n > 0) tycho_mtl_cmd_draw_indirect(cmd_p, buf_p, offset, n, stride);
}

MOONBIT_FFI_EXPORT void tycho_mtl_cmd_draw_indexed_indirect_count(
    uint64_t cmd_p, uint64_t buf_p, uint64_t count_buf_p,
    int32_t offset, int32_t count_offset, int32_t max_draws, int32_t stride) {
  TychoMtlBuffer *cb = (TychoMtlBuffer *)(uintptr_t)count_buf_p;
  int32_t n = mtl_read_draw_count(cb, count_offset, max_draws);
  if (n > 0) tycho_mtl_cmd_draw_indexed_indirect(cmd_p, buf_p, offset, n, stride);
}

MOONBIT_FFI_EXPORT void tycho_mtl_cmd_dispatch(uint64_t cmd_p, int32_t gx, int32_t gy, int32_t gz) {
  TychoMtlCommandBuffer *cmd = (TychoMtlCommandBuffer *)(uintptr_t)cmd_p;
  if (!cmd || !cmd->compute_enc || !cmd->bound_comp) return;
  if (gx <= 0 || gy <= 0 || gz <= 0) return;
  typedef void (*DispFn)(void *, void *, TychoMTLSize, TychoMTLSize);
  TychoMTLSize grid = {(unsigned long)gx, (unsigned long)gy, (unsigned long)gz};
  TychoMTLSize tg = {(unsigned long)cmd->bound_comp->local_x, (unsigned long)cmd->bound_comp->local_y, (unsigned long)cmd->bound_comp->local_z};
  ((DispFn)M.msgSend)(cmd->compute_enc, msel("dispatchThreadgroups:threadsPerThreadgroup:"), grid, tg);
}

MOONBIT_FFI_EXPORT void tycho_mtl_cmd_dispatch_indirect(uint64_t cmd_p, uint64_t buf_p, int32_t offset) {
  TychoMtlCommandBuffer *cmd = (TychoMtlCommandBuffer *)(uintptr_t)cmd_p;
  TychoMtlBuffer *b = (TychoMtlBuffer *)(uintptr_t)buf_p;
  if (!cmd || !cmd->compute_enc || !cmd->bound_comp || !b) return;
  typedef void (*DispIndFn)(void *, void *, void *, unsigned long, TychoMTLSize);
  TychoMTLSize tg = {(unsigned long)cmd->bound_comp->local_x, (unsigned long)cmd->bound_comp->local_y, (unsigned long)cmd->bound_comp->local_z};
  ((DispIndFn)M.msgSend)(cmd->compute_enc, msel("dispatchThreadgroupsWithIndirectBuffer:indirectBufferOffset:threadsPerThreadgroup:"),
                         b->buf, (unsigned long)(offset > 0 ? offset : 0), tg);
}

MOONBIT_FFI_EXPORT void tycho_mtl_cmd_copy_buffer(uint64_t cmd_p, uint64_t src_p, uint64_t dst_p, int32_t bytes) {
  TychoMtlCommandBuffer *cmd = (TychoMtlCommandBuffer *)(uintptr_t)cmd_p;
  TychoMtlBuffer *s = (TychoMtlBuffer *)(uintptr_t)src_p;
  TychoMtlBuffer *d = (TychoMtlBuffer *)(uintptr_t)dst_p;
  if (!cmd || !s || !d || bytes <= 0) return;
  mtl_ensure_blit_encoder(cmd);
  if (!cmd->blit_enc) return;
  typedef void (*CopyBufFn)(void *, void *, void *, unsigned long, void *, unsigned long, unsigned long);
  ((CopyBufFn)M.msgSend)(cmd->blit_enc, msel("copyFromBuffer:sourceOffset:toBuffer:destinationOffset:size:"),
                         s->buf, 0ul, d->buf, 0ul, (unsigned long)bytes);
}

MOONBIT_FFI_EXPORT int32_t tycho_mtl_cmd_blit_texture(uint64_t cmd_p, uint64_t src_p, uint64_t dst_p, int32_t linear) {
  TychoMtlCommandBuffer *cmd = (TychoMtlCommandBuffer *)(uintptr_t)cmd_p;
  TychoMtlTexture *s = (TychoMtlTexture *)(uintptr_t)src_p;
  TychoMtlTexture *d = (TychoMtlTexture *)(uintptr_t)dst_p;
  return mtl_cmd_blit_impl(cmd, s, d, linear);
}

MOONBIT_FFI_EXPORT int32_t tycho_mtl_cmd_blit_to_swapchain(uint64_t cmd_p, uint64_t src_p, uint64_t sc_p) {
  TychoMtlCommandBuffer *cmd = (TychoMtlCommandBuffer *)(uintptr_t)cmd_p;
  TychoMtlTexture *s = (TychoMtlTexture *)(uintptr_t)src_p;
  TychoMtlSwapchain *sc = (TychoMtlSwapchain *)(uintptr_t)sc_p;
  if (!cmd || !s || !sc) return -1;
  TychoMtlTexture *dst = sc->cur_drawable ? &sc->cur_tex_wrap : sc->fallback_color;
  if (!dst) dst = mtl_swapchain_acquire_target(sc);
  return mtl_cmd_blit_impl(cmd, s, dst, 1);
}

MOONBIT_FFI_EXPORT void tycho_mtl_cmd_barrier(uint64_t cmd_p) {
  TychoMtlCommandBuffer *cmd = (TychoMtlCommandBuffer *)(uintptr_t)cmd_p;
  if (!cmd) return;
  if (cmd->compute_enc) {
    // MTLBarrierScopeBuffers | MTLBarrierScopeTextures = 1 | 2 = 3
    m_call1_ulong_void(cmd->compute_enc, "memoryBarrierWithScope:", 3ul);
  } else {
    // Ending any open blit/compute encoder creates a full pass-level synchronization barrier in Metal.
    if (cmd->blit_enc) mtl_cmd_end_encoders(cmd);
  }
}

MOONBIT_FFI_EXPORT void tycho_mtl_cmd_write_timestamp(uint64_t cmd_p, uint64_t pool_p, int32_t index, int32_t is_end) {
  TychoMtlCommandBuffer *cmd = (TychoMtlCommandBuffer *)(uintptr_t)cmd_p;
  TychoMtlTimestampPool *tp = (TychoMtlTimestampPool *)(uintptr_t)pool_p;
  if (!cmd || !tp || cmd->ts_count >= 8) return;
  cmd->ts_pools[cmd->ts_count] = tp;
  cmd->ts_indices[cmd->ts_count] = index;
  cmd->ts_is_end[cmd->ts_count] = is_end ? 1 : 0;
  cmd->ts_count++;
}

#else // !__APPLE__

MOONBIT_FFI_EXPORT int32_t tycho_mtl_is_available(void) { return 0; }
MOONBIT_FFI_EXPORT uint64_t tycho_mtl_device_create(int32_t validation) {
  (void)validation;
  mtl_set_error("Apple Metal is only available on macOS/iOS");
  return 0;
}
MOONBIT_FFI_EXPORT void tycho_mtl_device_destroy(uint64_t p) { (void)p; }
MOONBIT_FFI_EXPORT int32_t tycho_mtl_device_name_len(uint64_t p) { (void)p; return 0; }
MOONBIT_FFI_EXPORT void tycho_mtl_device_name_copy(uint64_t p, uint8_t *dst, int32_t cap) { (void)p; (void)dst; (void)cap; }
MOONBIT_FFI_EXPORT void tycho_mtl_device_caps(uint64_t p, int32_t *out8) { (void)p; if (out8) memset(out8, 0, 8 * sizeof(int32_t)); }
MOONBIT_FFI_EXPORT int32_t tycho_mtl_device_validation_errors(uint64_t p) { (void)p; return 0; }
MOONBIT_FFI_EXPORT void tycho_mtl_device_wait_idle(uint64_t p) { (void)p; }
MOONBIT_FFI_EXPORT int32_t tycho_mtl_device_active_allocs(uint64_t p) { (void)p; return 0; }
MOONBIT_FFI_EXPORT uint64_t tycho_mtl_device_used_bytes(uint64_t p) { (void)p; return 0; }
MOONBIT_FFI_EXPORT uint64_t tycho_mtl_buffer_create(uint64_t dev_p, int32_t size, int32_t storage_mode) { (void)dev_p; (void)size; (void)storage_mode; return 0; }
MOONBIT_FFI_EXPORT void tycho_mtl_buffer_destroy(uint64_t p) { (void)p; }
MOONBIT_FFI_EXPORT int32_t tycho_mtl_buffer_upload(uint64_t p, const uint8_t *data, int32_t offset, int32_t len) { (void)p; (void)data; (void)offset; (void)len; return -1; }
MOONBIT_FFI_EXPORT int32_t tycho_mtl_buffer_upload_floats(uint64_t p, const float *data, int32_t offset_bytes, int32_t count) { (void)p; (void)data; (void)offset_bytes; (void)count; return -1; }
MOONBIT_FFI_EXPORT int32_t tycho_mtl_buffer_download(uint64_t p, uint8_t *out, int32_t len) { (void)p; (void)out; (void)len; return -1; }
MOONBIT_FFI_EXPORT uint64_t tycho_mtl_texture_create(uint64_t dev_p, int32_t width, int32_t height, int32_t fmt_code, int32_t mip_levels, int32_t layers, int32_t samples, int32_t is_cube, int32_t usage_bits) {
  (void)dev_p; (void)width; (void)height; (void)fmt_code; (void)mip_levels; (void)layers; (void)samples; (void)is_cube; (void)usage_bits; return 0;
}
MOONBIT_FFI_EXPORT void tycho_mtl_texture_destroy(uint64_t p) { (void)p; }
MOONBIT_FFI_EXPORT int32_t tycho_mtl_texture_upload_region(uint64_t tex_p, int32_t x, int32_t y, int32_t w, int32_t h, int32_t layer, int32_t mip, const uint8_t *data, int32_t data_len) {
  (void)tex_p; (void)x; (void)y; (void)w; (void)h; (void)layer; (void)mip; (void)data; (void)data_len; return -1;
}
MOONBIT_FFI_EXPORT int32_t tycho_mtl_texture_generate_mipmaps(uint64_t tex_p) { (void)tex_p; return -1; }
MOONBIT_FFI_EXPORT int32_t tycho_mtl_texture_readback(uint64_t tex_p, int32_t mip, int32_t layer, uint8_t *out, int32_t out_len) {
  (void)tex_p; (void)mip; (void)layer; (void)out; (void)out_len; return -1;
}
MOONBIT_FFI_EXPORT uint64_t tycho_mtl_sampler_create(uint64_t dev_p, int32_t min_linear, int32_t mag_linear, int32_t mip_linear, int32_t addr_u, int32_t addr_v, int32_t addr_w, int32_t border_color, float max_aniso, float min_lod, float max_lod, int32_t compare_op) {
  (void)dev_p; (void)min_linear; (void)mag_linear; (void)mip_linear; (void)addr_u; (void)addr_v; (void)addr_w; (void)border_color; (void)max_aniso; (void)min_lod; (void)max_lod; (void)compare_op; return 0;
}
MOONBIT_FFI_EXPORT void tycho_mtl_sampler_destroy(uint64_t p) { (void)p; }
MOONBIT_FFI_EXPORT uint64_t tycho_mtl_render_pipeline_create(uint64_t dev_p, const uint32_t *vs_words, int32_t vs_word_count, const uint32_t *fs_words, int32_t fs_word_count, const uint8_t *vs_entry_bytes, int32_t vs_entry_len, const uint8_t *fs_entry_bytes, int32_t fs_entry_len, const int32_t *state, int32_t state_len, float bias_const, float bias_slope, const int32_t *color_formats, int32_t color_count, const int32_t *blend_params, int32_t blend_count, const int32_t *vtx_layouts, int32_t vtx_layout_count, const int32_t *vtx_attrs, int32_t vtx_attr_count) {
  (void)dev_p; (void)vs_words; (void)vs_word_count; (void)fs_words; (void)fs_word_count; (void)vs_entry_bytes; (void)vs_entry_len; (void)fs_entry_bytes; (void)fs_entry_len; (void)state; (void)state_len; (void)bias_const; (void)bias_slope; (void)color_formats; (void)color_count; (void)blend_params; (void)blend_count; (void)vtx_layouts; (void)vtx_layout_count; (void)vtx_attrs; (void)vtx_attr_count; return 0;
}
MOONBIT_FFI_EXPORT void tycho_mtl_render_pipeline_destroy(uint64_t p) { (void)p; }
MOONBIT_FFI_EXPORT uint64_t tycho_mtl_compute_pipeline_create(uint64_t dev_p, const uint32_t *cs_words, int32_t cs_word_count, int32_t local_x, int32_t local_y, int32_t local_z) {
  (void)dev_p; (void)cs_words; (void)cs_word_count; (void)local_x; (void)local_y; (void)local_z; return 0;
}
MOONBIT_FFI_EXPORT void tycho_mtl_compute_pipeline_destroy(uint64_t p) { (void)p; }
MOONBIT_FFI_EXPORT uint64_t tycho_mtl_bindless_create(uint64_t dev_p, int32_t capacity) { (void)dev_p; (void)capacity; return 0; }
MOONBIT_FFI_EXPORT void tycho_mtl_bindless_destroy(uint64_t p) { (void)p; }
MOONBIT_FFI_EXPORT int32_t tycho_mtl_bindless_register(uint64_t heap_p, uint64_t tex_p, uint64_t smp_p) { (void)heap_p; (void)tex_p; (void)smp_p; return -1; }
MOONBIT_FFI_EXPORT void tycho_mtl_bindless_unregister(uint64_t heap_p, int32_t slot) { (void)heap_p; (void)slot; }
MOONBIT_FFI_EXPORT uint64_t tycho_mtl_swapchain_create(uint64_t dev_p, uint64_t layer_p, int32_t width, int32_t height, int32_t has_depth, int32_t depth_format, int32_t enable_readback, int32_t vsync) {
  (void)dev_p; (void)layer_p; (void)width; (void)height; (void)has_depth; (void)depth_format; (void)enable_readback; (void)vsync; return 0;
}
MOONBIT_FFI_EXPORT void tycho_mtl_swapchain_destroy(uint64_t p) { (void)p; }
MOONBIT_FFI_EXPORT int32_t tycho_mtl_swapchain_resize(uint64_t p, int32_t width, int32_t height) { (void)p; (void)width; (void)height; return -1; }
MOONBIT_FFI_EXPORT int32_t tycho_mtl_swapchain_readback(uint64_t p, uint8_t *out, int32_t out_len) { (void)p; (void)out; (void)out_len; return -1; }
MOONBIT_FFI_EXPORT uint64_t tycho_mtl_timestamp_pool_create(int32_t count) { (void)count; return 0; }
MOONBIT_FFI_EXPORT void tycho_mtl_timestamp_pool_destroy(uint64_t p) { (void)p; }
MOONBIT_FFI_EXPORT void tycho_mtl_timestamp_pool_read(uint64_t p, double *out, int32_t count) { (void)p; (void)out; (void)count; }
MOONBIT_FFI_EXPORT uint64_t tycho_mtl_fence_create(int32_t signaled) { (void)signaled; return 0; }
MOONBIT_FFI_EXPORT void tycho_mtl_fence_destroy(uint64_t p) { (void)p; }
MOONBIT_FFI_EXPORT void tycho_mtl_fence_wait(uint64_t p) { (void)p; }
MOONBIT_FFI_EXPORT void tycho_mtl_fence_reset(uint64_t p) { (void)p; }
MOONBIT_FFI_EXPORT uint64_t tycho_mtl_cmd_begin(uint64_t dev_p) { (void)dev_p; return 0; }
MOONBIT_FFI_EXPORT int32_t tycho_mtl_cmd_end_wait(uint64_t cmd_p) { (void)cmd_p; return -1; }
MOONBIT_FFI_EXPORT int32_t tycho_mtl_cmd_submit_async(uint64_t cmd_p, uint64_t fence_p) { (void)cmd_p; (void)fence_p; return -1; }
MOONBIT_FFI_EXPORT int32_t tycho_mtl_cmd_begin_render_pass(uint64_t cmd_p, const uint64_t *color_texs, const uint64_t *resolve_texs, const int32_t *color_load_ops, const int32_t *color_store_ops, const float *clear_rgba, const int32_t *color_layers, const int32_t *color_mips, int32_t color_count, uint64_t depth_tex_p, int32_t depth_load, int32_t depth_store, float clear_depth, int32_t stencil_load, int32_t stencil_store, uint32_t clear_stencil, int32_t depth_layer, int32_t depth_mip) {
  (void)cmd_p; (void)color_texs; (void)resolve_texs; (void)color_load_ops; (void)color_store_ops; (void)clear_rgba; (void)color_layers; (void)color_mips; (void)color_count; (void)depth_tex_p; (void)depth_load; (void)depth_store; (void)clear_depth; (void)stencil_load; (void)stencil_store; (void)clear_stencil; (void)depth_layer; (void)depth_mip; return -1;
}
MOONBIT_FFI_EXPORT void tycho_mtl_cmd_end_render_pass(uint64_t cmd_p) { (void)cmd_p; }
MOONBIT_FFI_EXPORT uint64_t tycho_mtl_swapchain_begin_frame(uint64_t sc_p, int32_t begin_pass, float r, float g, float b, float a) { (void)sc_p; (void)begin_pass; (void)r; (void)g; (void)b; (void)a; return 0; }
MOONBIT_FFI_EXPORT int32_t tycho_mtl_cmd_begin_swapchain_pass(uint64_t cmd_p, uint64_t sc_p, int32_t load_op, float r, float g, float b, float a) { (void)cmd_p; (void)sc_p; (void)load_op; (void)r; (void)g; (void)b; (void)a; return -1; }
MOONBIT_FFI_EXPORT int32_t tycho_mtl_swapchain_end_frame(uint64_t sc_p, uint64_t cmd_p) { (void)sc_p; (void)cmd_p; return -1; }
MOONBIT_FFI_EXPORT int32_t tycho_mtl_swapchain_present_texture(uint64_t sc_p, uint64_t tex_p) { (void)sc_p; (void)tex_p; return -1; }
MOONBIT_FFI_EXPORT void tycho_mtl_cmd_bind_render_pipeline(uint64_t cmd_p, uint64_t pipe_p) { (void)cmd_p; (void)pipe_p; }
MOONBIT_FFI_EXPORT void tycho_mtl_cmd_bind_compute_pipeline(uint64_t cmd_p, uint64_t pipe_p) { (void)cmd_p; (void)pipe_p; }
MOONBIT_FFI_EXPORT void tycho_mtl_cmd_bind_vertex(uint64_t cmd_p, int32_t slot, uint64_t buf_p, int32_t offset) { (void)cmd_p; (void)slot; (void)buf_p; (void)offset; }
MOONBIT_FFI_EXPORT void tycho_mtl_cmd_bind_index(uint64_t cmd_p, uint64_t buf_p, int32_t is_u32, int32_t offset) { (void)cmd_p; (void)buf_p; (void)is_u32; (void)offset; }
MOONBIT_FFI_EXPORT void tycho_mtl_cmd_bind_buffer(uint64_t cmd_p, int32_t binding, uint64_t buf_p, int32_t offset, int32_t is_compute) { (void)cmd_p; (void)binding; (void)buf_p; (void)offset; (void)is_compute; }
MOONBIT_FFI_EXPORT void tycho_mtl_cmd_bind_texture(uint64_t cmd_p, int32_t binding, uint64_t tex_p, uint64_t smp_p, int32_t is_compute) { (void)cmd_p; (void)binding; (void)tex_p; (void)smp_p; (void)is_compute; }
MOONBIT_FFI_EXPORT void tycho_mtl_cmd_bind_bindless(uint64_t cmd_p, uint64_t heap_p, int32_t is_compute) { (void)cmd_p; (void)heap_p; (void)is_compute; }
MOONBIT_FFI_EXPORT void tycho_mtl_cmd_set_viewport(uint64_t cmd_p, float x, float y, float w, float h) { (void)cmd_p; (void)x; (void)y; (void)w; (void)h; }
MOONBIT_FFI_EXPORT void tycho_mtl_cmd_set_scissor(uint64_t cmd_p, int32_t x, int32_t y, int32_t w, int32_t h) { (void)cmd_p; (void)x; (void)y; (void)w; (void)h; }
MOONBIT_FFI_EXPORT void tycho_mtl_cmd_set_stencil_ref(uint64_t cmd_p, int32_t ref_val) { (void)cmd_p; (void)ref_val; }
MOONBIT_FFI_EXPORT void tycho_mtl_cmd_push_constants(uint64_t cmd_p, const uint8_t *data, int32_t len, int32_t is_compute) { (void)cmd_p; (void)data; (void)len; (void)is_compute; }
MOONBIT_FFI_EXPORT void tycho_mtl_cmd_push_constants_floats(uint64_t cmd_p, const float *data, int32_t count, int32_t is_compute) { (void)cmd_p; (void)data; (void)count; (void)is_compute; }
MOONBIT_FFI_EXPORT void tycho_mtl_cmd_draw(uint64_t cmd_p, int32_t vertex_count, int32_t instance_count, int32_t first_vertex, int32_t first_instance) { (void)cmd_p; (void)vertex_count; (void)instance_count; (void)first_vertex; (void)first_instance; }
MOONBIT_FFI_EXPORT void tycho_mtl_cmd_draw_indexed(uint64_t cmd_p, int32_t index_count, int32_t instance_count, int32_t first_index, int32_t vertex_offset, int32_t first_instance) { (void)cmd_p; (void)index_count; (void)instance_count; (void)first_index; (void)vertex_offset; (void)first_instance; }
MOONBIT_FFI_EXPORT void tycho_mtl_cmd_draw_indirect(uint64_t cmd_p, uint64_t buf_p, int32_t offset, int32_t draw_count, int32_t stride) { (void)cmd_p; (void)buf_p; (void)offset; (void)draw_count; (void)stride; }
MOONBIT_FFI_EXPORT void tycho_mtl_cmd_draw_indexed_indirect(uint64_t cmd_p, uint64_t buf_p, int32_t offset, int32_t draw_count, int32_t stride) { (void)cmd_p; (void)buf_p; (void)offset; (void)draw_count; (void)stride; }
MOONBIT_FFI_EXPORT void tycho_mtl_cmd_draw_indirect_count(uint64_t cmd_p, uint64_t buf_p, uint64_t count_buf_p, int32_t offset, int32_t count_offset, int32_t max_draws, int32_t stride) { (void)cmd_p; (void)buf_p; (void)count_buf_p; (void)offset; (void)count_offset; (void)max_draws; (void)stride; }
MOONBIT_FFI_EXPORT void tycho_mtl_cmd_draw_indexed_indirect_count(uint64_t cmd_p, uint64_t buf_p, uint64_t count_buf_p, int32_t offset, int32_t count_offset, int32_t max_draws, int32_t stride) { (void)cmd_p; (void)buf_p; (void)count_buf_p; (void)offset; (void)count_offset; (void)max_draws; (void)stride; }
MOONBIT_FFI_EXPORT void tycho_mtl_cmd_dispatch(uint64_t cmd_p, int32_t gx, int32_t gy, int32_t gz) { (void)cmd_p; (void)gx; (void)gy; (void)gz; }
MOONBIT_FFI_EXPORT void tycho_mtl_cmd_dispatch_indirect(uint64_t cmd_p, uint64_t buf_p, int32_t offset) { (void)cmd_p; (void)buf_p; (void)offset; }
MOONBIT_FFI_EXPORT void tycho_mtl_cmd_copy_buffer(uint64_t cmd_p, uint64_t src_p, uint64_t dst_p, int32_t bytes) { (void)cmd_p; (void)src_p; (void)dst_p; (void)bytes; }
MOONBIT_FFI_EXPORT int32_t tycho_mtl_cmd_blit_texture(uint64_t cmd_p, uint64_t src_p, uint64_t dst_p, int32_t linear) { (void)cmd_p; (void)src_p; (void)dst_p; (void)linear; return -1; }
MOONBIT_FFI_EXPORT int32_t tycho_mtl_cmd_blit_to_swapchain(uint64_t cmd_p, uint64_t src_p, uint64_t sc_p) { (void)cmd_p; (void)src_p; (void)sc_p; return -1; }
MOONBIT_FFI_EXPORT void tycho_mtl_cmd_barrier(uint64_t cmd_p) { (void)cmd_p; }
MOONBIT_FFI_EXPORT void tycho_mtl_cmd_write_timestamp(uint64_t cmd_p, uint64_t pool_p, int32_t index, int32_t is_end) { (void)cmd_p; (void)pool_p; (void)index; (void)is_end; }

#endif
