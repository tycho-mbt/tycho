// Event decoding and key/modifier mapping. These are pure functions of the
// `[kind, a, b, c]` codes the C backends emit, so they run on any host.

test "event codes decode to typed events" {
  assert_eq(@plat.event_from_code(1, 0, 0, 0), @plat.Event::CloseRequested)
  assert_eq(@plat.event_from_code(2, 800, 600, 0), @plat.Event::Resized(800, 600))
  assert_eq(@plat.event_from_code(9, 1, 0, 0), @plat.Event::FocusChanged(true))
  assert_eq(@plat.event_from_code(14, 0, 0, 0), @plat.Event::ImeCancel)
}

test "key down carries the decoded keysym and modifiers" {
  let ev = @plat.event_from_code(3, 0xff1b, 5, 0)
  assert_eq(ev, @plat.Event::KeyDown(@plat.KeyCode::Escape, @plat.Modifiers::new(shift=true, ctrl=true)))
}

test "mouse codes map to buttons and positions" {
  assert_eq(
    @plat.event_from_code(6, 3, 10, 20),
    @plat.Event::MouseDown(@plat.MouseButton::Right, 10, 20),
  )
  assert_eq(
    @plat.event_from_code(8, 0, -1, 0),
    @plat.Event::MouseScroll(0, -1),
  )
}

test "keysyms round-trip and unknown keys are preserved" {
  let keys : Array[@plat.KeyCode] = [
    @plat.KeyCode::Escape, @plat.KeyCode::A, @plat.KeyCode::Z,
    @plat.KeyCode::Num0, @plat.KeyCode::F12, @plat.KeyCode::RAlt,
  ]
  for k in keys {
    assert_eq(@plat.KeyCode::from_keysym(k.to_keysym()), k)
  }
  assert_eq(
    @plat.KeyCode::from_keysym(0x1234),
    @plat.KeyCode::Unknown(0x1234),
  )
}

test "mouse button indices round-trip" {
  assert_eq(@plat.MouseButton::from_index(1), @plat.MouseButton::Left)
  assert_eq(@plat.MouseButton::from_index(2), @plat.MouseButton::Middle)
  assert_eq(@plat.MouseButton::index(@plat.MouseButton::Other(9)), 9)
}

test "modifier bits are symmetric" {
  let m = @plat.Modifiers::new(shift=true, alt=true, super_key=true)
  assert_eq(@plat.Modifiers::from_bits(m.bits()), m)
  assert_true(@plat.Modifiers::none().is_empty())
}
