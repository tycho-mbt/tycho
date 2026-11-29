// Pond ripple heightfield — the CPU twin of the reference's ping-pong GPU
// wave simulation (`src/scene/Ripples.ts`).
//
// A damped 2D wave equation runs on a 256² grid covering [-52, 52] world
// units at a fixed 60 Hz step; impulses are zero-mean Mexican-hat rings.
// R (height), G (previous height), B/A (finite-difference slopes) are packed
// into an RGBA16F texture the water shader samples for its normal
// perturbation and crest highlights.

///|
pub const RIPPLE_RES : Int = 256

///|
pub const RIPPLE_WORLD_SIZE : Float = (104.0 : Float)

///|
pub const RIPPLE_HALF_SIZE : Float = 52.0

///|
const RIPPLE_STEP : Float = 0.016666667

///|
const MAX_IMPULSES : Int = 20

///|
const WAVE_SPEED : Float = (0.16 : Float)

///|
const DAMPING : Float = (0.987 : Float)

///|
pub struct Ripples {
  res : Int
  mut curr : FixedArray[Float]
  mut prev : FixedArray[Float]
  damp : FixedArray[Float]
  bytes : FixedArray[Byte]
  texture : @tycho.Texture
  queue : Array[(Float, Float, Float, Float)]
  mut accumulator : Float
  mut sim_time : Float
  mut steps_total : Int
}

///|
pub fn Ripples::new(dev : @tycho.Device) -> Ripples raise {
  let res = RIPPLE_RES
  let cells = res * res
  let zero_bytes = FixedArray::make(cells * 8, (0 : Byte))
  let texture = dev.create_texture_format(
    res,
    res,
    @tycho.TextureFormat::RGBA16F,
    Bytes::from_fixedarray(zero_bytes),
  )
  let damp = FixedArray::make(cells, (1.0 : Float))
  let inv = RIPPLE_WORLD_SIZE / fi(res)
  for j = 0; j < res; j = j + 1 {
    let z = -RIPPLE_HALF_SIZE + (fi(j) + (0.5 : Float)) * inv
    for i = 0; i < res; i = i + 1 {
      let x = -RIPPLE_HALF_SIZE + (fi(i) + (0.5 : Float)) * inv
      let u = (fi(i) + (0.5 : Float)) / fi(res)
      let v = (fi(j) + (0.5 : Float)) / fi(res)
      let edge_min = @tmath.min_f(@tmath.min_f(u, (1.0 : Float) - u), @tmath.min_f(v, (1.0 : Float) - v))
      let border_fade = @tmath.smoothstep((0.0 : Float), (0.045 : Float), edge_min)
      let floor_y = sample_floor_height(x, z)
      let obstacle_damp = (1.0 : Float) - @tmath.smoothstep(-(0.02 : Float), (0.22 : Float), floor_y) * (0.28 : Float)
      damp[j * res + i] = @tmath.lerp_f((0.82 : Float), (1.0 : Float), border_fade) * obstacle_damp
    }
  }
  {
    res,
    curr: FixedArray::make(cells, (0.0 : Float)),
    prev: FixedArray::make(cells, (0.0 : Float)),
    damp,
    bytes: zero_bytes,
    texture,
    queue: [],
    accumulator: (0.0 : Float),
    sim_time: (0.0 : Float),
    steps_total: 0,
  }
}

///|
/// Inject a smooth circular impulse at world (x, z). `strength` is signed
/// (negative for splashes/plops, positive for the bow push) and `radius` is
/// the world-space ring radius.
pub fn Ripples::disturb(
  self : Ripples,
  x : Float,
  z : Float,
  strength : Float,
  radius : Float,
) -> Unit {
  if self.queue.length() >= MAX_IMPULSES {
    return
  }
  if @tmath.abs_f(x) > RIPPLE_HALF_SIZE || @tmath.abs_f(z) > RIPPLE_HALF_SIZE {
    return
  }
  self.queue.push((x, z, strength, radius))
}

///|
pub fn Ripples::reset(self : Ripples) -> Unit {
  for i = 0; i < self.curr.length(); i = i + 1 {
    self.curr[i] = (0.0 : Float)
    self.prev[i] = (0.0 : Float)
  }
  self.queue.clear()
  self.accumulator = (0.0 : Float)
  self.sim_time = (0.0 : Float)
  self.upload()
}

///|
fn Ripples::step_once(self : Ripples, impulses : Array[(Float, Float, Float, Float)]) -> Unit {
  let res = self.res
  let inv = RIPPLE_WORLD_SIZE / fi(res)
  // Precompute impulse parameters in cell space.
  for j = 1; j < res - 1; j = j + 1 {
    for i = 1; i < res - 1; i = i + 1 {
      let idx = j * res + i
      let h_curr = self.curr[idx]
      let h_prev = self.prev[idx]
      let hl = self.curr[idx - 1]
      let hr = self.curr[idx + 1]
      let hd = self.curr[idx - res]
      let hu = self.curr[idx + res]
      let hld = self.curr[idx - res - 1]
      let hrd = self.curr[idx - res + 1]
      let hlu = self.curr[idx + res - 1]
      let hru = self.curr[idx + res + 1]
      let avg = (hl + hr + hd + hu) * (0.2 : Float) + (hld + hrd + hlu + hru) * (0.05 : Float)
      let laplacian = (avg - h_curr) * (4.0 : Float)
      let mut next = (h_curr * (2.0 : Float) - h_prev + WAVE_SPEED * laplacian) * self.damp[idx]

      let wx = -RIPPLE_HALF_SIZE + (fi(i) + (0.5 : Float)) * inv
      let wz = -RIPPLE_HALF_SIZE + (fi(j) + (0.5 : Float)) * inv
      for imp in impulses {
        let (ix, iz, strength, radius) = imp
        let dx = wx - ix
        let dz = wz - iz
        let d2 = dx * dx + dz * dz
        let r2 = @tmath.max_f(radius * radius, (1.0e-6 : Float))
        if d2 < r2 * (9.0 : Float) {
          let norm2 = d2 / r2
          let hat = ((1.0 : Float) - norm2 * (0.5 : Float)) * @tmath.exp(norm2 * -(0.5 : Float))
          next = next + strength * hat
        }
      }

      // The new height goes into `prev`'s slot; the old height is retained
      // for the next step's hPrev term.
      self.prev[idx] = @tmath.clamp_f(next, -(1.25 : Float), (1.25 : Float))
    }
  }
  // Keep the border ring dead so waves never reflect off the grid edge.
  for i = 0; i < res; i = i + 1 {
    self.prev[i] = (0.0 : Float)
    self.prev[(res - 1) * res + i] = (0.0 : Float)
    self.prev[i * res] = (0.0 : Float)
    self.prev[i * res + res - 1] = (0.0 : Float)
  }
  // Swap roles: `prev` now holds the newest field.
  let tmp = self.curr
  self.curr = self.prev
  self.prev = tmp
}

///|
fn Ripples::upload(self : Ripples) -> Unit {
  let res = self.res
  for j = 0; j < res; j = j + 1 {
    for i = 0; i < res; i = i + 1 {
      let idx = j * res + i
      let h = self.curr[idx]
      let n = self.prev[idx]
      let il = if i > 0 { i - 1 } else { 0 }
      let ir = if i < res - 1 { i + 1 } else { res - 1 }
      let jd = if j > 0 { j - 1 } else { 0 }
      let ju = if j < res - 1 { j + 1 } else { res - 1 }
      let hl = self.curr[j * res + il]
      let hr = self.curr[j * res + ir]
      let hd = self.curr[jd * res + i]
      let hu = self.curr[ju * res + i]
      let dhx = (hr - hl) * (0.5 : Float)
      let dhz = (hu - hd) * (0.5 : Float)
      let base = idx * 8
      put_f16(self.bytes, base, h)
      put_f16(self.bytes, base + 2, n)
      put_f16(self.bytes, base + 4, dhx)
      put_f16(self.bytes, base + 6, dhz)
    }
  }
  let bytes = Bytes::from_fixedarray(self.bytes)
  try {
    self.texture.upload_subregion(0, 0, res, res, bytes)
  } catch {
    _ => ()
  }
}

///|
pub fn Ripples::update(self : Ripples, dt : Float) -> Unit {
  let clamped = @tmath.min_f(dt, (0.05 : Float))
  self.accumulator = self.accumulator + clamped
  self.sim_time = self.sim_time + clamped
  let mut steps = 0
  let mut applied = false
  let impulses = self.queue.copy()
  while self.accumulator >= RIPPLE_STEP && steps < 3 {
    self.accumulator = self.accumulator - RIPPLE_STEP
    steps = steps + 1
    self.steps_total = self.steps_total + 1
    if applied {
      self.step_once([])
    } else {
      self.step_once(impulses)
      applied = true
    }
  }
  if applied {
    self.queue.clear()
  }
  if steps > 0 {
    self.upload()
  }
}

///|
pub fn Ripples::destroy(self : Ripples) -> Unit {
  self.texture.destroy()
}