// Pond world data — ported from the reference `src/scene/PondData.ts`.
//
// The pond is fully procedural: an analytic floor height function (broad
// channels, sandy shoals, a noisy shoreline), a deterministic lily-pad layout
// and a 512² "pond map" texture (R floor height, G rock foam, B pad mask,
// A rock contact AO) shared by the water shader and the floor lighting.

///|
pub const WORLD_SIZE : Float = (120.0 : Float)

///|
pub const HALF_WORLD : Float = (60.0 : Float)

///|
pub const POND_MAP_SIZE : Int = 512

///|
pub const WATER_LEVEL : Float = (0.0 : Float)

///|
pub struct LilyPad {
  id : Int
  x : Float
  z : Float
  radius : Float
  rotation : Float
  has_flower : Bool
  flower_pink : Bool
  is_home : Bool
  home_color : Int
  phase : Float
}

///|
pub struct Shoal {
  x : Float
  z : Float
  radius : Float
  peak : Float
}

///|
let pond_shoals : Array[Shoal] = [
  { x: -(10.5 : Float), z: -(1.5 : Float), radius: (7.4 : Float), peak: -(0.22 : Float) },
  { x: (11.2 : Float), z: -(5.5 : Float), radius: (6.8 : Float), peak: -(0.35 : Float) },
  { x: -(2.0 : Float), z: -(21.0 : Float), radius: (8.6 : Float), peak: (0.42 : Float) },
  { x: -(24.5 : Float), z: (14.5 : Float), radius: (8.0 : Float), peak: (0.35 : Float) },
  { x: (23.0 : Float), z: (15.5 : Float), radius: (7.5 : Float), peak: (0.18 : Float) },
  { x: (24.5 : Float), z: -(20.5 : Float), radius: (6.8 : Float), peak: -(0.28 : Float) },
  { x: -(24.0 : Float), z: -(18.0 : Float), radius: (7.0 : Float), peak: -(0.32 : Float) },
  { x: (2.5 : Float), z: (22.5 : Float), radius: (6.6 : Float), peak: -(0.4 : Float) },
]

///|
pub fn hash2(ix : Float, iz : Float) -> Float {
  let n = @tmath.sin(ix * (127.1 : Float) + iz * (311.7 : Float)) * (43758.5453123 : Float)
  n - n.floor()
}

///|
/// Smooth 2D value noise in [0, 1].
pub fn noise2d(x : Float, z : Float) -> Float {
  let ix = x.floor()
  let iz = z.floor()
  let fx = x - ix
  let fz = z - iz
  let ux = fx * fx * ((3.0 : Float) - (2.0 : Float) * fx)
  let uz = fz * fz * ((3.0 : Float) - (2.0 : Float) * fz)
  let a = hash2(ix, iz)
  let b = hash2(ix + (1.0 : Float), iz)
  let c = hash2(ix, iz + (1.0 : Float))
  let d = hash2(ix + (1.0 : Float), iz + (1.0 : Float))
  a + (b - a) * ux + (c - a) * uz + (a - b - c + d) * ux * uz
}

///|
/// Multi-octave fractal Brownian motion in [-1, 1].
pub fn fbm2d(x : Float, z : Float, octaves : Int) -> Float {
  let mut value = (0.0 : Float)
  let mut amp = (0.5 : Float)
  let mut freq = (1.0 : Float)
  let mut norm = (0.0 : Float)
  for k = 0; k < octaves; k = k + 1 {
    let _ = k
    value = value + (noise2d(x * freq, z * freq) * (2.0 : Float) - (1.0 : Float)) * amp
    norm = norm + amp
    amp = amp * (0.5 : Float)
    freq = freq * (2.04 : Float)
  }
  value / norm
}

///|
/// Organic shoreline radius at angle theta around the pond centre.
pub fn pond_shore_radius(angle : Float) -> Float {
  (43.5 : Float) +
  (4.2 : Float) * @tmath.sin(angle * (2.0 : Float) + (0.5 : Float)) +
  (2.8 : Float) * @tmath.cos(angle * (3.0 : Float) - (0.8 : Float)) +
  (1.7 : Float) * @tmath.sin(angle * (5.0 : Float) + (1.2 : Float)) +
  (1.1 : Float) * @tmath.cos(angle * (4.0 : Float) + (2.4 : Float))
}

///|
/// Exact pond floor height at (x, z). y = 0 is the water surface: negative is
/// underwater, positive is the grassy/sandy bank.
pub fn sample_floor_height(x : Float, z : Float) -> Float {
  let r = @tmath.sqrt(x * x + z * z)
  let angle = @tmath.atan2(z, x)
  let shore_r = pond_shore_radius(angle)
  let radial = r / shore_r

  let shallow_shelf = @tmath.smoothstep((1.06 : Float), (0.64 : Float), radial)
  let gentle_center = @tmath.smoothstep((0.86 : Float), (0.14 : Float), radial)
  let mut h = -(0.06 : Float) - shallow_shelf * (0.96 : Float) - gentle_center * (0.72 : Float)

  let broad_undulation = fbm2d(x * (0.026 : Float) + (7.4 : Float), z * (0.026 : Float) - (4.8 : Float), 2)
  h = h + broad_undulation * (0.36 : Float)

  let ch1_center_z = -(6.8 : Float) + @tmath.sin(x * (0.075 : Float) + (0.35 : Float)) * (4.2 : Float)
  let ch1_dist = @tmath.abs_f(z - ch1_center_z)
  let ch1_band = @tmath.exp(-(ch1_dist * ch1_dist) / (72.0 : Float)) *
    @tmath.smoothstep((0.98 : Float), (0.36 : Float), radial)
  h = h - (2.15 : Float) * ch1_band

  let ch2_center_x = (10.5 : Float) + @tmath.cos(z * (0.078 : Float) - (0.45 : Float)) * (3.8 : Float)
  let ch2_dist = @tmath.abs_f(x - ch2_center_x)
  let ch2_band = @tmath.exp(-(ch2_dist * ch2_dist) / (64.0 : Float)) *
    @tmath.smoothstep((0.98 : Float), (0.38 : Float), radial)
  h = h - (1.85 : Float) * ch2_band

  let ch3_dist = @tmath.sqrt((x + (7.5 : Float)) * (0.68 : Float) * ((x + (7.5 : Float)) * (0.68 : Float)) + (z - (15.5 : Float)) * (z - (15.5 : Float)))
  h = h - (1.75 : Float) * @tmath.exp(-(ch3_dist * ch3_dist) / (130.0 : Float)) *
    @tmath.smoothstep((0.98 : Float), (0.40 : Float), radial)

  let ch4_dist = @tmath.sqrt((x + (15.5 : Float)) * (0.75 : Float) * ((x + (15.5 : Float)) * (0.75 : Float)) + (z + (11.0 : Float)) * (z + (11.0 : Float)))
  h = h - (1.65 : Float) * @tmath.exp(-(ch4_dist * ch4_dist) / (110.0 : Float)) *
    @tmath.smoothstep((0.98 : Float), (0.42 : Float), radial)

  let spawn_shelf_dist = @tmath.sqrt(
    (x + (4.2 : Float)) * (0.78 : Float) * ((x + (4.2 : Float)) * (0.78 : Float)) + (z - (3.8 : Float)) * (0.82 : Float) * ((z - (3.8 : Float)) * (0.82 : Float)),
  )
  h = h + (0.88 : Float) * @tmath.exp(-(spawn_shelf_dist * spawn_shelf_dist) / (78.0 : Float))

  let south_bar_dist = @tmath.sqrt(
    (x - (1.8 : Float)) * (0.85 : Float) * ((x - (1.8 : Float)) * (0.85 : Float)) + (z - (10.2 : Float)) * (0.90 : Float) * ((z - (10.2 : Float)) * (0.90 : Float)),
  )
  h = h + (0.72 : Float) * @tmath.exp(-(south_bar_dist * south_bar_dist) / (68.0 : Float))

  let west_bar_dist = @tmath.sqrt(
    (x + (17.5 : Float)) * (0.82 : Float) * ((x + (17.5 : Float)) * (0.82 : Float)) + (z + (2.5 : Float)) * (0.85 : Float) * ((z + (2.5 : Float)) * (0.85 : Float)),
  )
  h = h + (0.78 : Float) * @tmath.exp(-(west_bar_dist * west_bar_dist) / (74.0 : Float))

  for shoal in pond_shoals {
    let dx = x - shoal.x
    let dz = z - shoal.z
    let d = @tmath.sqrt(dx * dx + dz * dz)
    if d < shoal.radius * (1.85 : Float) {
      let t = @tmath.smoothstep(shoal.radius * (1.75 : Float), (0.0 : Float), d)
      let bump = shoal.peak - h
      if bump > (0.0 : Float) {
        h = h + bump * @tmath.pow(t, (1.45 : Float))
      }
    }
  }

  if radial > (0.88 : Float) {
    let shore_t = @tmath.smoothstep((0.88 : Float), (1.18 : Float), radial)
    let bank_noise = fbm2d(x * (0.055 : Float) + (2.1 : Float), z * (0.055 : Float) + (9.4 : Float), 2)
    let outer_rise = @tmath.max_f((0.0 : Float), radial - (1.0 : Float)) * (5.8 : Float)
    let target_bank = (0.25 : Float) + outer_rise + bank_noise * (0.48 : Float)
    h = @tmath.lerp_f(h, target_bank, shore_t)
  }

  @tmath.clamp_f(h, -(4.3 : Float), (3.8 : Float))
}

///|
/// Approximate terrain normal via central differences.
pub fn sample_floor_normal(x : Float, z : Float) -> @tmath.Vec3 {
  let eps = (0.35 : Float)
  let hl = sample_floor_height(x - eps, z)
  let hr = sample_floor_height(x + eps, z)
  let hd = sample_floor_height(x, z - eps)
  let hu = sample_floor_height(x, z + eps)
  @tmath.Vec3::new(hl - hr, (2.0 : Float) * eps, hd - hu).normalize()
}

///|
/// Deterministic Mulberry32 PRNG (same stream shape as the reference).
pub fn create_rng(seed : Int) -> () -> Float {
  let mut s : UInt = seed.reinterpret_as_uint()
  fn() -> Float {
    s = s + (0x6D2B79F5 : UInt)
    let mut t = s
    t = (t ^ (t >> 15)) * (t | (1 : UInt))
    t = t ^ (t + (t ^ (t >> 7)) * (t | (61 : UInt)))
    Float::from_double(
      (t ^ (t >> 14)).to_int().land((0xFFFFFF : Int)).to_double() / 16777216.0,
    )
  }
}

///|
/// The procedural pond: lily-pad layout plus the occupancy/collision tables.
pub struct PondData {
  pads : Array[LilyPad]
  obstacles : Array[(Float, Float, Float, Float)]
}

///|
pub fn PondData::generate() -> PondData {
  let rng = create_rng(40421)
  let pads : Array[LilyPad] = []

  // Four scenic home pads, one per frog colour, in the four quadrants.
  let homes : Array[(Float, Float, Bool, Int)] = [
    (-(16.5 : Float), -(13.5 : Float), true, 0),
    ((17.5 : Float), -(12.0 : Float), false, 1),
    (-(15.0 : Float), (17.0 : Float), false, 2),
    ((16.0 : Float), (18.5 : Float), true, 3),
  ]
  for home in homes {
    let (hx, hz, pink, color_index) = home
    if sample_floor_height(hx, hz) < -(0.5 : Float) {
      pads.push({
        id: pads.length(),
        x: hx,
        z: hz,
        radius: (1.75 : Float),
        rotation: rng() * (6.283185307179586 : Float),
        has_flower: false,
        flower_pink: pink,
        is_home: true,
        home_color: color_index,
        phase: rng() * (6.283185307179586 : Float),
      })
    }
  }

  let clusters : Array[(Float, Float, Int)] = [
    ((7.2 : Float), -(1.6 : Float), 4),
    (-(7.6 : Float), (5.8 : Float), 3),
    (-(6.5 : Float), -(7.8 : Float), 4),
    ((13.5 : Float), -(9.5 : Float), 4),
    (-(14.5 : Float), -(4.5 : Float), 5),
    ((4.5 : Float), -(16.5 : Float), 5),
    (-(10.0 : Float), -(23.5 : Float), 4),
    ((19.5 : Float), (2.5 : Float), 5),
    (-(21.0 : Float), (4.5 : Float), 5),
    ((25.5 : Float), -(11.5 : Float), 4),
    (-(25.5 : Float), -(11.5 : Float), 4),
    ((10.5 : Float), (13.5 : Float), 4),
    (-(7.5 : Float), (21.5 : Float), 5),
    ((22.5 : Float), (22.0 : Float), 4),
    (-(28.5 : Float), (20.5 : Float), 4),
    ((0.5 : Float), -(31.5 : Float), 5),
    ((29.5 : Float), (6.0 : Float), 4),
    (-(31.5 : Float), -(3.0 : Float), 4),
  ]

  for cluster in clusters {
    let (cx, cz, count) = cluster
    let mut placed = 0
    let mut attempts = 0
    while placed < count && attempts < count * 14 {
      attempts = attempts + 1
      let ang = rng() * (6.283185307179586 : Float)
      let dist = @tmath.sqrt(rng()) * (5.2 : Float)
      let px = cx + @tmath.cos(ang) * dist
      let pz = cz + @tmath.sin(ang) * dist

      // Keep the boat spawn corridor around (0, 4) clean.
      let spawn_dx = px
      let spawn_dz = pz - (4.0 : Float)
      if @tmath.sqrt(spawn_dx * spawn_dx + spawn_dz * spawn_dz) < (5.2 : Float) {
        continue
      }

      let floor_h = sample_floor_height(px, pz)
      if floor_h > -(0.45 : Float) || floor_h < -(4.2 : Float) {
        continue
      }

      let radius = (0.62 : Float) + rng() * (0.56 : Float)

      let mut overlaps = false
      for other in pads {
        let dx = px - other.x
        let dz = pz - other.z
        if @tmath.sqrt(dx * dx + dz * dz) < radius + other.radius + (0.35 : Float) {
          overlaps = true
          break
        }
      }
      if overlaps {
        continue
      }

      pads.push({
        id: pads.length(),
        x: px,
        z: pz,
        radius,
        rotation: rng() * (6.283185307179586 : Float),
        has_flower: rng() < (0.36 : Float),
        flower_pink: rng() < (0.62 : Float),
        is_home: false,
        home_color: -1,
        phase: rng() * (6.283185307179586 : Float),
      })
      placed = placed + 1
    }
  }

  { pads, obstacles: [] }
}

///|
/// Terrain mesh (x right, z "south", +Y up) with per-vertex normals; the
/// triangles wind CCW seen from above so back-face culling keeps them.
pub fn build_floor_mesh(segments : Int) -> @tgeo.MeshData {
  let n = segments + 1
  let step = WORLD_SIZE / fi(segments)
  let count = n * n
  let positions = FixedArray::make(count, @tmath.Vec3::zero())
  let normals = FixedArray::make(count, @tmath.Vec3::new((0.0 : Float), (1.0 : Float), (0.0 : Float)))
  let uvs = FixedArray::make(count, @tmath.Vec2::zero())
  let indices = FixedArray::make(segments * segments * 6, (0 : UInt))

  for j = 0; j < n; j = j + 1 {
    for i = 0; i < n; i = i + 1 {
      let idx = j * n + i
      let x = -HALF_WORLD + fi(i) * step
      let z = -HALF_WORLD + fi(j) * step
      positions[idx] = @tmath.Vec3::new(x, sample_floor_height(x, z), z)
      normals[idx] = sample_floor_normal(x, z)
      uvs[idx] = @tmath.Vec2::new(
        fi(i) / fi(segments),
        fi(j) / fi(segments),
      )
    }
  }

  let mut out = 0
  for j = 0; j < segments; j = j + 1 {
    for i = 0; i < segments; i = i + 1 {
      let a = (j * n + i).reinterpret_as_uint()
      let b = ((j + 1) * n + i).reinterpret_as_uint()
      let c = ((j + 1) * n + i + 1).reinterpret_as_uint()
      let d = (j * n + i + 1).reinterpret_as_uint()
      // (a, c, d) and (a, d, b) face +Y.
      // Both triangles wind CCW seen from +Y so back-face culling keeps them.
      indices[out] = a
      indices[out + 1] = c
      indices[out + 2] = d
      indices[out + 3] = a
      indices[out + 4] = b
      indices[out + 5] = c
      out = out + 6
    }
  }

  @tgeo.MeshData::new(positions, normals, uvs, indices)
}

///|
fn mix3(a : @tmath.Vec3, b : @tmath.Vec3, t : Float) -> @tmath.Vec3 {
  lerp_v3(a, b, t)
}

///|
fn put_f16(out : FixedArray[Byte], index : Int, value : Float) -> Unit {
  let bits = @t3d.f16_bits(value)
  out[index] = (bits.land(0xFF).to_int()).to_byte()
  out[index + 1] = ((bits >> 8).to_int()).to_byte()
}

///|
/// The 512² RGBA16F pond map: R floor height, G emergent-rock foam mask,
/// B lily-pad mask, A rock contact AO. Uploaded once and sampled by both the
/// water and the floor shaders.
pub fn build_pond_map_bytes(data : PondData) -> Bytes {
  let size = POND_MAP_SIZE
  let out = FixedArray::make(size * size * 8, (0 : Byte))
  let inv_world = fi(size - 1) / WORLD_SIZE
  for j = 0; j < size; j = j + 1 {
    let z = (fi(j) / fi(size - 1) - (0.5 : Float)) * WORLD_SIZE
    for i = 0; i < size; i = i + 1 {
      let x = (fi(i) / fi(size - 1) - (0.5 : Float)) * WORLD_SIZE
      let base = (j * size + i) * 8
      put_f16(out, base, sample_floor_height(x, z))
      put_f16(out, base + 2, (0.0 : Float))
      put_f16(out, base + 4, (0.0 : Float))
      put_f16(out, base + 6, (0.0 : Float))
    }
  }
  // Splat the lily-pad mask (B channel) for every pad.
  for pad in data.pads {
    let inner = pad.radius * (0.90 : Float)
    let outer = pad.radius + (0.16 : Float)
    let min_i = @tmath.max_f((0.0 : Float), (pad.x - outer + HALF_WORLD) * inv_world).floor().to_int()
    let max_i = @tmath.min_f(
      fi(size - 1),
      (pad.x + outer + HALF_WORLD) * inv_world,
    ).ceil().to_int()
    let min_j = @tmath.max_f((0.0 : Float), (pad.z - outer + HALF_WORLD) * inv_world).floor().to_int()
    let max_j = @tmath.min_f(
      fi(size - 1),
      (pad.z + outer + HALF_WORLD) * inv_world,
    ).ceil().to_int()
    for j = min_j; j <= max_j; j = j + 1 {
      let wz = (fi(j) / fi(size - 1) - (0.5 : Float)) * WORLD_SIZE
      for i = min_i; i <= max_i; i = i + 1 {
        let wx = (fi(i) / fi(size - 1) - (0.5 : Float)) * WORLD_SIZE
        let dx = wx - pad.x
        let dz = wz - pad.z
        let d = @tmath.sqrt(dx * dx + dz * dz)
        if d < outer {
          let val = @tmath.smoothstep(outer, inner, d)
          let base = (j * size + i) * 8 + 4
          put_f16(out, base, val)
        }
      }
    }
  }
  Bytes::from_fixedarray(out)
}

///|
fn mul3(a : @tmath.Vec3, b : @tmath.Vec3) -> @tmath.Vec3 {
  @tmath.Vec3::new(a.x * b.x, a.y * b.y, a.z * b.z)
}

///|
fn to_byte(v : Float) -> Byte {
  let c = @tmath.clamp_f(v, (0.0 : Float), (1.0 : Float))
  (c * (255.0 : Float) + (0.5 : Float)).to_int().reinterpret_as_uint().land(0xFF).to_byte()
}

///|
/// Bakes the pond floor albedo (sand shallows -> emerald channels -> grass
/// bank -> rock slopes) exactly like the reference's floor colour logic.
/// Returns RGBA8 sRGB rows in the same v order as `build_floor_mesh`'s UVs.
pub fn build_floor_albedo(theme : Theme, size : Int) -> Bytes {
  let fl = theme.floor
  let total = size * size * 4
  let out = FixedArray::make(total, (0 : Byte))
  let inv = WORLD_SIZE / fi(size)
  for j = 0; j < size; j = j + 1 {
    let z = -HALF_WORLD + (fi(j) + (0.5 : Float)) * inv
    for i = 0; i < size; i = i + 1 {
      let x = -HALF_WORLD + (fi(i) + (0.5 : Float)) * inv
      let y = sample_floor_height(x, z)
      let n_med = noise2d(x * (0.34 : Float), z * (0.34 : Float))
      let n_fine = noise2d(x * (1.7 : Float) + (3.1 : Float), z * (1.7 : Float) - (1.4 : Float))
      let sand_ripple = @tmath.sin(x * (2.1 : Float) + z * (0.7 : Float) + n_med * (3.0 : Float)) * (0.5 : Float) + (0.5 : Float)

      let mut col = mix3(
        fl.sand_base,
        fl.sand_light,
        @tmath.clamp_f(n_med * (0.48 : Float) + sand_ripple * (0.26 : Float), (0.0 : Float), (1.0 : Float)),
      )
      col = mix3(col, fl.sand_wet, @tmath.smoothstep((0.32 : Float), (0.02 : Float), @tmath.abs_f(y - (0.04 : Float))) * fl.wet_band_strength)

      let mid_f = @tmath.smoothstep(fl.mid_depth_range.0, fl.mid_depth_range.1, y)
      let deep_f = @tmath.smoothstep(fl.deep_depth_range.0, fl.deep_depth_range.1, y)
      col = mix3(col, fl.sand_mid, mid_f * fl.mid_blend)
      col = mix3(col, fl.sand_deep, deep_f * fl.deep_blend)

      // Grass bank above the waterline, driven by broad noise.
      let n_large = noise2d(x * (0.09 : Float) - (4.2 : Float), z * (0.09 : Float) + (7.7 : Float))
      let grass = mix3(fl.grass_lush, fl.grass_sunny, @tmath.smoothstep((0.35 : Float), (0.78 : Float), n_large))
      let grass_mask = @tmath.smoothstep((0.18 : Float), (0.58 : Float), y + (n_med - (0.5 : Float)) * (0.22 : Float))
      col = mix3(col, grass, grass_mask)

      // Steep slopes read as rock.
      let eps = (0.6 : Float)
      let gx = sample_floor_height(x + eps, z) - sample_floor_height(x - eps, z)
      let gz = sample_floor_height(x, z + eps) - sample_floor_height(x, z - eps)
      let slope = @tmath.sqrt(gx * gx + gz * gz) / ((2.0 : Float) * eps)
      let rock_mask = @tmath.smoothstep((0.18 : Float), (0.38 : Float), slope) *
        @tmath.smoothstep(-(0.2 : Float), (0.4 : Float), y)
      col = mix3(col, fl.rock_slope, rock_mask * fl.rock_slope_blend)

      // Subtle grain so large sand fields never look flat.
      let grain = (n_fine - (0.5 : Float)) * (0.06 : Float)
      col = @tmath.Vec3::new(col.x + grain, col.y + grain, col.z + grain)

      // Underwater absorption tint, matching the reference's depth fade.
      let under = @tmath.smoothstep(-(0.02 : Float), -(1.55 : Float), y) * (0.55 : Float)
      let tint = mul3(col, v3((0.55 : Float), (0.86 : Float), (0.88 : Float)))
      col = mix3(col, tint, under)

      let idx = (j * size + i) * 4
      out[idx] = to_byte(col.x)
      out[idx + 1] = to_byte(col.y)
      out[idx + 2] = to_byte(col.z)
      out[idx + 3] = (255 : Byte)
    }
  }
  Bytes::from_fixedarray(out)
}