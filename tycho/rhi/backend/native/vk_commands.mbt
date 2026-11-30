// Vulkan command recording: state helpers, viewport/scissor, push constants,
// draws, dispatches, barriers, buffer copies, texture transitions, queue submit
// and fences. The ABI entries stay in `commands.mbt`.

priv struct VkFenceState {
  d : VkDeviceState
  fence : @vk.VkFence
}

fn store_fence(state : VkFenceState) -> UInt64 {
  g_fences.val.push(Some(state))
  g_fences.val.length().to_uint64()
}

fn peek_fence(id : UInt64) -> VkFenceState? {
  let index = id.to_int() - 1
  if index < 0 || index >= g_fences.val.length() {
    None
  } else {
    g_fences.val[index]
  }
}

// ---------------------------------------------------------------- state

fn render_extent(c : VkCmdState) -> (Int, Int) {
  (c.render_w, c.render_h)
}

fn clamp_scissor(
  x : Int,
  y : Int,
  w : Int,
  h : Int,
  max_w : Int,
  max_h : Int,
) -> (Int, Int, Int, Int) {
  if w <= 0 || h <= 0 {
    let cx = if max_w > 0 && x > max_w {
      max_w
    } else if x < 0 {
      0
    } else {
      x
    }
    let cy = if max_h > 0 && y > max_h {
      max_h
    } else if y < 0 {
      0
    } else {
      y
    }
    return (cx, cy, 0, 0)
  }
  let x0 = if x < 0 { 0 } else { x }
  let y0 = if y < 0 { 0 } else { y }
  let x1_raw = if x > 0 && w > 0x7FFFFFFF - x { 0x7FFFFFFF } else { x + w }
  let y1_raw = if y > 0 && h > 0x7FFFFFFF - y { 0x7FFFFFFF } else { y + h }
  let x1 = if max_w > 0 && x1_raw > max_w { max_w } else { x1_raw }
  let y1 = if max_h > 0 && y1_raw > max_h { max_h } else { y1_raw }
  let cx = if max_w > 0 && x0 > max_w { max_w } else { x0 }
  let cy = if max_h > 0 && y0 > max_h { max_h } else { y0 }
  let cw = if x1 > cx { x1 - cx } else { 0 }
  let ch = if y1 > cy { y1 - cy } else { 0 }
  (cx, cy, cw, ch)
}

// ---------------------------------------------------------------- recording

fn push_constants(
  cmd_id : UInt64,
  pipe_id : UInt64,
  ptr : UInt64,
  bytes : Int,
  offset : Int32,
) -> Unit {
  match (peek_vk_cmd(cmd_id), peek_vk_pipeline(pipe_id)) {
    (Some(c), Some(pipe)) =>
      (c.dev.dfn.vkCmdPushConstants)(
        c.cmd,
        pipe.layout,
        pipe.stage_flags,
        offset.reinterpret_as_uint(),
        bytes.reinterpret_as_uint(),
        ptr,
      )
    _ => set_error("push_constants: unknown command or pipeline id")
  }
}

