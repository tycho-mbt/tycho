// Pure-MoonBit WGSL `@group(0)` binding reflector.
//
// Parses resource declarations (`@group(0) @binding(N) var...`) from WGSL
// source text (both hand-written and `naga`-generated) so `WgpuNativeDriver`
// can build exact explicit `WGPUBindGroupLayout` descriptors (supporting both
// group-1 bindless heaps and dead-code-eliminated bindings without auto-layout
// mismatches) and auto-reflect compute pipelines.

///|
/// Reflected `@group(0)` binding descriptor matching `wgpu_stub.c` codes:
/// `kind`: 0=Uniform, 1=ReadOnlyStorage, 2=Storage, 3=FilteringSampler,
/// 4=NonFilteringSampler, 5=ComparisonSampler, 6=TextureFloat, 7=TextureDepth,
/// 8=StorageTextureWriteOnly, 9=StorageTextureReadWrite, 10=TextureUnfilterableFloat.
/// `visibility`: bitmask 1=Vertex, 2=Fragment, 4=Compute.
/// `extra`: view dimension (0=2D, 1=2DArray, 2=Cube) or storage TextureFormat code.
pub(all) struct WgslBinding {
  binding : Int
  kind : Int
  visibility : Int
  extra : Int
}

fn strip_wgsl_comments(src : String) -> String {
  let n = src.length()
  let buf = StringBuilder()
  let mut i = 0
  while i < n {
    let ch = src[i].to_int()
    if ch == 47 && i + 1 < n {
      let next = src[i + 1].to_int()
      if next == 47 {
        // Line comment `//`
        i = i + 2
        while i < n && src[i].to_int() != 10 {
          i = i + 1
        }
        continue
      } else if next == 42 {
        // Block comment `/* ... */`
        i = i + 2
        while i + 1 < n && !(src[i].to_int() == 42 && src[i + 1].to_int() == 47) {
          i = i + 1
        }
        if i + 1 < n {
          i = i + 2
        }
        buf.write_char(' ')
        continue
      }
    }
    buf.write_char(Int::unsafe_to_char(ch))
    i = i + 1
  }
  buf.to_string()
}

fn is_ws(c : Int) -> Bool {
  c == 32 || c == 9 || c == 10 || c == 13
}

fn is_ident_char(c : Int) -> Bool {
  (c >= 97 && c <= 122) ||
  (c >= 65 && c <= 90) ||
  (c >= 48 && c <= 57) ||
  c == 95
}

fn skip_ws(s : String, start : Int) -> Int {
  let n = s.length()
  let mut i = start
  while i < n && is_ws(s[i].to_int()) {
    i = i + 1
  }
  i
}

fn read_ident(s : String, start : Int) -> (String, Int) {
  let n = s.length()
  let mut i = start
  let buf = StringBuilder()
  while i < n && is_ident_char(s[i].to_int()) {
    buf.write_char(Int::unsafe_to_char(s[i].to_int()))
    i = i + 1
  }
  (buf.to_string(), i)
}

fn read_uint_in_parens(s : String, start : Int) -> (Int, Int) {
  let n = s.length()
  let mut i = skip_ws(s, start)
  if i >= n || s[i].to_int() != 40 {
    return (-1, start)
  }
  i = skip_ws(s, i + 1)
  let mut val = 0
  let mut any = false
  while i < n && s[i].to_int() >= 48 && s[i].to_int() <= 57 {
    val = val * 10 + (s[i].to_int() - 48)
    any = true
    i = i + 1
  }
  // Skip optional `u` / `i` suffix and whitespace up to `)`
  while i < n && s[i].to_int() != 41 {
    i = i + 1
  }
  if i < n && s[i].to_int() == 41 {
    i = i + 1
  }
  if any { (val, i) } else { (-1, start) }
}

fn read_until_char(s : String, start : Int, stop : Int) -> (String, Int) {
  let n = s.length()
  let mut i = start
  let buf = StringBuilder()
  while i < n && s[i].to_int() != stop {
    buf.write_char(Int::unsafe_to_char(s[i].to_int()))
    i = i + 1
  }
  (buf.to_string(), i)
}

fn str_contains(haystack : String, needle : String) -> Bool {
  let hn = haystack.length()
  let nn = needle.length()
  if nn == 0 {
    return true
  }
  if nn > hn {
    return false
  }
  for i = 0; i <= hn - nn; i = i + 1 {
    let mut ok = true
    for j = 0; j < nn; j = j + 1 {
      if haystack[i + j] != needle[j] {
        ok = false
        break
      }
    }
    if ok {
      return true
    }
  }
  false
}

fn storage_format_code(type_str : String) -> Int {
  if str_contains(type_str, "rgba16float") {
    4
  } else if str_contains(type_str, "rgba32float") {
    7
  } else if str_contains(type_str, "bgra8unorm") {
    1
  } else {
    0
  }
}

fn classify_wgsl_binding(
  addr : String,
  type_str : String,
) -> (Int, Int) {
  if str_contains(addr, "uniform") {
    return (0, 0)
  }
  if str_contains(addr, "storage") {
    if str_contains(addr, "read_write") {
      return (2, 0)
    } else {
      return (1, 0)
    }
  }
  if str_contains(type_str, "sampler_comparison") {
    return (5, 0)
  }
  if str_contains(type_str, "sampler") {
    return (3, 0)
  }
  if str_contains(type_str, "texture_storage_2d") {
    let fmt = storage_format_code(type_str)
    let kind = if str_contains(type_str, "read_write") { 9 } else { 8 }
    return (kind, fmt)
  }
  if str_contains(type_str, "texture_depth_cube") {
    return (7, 2)
  }
  if str_contains(type_str, "texture_depth_2d_array") {
    return (7, 1)
  }
  if str_contains(type_str, "texture_depth_2d") {
    return (7, 0)
  }
  if str_contains(type_str, "texture_cube") {
    return (6, 2)
  }
  if str_contains(type_str, "texture_2d_array") {
    return (6, 1)
  }
  if str_contains(type_str, "texture_2d") {
    return (6, 0)
  }
  (0, 0)
}

///|
/// Reflects all `@group(0) @binding(B)` resource declarations from a single
/// WGSL shader stage (`visibility`: 1=Vertex, 2=Fragment, 4=Compute).
pub fn reflect_wgsl_stage(wgsl : String, visibility : Int) -> Array[WgslBinding] {
  let clean = strip_wgsl_comments(wgsl)
  let n = clean.length()
  let out : Array[WgslBinding] = []
  let mut i = 0
  while i < n {
    if clean[i].to_int() != 64 {
      i = i + 1
      continue
    }
    let mut group = -1
    let mut binding = -1
    let mut cur = i
    // Consume consecutive `@group(...)` / `@binding(...)` attributes.
    while cur < n {
      cur = skip_ws(clean, cur)
      if cur >= n || clean[cur].to_int() != 64 {
        break
      }
      let (attr, after_attr) = read_ident(clean, cur + 1)
      if attr == "group" {
        let (v, next) = read_uint_in_parens(clean, after_attr)
        if v >= 0 {
          group = v
          cur = next
          continue
        }
      } else if attr == "binding" {
        let (v, next) = read_uint_in_parens(clean, after_attr)
        if v >= 0 {
          binding = v
          cur = next
          continue
        }
      }
      break
    }
    if group == 0 && binding >= 0 {
      cur = skip_ws(clean, cur)
      let (kw, after_kw) = read_ident(clean, cur)
      if kw == "var" {
        cur = skip_ws(clean, after_kw)
        let mut addr = ""
        if cur < n && clean[cur].to_int() == 60 {
          // `<uniform>` or `<storage, read_write>`
          let (a, after_a) = read_until_char(clean, cur + 1, 62)
          addr = a
          cur = if after_a < n { after_a + 1 } else { after_a }
        }
        cur = skip_ws(clean, cur)
        let (_name, after_name) = read_ident(clean, cur)
        cur = skip_ws(clean, after_name)
        let mut type_str = ""
        if cur < n && clean[cur].to_int() == 58 {
          // `: type;`
          let (t, after_t) = read_until_char(clean, cur + 1, 59)
          type_str = t
          cur = if after_t < n { after_t + 1 } else { after_t }
        }
        let (kind, extra) = classify_wgsl_binding(addr, type_str)
        out.push({ binding, kind, visibility, extra })
        i = cur
        continue
      }
    }
    i = if cur > i { cur } else { i + 1 }
  }
  out
}

///|
/// Merges reflected `@group(0)` bindings across vertex and fragment (or compute)
/// stages, OR-ing visibility bitmasks when both stages share a binding slot and
/// returning the list sorted by binding index.
pub fn merge_wgsl_bindings(
  a : Array[WgslBinding],
  b : Array[WgslBinding],
) -> Array[WgslBinding] {
  let merged : Array[WgslBinding] = []
  let add = fn(entry : WgslBinding) {
    for i = 0; i < merged.length(); i = i + 1 {
      if merged[i].binding == entry.binding {
        let prev = merged[i]
        // Prefer ReadWrite storage (2) over ReadOnlyStorage (1) if stages differ.
        let kind = if prev.kind == 2 || entry.kind == 2 { 2 } else { prev.kind }
        merged[i] = {
          binding: prev.binding,
          kind,
          visibility: prev.visibility | entry.visibility,
          extra: prev.extra,
        }
        return
      }
    }
    merged.push(entry)
  }
  for e in a {
    add(e)
  }
  for e in b {
    add(e)
  }
  merged.sort_by(fn(x, y) { x.binding - y.binding })
  merged
}

///|
/// Returns `true` when the WGSL source declares any `@group(1)` resource
/// (used to detect bindless shaders automatically).
pub fn wgsl_uses_group1(wgsl : String) -> Bool {
  let clean = strip_wgsl_comments(wgsl)
  str_contains(clean, "@group(1)")
}

///|
/// Finds the entry-point function name following `@compute` in a compute WGSL
/// shader, defaulting to `"main"`.
pub fn wgsl_compute_entry_point(wgsl : String) -> String {
  let clean = strip_wgsl_comments(wgsl)
  let n = clean.length()
  let mut i = 0
  while i < n {
    if clean[i].to_int() == 64 {
      let (attr, after) = read_ident(clean, i + 1)
      if attr == "compute" {
        // Scan forward for `fn <name>`
        let mut j = after
        while j < n {
          j = skip_ws(clean, j)
          if j >= n {
            break
          }
          if clean[j].to_int() == 64 {
            // Skip sibling attribute like `@workgroup_size(64, 1, 1)`
            let (_a2, k0) = read_ident(clean, j + 1)
            let mut k = k0
            k = skip_ws(clean, k)
            if k < n && clean[k].to_int() == 40 {
              while k < n && clean[k].to_int() != 41 {
                k = k + 1
              }
              if k < n {
                k = k + 1
              }
            }
            j = k
            continue
          }
          let (kw, after_kw) = read_ident(clean, j)
          if kw == "fn" {
            let (fn_name, _) = read_ident(clean, skip_ws(clean, after_kw))
            if fn_name != "" {
              return fn_name
            }
            break
          }
          j = if after_kw > j { after_kw } else { j + 1 }
        }
      }
    }
    i = i + 1
  }
  "main"
}
