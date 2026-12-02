// Isolated Direct3D 12 driver — command recording, indirect, compute, and timestamps.

fn dx12_unsupported(cmd : Dx12CommandState, what : String) -> Unit {
  if cmd.error is None {
    cmd.error = Some("\{what} is not implemented on the DX12 backend")
  }
}

fn dx12_flush_vbufs(cmd : Dx12CommandState) -> Unit {
  if !cmd.vbufs_dirty {
    return
  }
  match cmd.bound {
    Some(p) =>
      match p.kind {
        Dx12PipeKind::Graphics(_, _, strides, _, _, _, _, _, _, _) => {
          let n = strides.length()
          for slot = 0; slot < n && slot < cmd.vbufs.length(); slot = slot + 1 {
            if strides[slot] > 0 {
              match cmd.vbufs[slot] {
                Some((buf, sz, off)) => {
                  let _ = cmd.commands.bind_vertex(
                    slot,
                    buf,
                    sz,
                    strides[slot],
                    offset=off,
                  )
                }
                None => ()
              }
            }
          }
          cmd.vbufs_dirty = false
        }
        _ => ()
      }
    None => ()
  }
}

fn dx12_indirect(
  cmd : Dx12CommandState,
  buffer : Dx12BufferState,
  kind : @d3d12.IndirectKind,
  draw_count : Int,
  offset : Int,
  stride : Int,
) -> Unit {
  let native = match kind {
    @d3d12.IndirectKind::Draw => 16
    @d3d12.IndirectKind::DrawIndexed => 20
    @d3d12.IndirectKind::Dispatch => 12
  }
  let eff_stride = if stride <= 0 { native } else { stride }
  if eff_stride != native {
    dx12_unsupported(
      cmd,
      "an indirect argument stride of \{stride} bytes (D3D12 fixes it at \{native})",
    )
    return
  }
  if offset + native * draw_count > buffer.size {
    dx12_unsupported(
      cmd,
      "an indirect argument buffer shorter than the draw count",
    )
    return
  }
  let is_dispatch = match kind {
    @d3d12.IndirectKind::Dispatch => true
    _ => false
  }
  if is_dispatch {
    let _ = cmd.commands.execute_indirect(
      kind,
      buffer.buffer,
      count=draw_count,
      offset~,
    )
    return
  }
  dx12_flush_vbufs(cmd)
  match cmd.target {
    Some(target) => {
      let _ = cmd.commands.execute_indirect(
        kind,
        buffer.buffer,
        tex=target,
        count=draw_count,
        offset~,
        flip_y=true,
      )
    }
    None =>
      dx12_unsupported(cmd, "an indirect draw without a bound render target")
  }
}

fn dx12_indirect_counted(
  cmd : Dx12CommandState,
  args : Dx12BufferState,
  counts : Dx12BufferState,
  kind : @d3d12.IndirectKind,
  max_count : Int,
  offset : Int,
  count_offset : Int,
  stride : Int,
) -> Unit {
  let native = match kind {
    @d3d12.IndirectKind::Draw => 16
    @d3d12.IndirectKind::DrawIndexed => 20
    @d3d12.IndirectKind::Dispatch => 12
  }
  let eff_stride = if stride <= 0 { native } else { stride }
  if eff_stride != native {
    dx12_unsupported(
      cmd,
      "an indirect argument stride of \{stride} bytes (D3D12 fixes it at \{native})",
    )
    return
  }
  if offset + native * max_count > args.size || count_offset + 4 > counts.size {
    dx12_unsupported(
      cmd,
      "an indirect argument buffer shorter than the draw count",
    )
    return
  }
  let is_dispatch = match kind {
    @d3d12.IndirectKind::Dispatch => true
    _ => false
  }
  if is_dispatch {
    let _ = cmd.commands.execute_indirect_counted(
      kind,
      args.buffer,
      counts.buffer,
      max_count~,
      offset~,
      count_offset~,
    )
    return
  }
  dx12_flush_vbufs(cmd)
  match cmd.target {
    Some(target) => {
      let _ = cmd.commands.execute_indirect_counted(
        kind,
        args.buffer,
        counts.buffer,
        max_count~,
        tex=target,
        offset~,
        count_offset~,
        flip_y=true,
      )
    }
    None =>
      dx12_unsupported(cmd, "an indirect draw without a bound render target")
  }
}
