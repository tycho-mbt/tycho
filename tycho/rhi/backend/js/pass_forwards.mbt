// Browser RHI backend — render pass handles.
//
// `RenderPass` is a thin view over the owning command buffer: the core hands
// `{ id: command_buffer_id }` to the closure, so every `backend_render_pass_*`
// entry point forwards to the corresponding `backend_command_buffer_*`
// implementation. The Vulkan backend has had this file all along; without it the
// browser side answered every pass-level call with the skeleton's empty body.
//
// That mattered the moment a real renderer ran: the 2D renderer binds its blur and
// composite pipelines through `RenderPass`, so the binds silently did nothing and
// the pass drew with whatever the last command-buffer call had left behind.
//
// `compute_pass_*` is *not* forwarded here: the js backend implements it with its
// own deferred bind-group assembly (`extra.mbt`), because a compute pass opens
// lazily on the first dispatch.

pub fn backend_render_pass_bind_accel_struct(
  a0 : UInt64,
  a1 : UInt64,
  a2 : Int32,
  a3 : UInt64,
) -> Unit {
  backend_command_buffer_bind_accel_struct(a0, a1, a2, a3)
}

pub fn backend_render_pass_bind_bindless_heap(
  a0 : UInt64,
  a1 : UInt64,
  a2 : UInt64,
  a3 : Int32,
) -> Unit {
  backend_command_buffer_bind_bindless_heap(a0, a1, a2, a3)
}

pub fn backend_render_pass_bind_index(
  a0 : UInt64,
  a1 : UInt64,
  a2 : @types.IndexType,
  a3 : Int32,
) -> Unit {
  backend_command_buffer_bind_index(a0, a1, a2, a3)
}

pub fn backend_render_pass_bind_pipeline(a0 : UInt64, a1 : UInt64) -> Unit {
  backend_command_buffer_bind_pipeline(a0, a1)
}

pub fn backend_render_pass_bind_storage(
  a0 : UInt64,
  a1 : UInt64,
  a2 : Int32,
  a3 : UInt64,
  a4 : Int32,
  a5 : Int32,
) -> Unit {
  backend_command_buffer_bind_storage(a0, a1, a2, a3, a4, a5)
}

pub fn backend_render_pass_bind_texture(
  a0 : UInt64,
  a1 : UInt64,
  a2 : Int32,
  a3 : UInt64,
  a4 : UInt64,
) -> Unit {
  backend_command_buffer_bind_texture(a0, a1, a2, a3, a4)
}

pub fn backend_render_pass_bind_uniform(
  a0 : UInt64,
  a1 : UInt64,
  a2 : Int32,
  a3 : UInt64,
  a4 : Int32,
  a5 : Int32,
) -> Unit {
  backend_command_buffer_bind_uniform(a0, a1, a2, a3, a4, a5)
}

pub fn backend_render_pass_bind_vertex(
  a0 : UInt64,
  a1 : Int32,
  a2 : UInt64,
  a3 : Int32,
) -> Unit {
  backend_command_buffer_bind_vertex(a0, a1, a2, a3)
}

pub fn backend_render_pass_draw(a0 : UInt64, a1 : Int32, a2 : Int32) -> Unit {
  backend_command_buffer_draw(a0, a1, a2)
}

pub fn backend_render_pass_draw_indexed(a0 : UInt64, a1 : Int32, a2 : Int32) -> Unit {
  backend_command_buffer_draw_indexed(a0, a1, a2)
}

pub fn backend_render_pass_draw_indexed_full(
  a0 : UInt64,
  a1 : Int32,
  a2 : Int32,
  a3 : Int32,
  a4 : Int32,
  a5 : Int32,
) -> Unit {
  backend_command_buffer_draw_indexed_full(a0, a1, a2, a3, a4, a5)
}

pub fn backend_render_pass_draw_indexed_indirect(
  a0 : UInt64,
  a1 : UInt64,
  a2 : Int32,
  a3 : Int32,
  a4 : Int32,
) -> Unit {
  backend_command_buffer_draw_indexed_indirect(a0, a1, a2, a3, a4)
}

pub fn backend_render_pass_draw_indexed_indirect_count(
  a0 : UInt64,
  a1 : UInt64,
  a2 : UInt64,
  a3 : Int32,
  a4 : Int32,
  a5 : Int32,
  a6 : Int32,
) -> Unit {
  backend_command_buffer_draw_indexed_indirect_count(a0, a1, a2, a3, a4, a5, a6)
}

pub fn backend_render_pass_draw_indirect(
  a0 : UInt64,
  a1 : UInt64,
  a2 : Int32,
  a3 : Int32,
  a4 : Int32,
) -> Unit {
  backend_command_buffer_draw_indirect(a0, a1, a2, a3, a4)
}

pub fn backend_render_pass_draw_indirect_count(
  a0 : UInt64,
  a1 : UInt64,
  a2 : UInt64,
  a3 : Int32,
  a4 : Int32,
  a5 : Int32,
  a6 : Int32,
) -> Unit {
  backend_command_buffer_draw_indirect_count(a0, a1, a2, a3, a4, a5, a6)
}

pub fn backend_render_pass_draw_instanced(
  a0 : UInt64,
  a1 : Int32,
  a2 : Int32,
  a3 : Int32,
  a4 : Int32,
) -> Unit {
  backend_command_buffer_draw_instanced(a0, a1, a2, a3, a4)
}

pub fn backend_render_pass_draw_mesh_tasks(
  a0 : UInt64,
  a1 : Int32,
  a2 : Int32,
  a3 : Int32,
) -> Unit {
  backend_command_buffer_draw_mesh_tasks(a0, a1, a2, a3)
}

pub fn backend_render_pass_push_constants_bytes(
  a0 : UInt64,
  a1 : UInt64,
  a2 : Bytes,
  a3 : Int32,
) -> Unit {
  backend_command_buffer_push_constants_bytes(a0, a1, a2, a3)
}

pub fn backend_render_pass_push_constants_floats(
  a0 : UInt64,
  a1 : UInt64,
  a2 : FixedArray[Float],
  a3 : Int32,
) -> Unit {
  backend_command_buffer_push_constants_floats(a0, a1, a2, a3)
}

pub fn backend_render_pass_push_constants_mat4(
  a0 : UInt64,
  a1 : UInt64,
  a2 : @tycho_math.Mat4,
) -> Unit {
  backend_command_buffer_push_constants_mat4(a0, a1, a2, 0)
}

pub fn backend_render_pass_set_scissor(
  a0 : UInt64,
  a1 : Int32,
  a2 : Int32,
  a3 : Int32,
  a4 : Int32,
) -> Unit {
  backend_command_buffer_set_scissor(a0, a1, a2, a3, a4)
}

pub fn backend_render_pass_set_stencil_reference(a0 : UInt64, a1 : Int32) -> Unit {
  backend_command_buffer_set_stencil_reference(a0, a1)
}

pub fn backend_render_pass_set_viewport(
  a0 : UInt64,
  a1 : Float,
  a2 : Float,
  a3 : Float,
  a4 : Float,
) -> Unit {
  backend_command_buffer_set_viewport(a0, a1, a2, a3, a4)
}

pub fn backend_render_pass_transition_for_sampling(a0 : UInt64, a1 : UInt64) -> Unit {
  backend_command_buffer_transition_for_sampling(a0, a1)
}
