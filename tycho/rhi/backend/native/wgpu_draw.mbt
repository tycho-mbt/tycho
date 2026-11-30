// Native backend — WebGPU bind / draw batch.
//
// This covers the pipeline + vertex-buffer + draw path, which is what a first
// triangle needs. Bind groups (uniforms, textures, push constants emulated as a
// uniform buffer) are the next step; until they land, a draw through a pipeline
// that declares slots records an error instead of drawing with nothing bound --
// drawing with an incomplete bind group would produce a wrong frame silently.
//
// wgpu state is set on the command list and stays in effect until changed, so
// the state is mirrored here to keep the two kinds' entry points symmetrical:
// `bind_pipeline` can be called once and several draws reuse it.

fn wgpu_bind_pipeline(c : WgpuCmdState, pipe_id : UInt64) -> Unit {
  match peek_native_pipeline(pipe_id) {
    None => set_error("bind_pipeline: unknown pipeline id")
    Some(Vk(_)) => set_error("bind_pipeline: a vulkan pipeline in a webgpu command list")
    Some(Wgpu(pipe)) => {
      match c.list {
        Some(list) => list.set_pipeline(pipe.pipe)
        None => set_error("bind_pipeline: this command list was already submitted")
      }
      c.bound = Some(pipe_id)
      c.bound_slots = pipe.uniform_bindings.length() + pipe.texture_bindings.length()
    }
  }
}

fn wgpu_bind_vertex(c : WgpuCmdState, slot : Int, buffer_id : UInt64, offset : Int) -> Unit {
  match peek_native_buffer(buffer_id) {
    None => set_error("bind_vertex: unknown buffer id")
    Some(Vk(_)) => set_error("bind_vertex: a vulkan buffer in a webgpu command list")
    Some(Wgpu(buf)) => {
      match c.list {
        Some(list) =>
          try {
            list.set_vertex(slot, buf.buffer, offset=offset)
          } catch {
            e => set_error(wgpu_error_text("binding the WebGPU vertex buffer", e))
          }
        None => set_error("bind_vertex: this command list was already submitted")
      }
    }
  }
}

fn wgpu_draw(c : WgpuCmdState, vertices : Int, instances : Int) -> Unit {
  match c.bound {
    None => {
      set_error("draw: no pipeline is bound")
      return
    }
    Some(_) => ()
  }
  if c.bound_slots > 0 {
    // Uniform/texture slots need a bind group, which this batch does not build.
    wgpu_cmd_error(
      c,
      "draw: bind groups (uniform / texture slots) are not implemented on the WebGPU backend yet",
    )
    return
  }
  match c.list {
    Some(list) => list.draw(vertices, instances=instances)
    None => set_error("draw: this command list was already submitted")
  }
}
