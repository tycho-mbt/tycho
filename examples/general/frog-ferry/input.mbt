// Unified input layer — ported from the reference `src/core/Input.ts`.
// Desktop: WASD / arrow keys + Space to croak. Pointer: press-and-drag to
// steer relative to the screen; release to drift.

///|
pub struct Input {
  mut enabled : Bool
  mut up : Bool
  mut down : Bool
  mut left : Bool
  mut right : Bool
  mut croak : Bool
  mut pointer_active : Bool
  mut origin_x : Float
  mut origin_y : Float
  mut curr_x : Float
  mut curr_y : Float
  mut wheel : Float
}

///|
pub fn Input::new() -> Input {
  {
    enabled: true,
    up: false,
    down: false,
    left: false,
    right: false,
    croak: false,
    pointer_active: false,
    origin_x: (0.0 : Float),
    origin_y: (0.0 : Float),
    curr_x: (0.0 : Float),
    curr_y: (0.0 : Float),
    wheel: (0.0 : Float),
  }
}

///|
pub fn Input::clear(self : Input) -> Unit {
  self.up = false
  self.down = false
  self.left = false
  self.right = false
  self.croak = false
  self.pointer_active = false
  self.wheel = (0.0 : Float)
}

///|
fn set_key(self : Input, key : @tycho.KeyCode, down : Bool) -> Unit {
  match key {
    @tycho.KeyCode::W | @tycho.KeyCode::Up => self.up = down
    @tycho.KeyCode::S | @tycho.KeyCode::Down => self.down = down
    @tycho.KeyCode::A | @tycho.KeyCode::Left => self.left = down
    @tycho.KeyCode::D | @tycho.KeyCode::Right => self.right = down
    @tycho.KeyCode::Space =>
      if down {
        self.croak = true
      }
    _ => ()
  }
}

///|
pub fn Input::handle(self : Input, event : @tycho.Event) -> Unit {
  match event {
    @tycho.Event::KeyDown(key, _) => self.set_key(key, true)
    @tycho.Event::KeyUp(key, _) => self.set_key(key, false)
    @tycho.Event::MouseDown(@tycho.MouseButton::Left, x, y) =>
      if self.enabled && !self.pointer_active {
        self.pointer_active = true
        self.origin_x = fi(x)
        self.origin_y = fi(y)
        self.curr_x = self.origin_x
        self.curr_y = self.origin_y
      }
    @tycho.Event::MouseMove(x, y) =>
      if self.pointer_active {
        self.curr_x = fi(x)
        self.curr_y = fi(y)
      }
    @tycho.Event::MouseUp(@tycho.MouseButton::Left, _, _) =>
      self.pointer_active = false
    @tycho.Event::MouseScroll(_, dy) =>
      if self.enabled {
        self.wheel = self.wheel + fi(dy)
      }
    _ => ()
  }
}

///|
/// Returns `(throttle, steer)` in [-1, 1]. `steer > 0` turns left.
pub fn Input::sample(self : Input) -> (Float, Float) {
  if !self.enabled {
    return ((0.0 : Float), (0.0 : Float))
  }
  let mut throttle = (0.0 : Float)
  let mut steer = (0.0 : Float)
  if self.up {
    throttle = throttle + (1.0 : Float)
  }
  if self.down {
    throttle = throttle - (1.0 : Float)
  }
  if self.left {
    steer = steer + (1.0 : Float)
  }
  if self.right {
    steer = steer - (1.0 : Float)
  }
  if throttle != (0.0 : Float) || steer != (0.0 : Float) {
    return (throttle, steer)
  }
  if self.pointer_active {
    // Drag up = forward, drag right = turn right, scaled by the drag length.
    let dx = self.curr_x - self.origin_x
    let dy = self.curr_y - self.origin_y
    let dist = @tmath.sqrt(dx * dx + dy * dy)
    if dist > (6.0 : Float) {
      let strength = @tmath.min_f((1.0 : Float), (dist - (6.0 : Float)) / (60.0 : Float))
      let steer_raw = @tmath.clamp_f(dx / (70.0 : Float), -(1.0 : Float), (1.0 : Float))
      let align = (0.35 : Float) + (0.65 : Float) * @tmath.max_f((0.0 : Float), -dy / dist)
      return (strength * align, steer_raw)
    }
  }
  ((0.0 : Float), (0.0 : Float))
}

///|
/// Drains the wheel delta accumulated since the last call.
pub fn Input::take_wheel(self : Input) -> Float {
  let w = self.wheel
  self.wheel = (0.0 : Float)
  w
}

///|
/// Drains the jump/croak request.
pub fn Input::take_croak(self : Input) -> Bool {
  let c = self.croak
  self.croak = false
  c
}