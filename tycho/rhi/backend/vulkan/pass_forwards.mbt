// Vulkan backend — render/compute pass handles.
//
// `RenderPass` / `ComputePass` are thin views over the owning command buffer:
// the core hands `{ id: command_buffer_id }` to the closure, so every
// `backend_render_pass_*` / `backend_compute_pass_*` entry point forwards to
// the corresponding `backend_command_buffer_*` implementation.

pub fn backend_compute_pass_bind_bindless_heap(_a0 : UInt64, _a1 : UInt64, _a2 : UInt64, _a3 : Int32) -> Unit {
  backend_command_buffer_bind_bindless_heap(_a0, _a1, _a2, _a3)
}

pub fn backend_compute_pass_bind_pipeline(_a0 : UInt64, _a1 : UInt64) -> Unit {
  backend_command_buffer_bind_pipeline(_a0, _a1)
}

pub fn backend_compute_pass_bind_storage(_a0 : UInt64, _a1 : UInt64, _a2 : Int32, _a3 : UInt64, _a4 : Int32, _a5 : Int32) -> Unit {
  backend_command_buffer_bind_storage(_a0, _a1, _a2, _a3, _a4, _a5)
}

pub fn backend_compute_pass_bind_storage_image(_a0 : UInt64, _a1 : UInt64, _a2 : Int32, _a3 : UInt64) -> Unit {
  backend_command_buffer_bind_storage_image(_a0, _a1, _a2, _a3)
}

pub fn backend_compute_pass_bind_uniform(_a0 : UInt64, _a1 : UInt64, _a2 : Int32, _a3 : UInt64, _a4 : Int32, _a5 : Int32) -> Unit {
  backend_command_buffer_bind_uniform(_a0, _a1, _a2, _a3, _a4, _a5)
}

pub fn backend_compute_pass_dispatch(_a0 : UInt64, _a1 : Int32, _a2 : Int32, _a3 : Int32) -> Unit {
  backend_command_buffer_dispatch(_a0, _a1, _a2, _a3)
}

pub fn backend_compute_pass_dispatch_indirect(_a0 : UInt64, _a1 : UInt64, _a2 : Int32) -> Unit {
  backend_command_buffer_dispatch_indirect(_a0, _a1, _a2)
}

pub fn backend_compute_pass_push_constants_bytes(_a0 : UInt64, _a1 : UInt64, _a2 : Bytes, _a3 : Int32) -> Unit {
  backend_command_buffer_push_constants_bytes(_a0, _a1, _a2, _a3)
}

pub fn backend_compute_pass_push_constants_floats(_a0 : UInt64, _a1 : UInt64, _a2 : FixedArray[Float], _a3 : Int32) -> Unit {
  backend_command_buffer_push_constants_floats(_a0, _a1, _a2, _a3)
}

pub fn backend_compute_pass_transition_for_compute(_a0 : UInt64, _a1 : UInt64) -> Unit {
  backend_command_buffer_transition_for_compute(_a0, _a1)
}

pub fn backend_compute_pass_write_timestamp(_a0 : UInt64, _a1 : UInt64, _a2 : Int32, _a3 : Bool) -> Unit {
  backend_command_buffer_write_timestamp(_a0, _a1, _a2, _a3)
}

pub fn backend_render_pass_bind_accel_struct(_a0 : UInt64, _a1 : UInt64, _a2 : Int32, _a3 : UInt64) -> Unit {
  backend_command_buffer_bind_accel_struct(_a0, _a1, _a2, _a3)
}

pub fn backend_render_pass_bind_bindless_heap(_a0 : UInt64, _a1 : UInt64, _a2 : UInt64, _a3 : Int32) -> Unit {
  backend_command_buffer_bind_bindless_heap(_a0, _a1, _a2, _a3)
}

pub fn backend_render_pass_bind_index(_a0 : UInt64, _a1 : UInt64, _a2 : @types.IndexType, _a3 : Int32) -> Unit {
  backend_command_buffer_bind_index(_a0, _a1, _a2, _a3)
}

pub fn backend_render_pass_bind_pipeline(_a0 : UInt64, _a1 : UInt64) -> Unit {
  backend_command_buffer_bind_pipeline(_a0, _a1)
}

pub fn backend_render_pass_bind_storage(_a0 : UInt64, _a1 : UInt64, _a2 : Int32, _a3 : UInt64, _a4 : Int32, _a5 : Int32) -> Unit {
  backend_command_buffer_bind_storage(_a0, _a1, _a2, _a3, _a4, _a5)
}

pub fn backend_render_pass_bind_texture(_a0 : UInt64, _a1 : UInt64, _a2 : Int32, _a3 : UInt64, _a4 : UInt64) -> Unit {
  backend_command_buffer_bind_texture(_a0, _a1, _a2, _a3, _a4)
}

pub fn backend_render_pass_bind_uniform(_a0 : UInt64, _a1 : UInt64, _a2 : Int32, _a3 : UInt64, _a4 : Int32, _a5 : Int32) -> Unit {
  backend_command_buffer_bind_uniform(_a0, _a1, _a2, _a3, _a4, _a5)
}

pub fn backend_render_pass_bind_vertex(_a0 : UInt64, _a1 : Int32, _a2 : UInt64, _a3 : Int32) -> Unit {
  backend_command_buffer_bind_vertex(_a0, _a1, _a2, _a3)
}

pub fn backend_render_pass_draw(_a0 : UInt64, _a1 : Int32, _a2 : Int32) -> Unit {
  backend_command_buffer_draw(_a0, _a1, _a2)
}

pub fn backend_render_pass_draw_indexed(_a0 : UInt64, _a1 : Int32, _a2 : Int32) -> Unit {
  backend_command_buffer_draw_indexed(_a0, _a1, _a2)
}

pub fn backend_render_pass_draw_indexed_full(_a0 : UInt64, _a1 : Int32, _a2 : Int32, _a3 : Int32, _a4 : Int32, _a5 : Int32) -> Unit {
  backend_command_buffer_draw_indexed_full(_a0, _a1, _a2, _a3, _a4, _a5)
}

pub fn backend_render_pass_draw_indexed_indirect(_a0 : UInt64, _a1 : UInt64, _a2 : Int32, _a3 : Int32, _a4 : Int32) -> Unit {
  backend_command_buffer_draw_indexed_indirect(_a0, _a1, _a2, _a3, _a4)
}

pub fn backend_render_pass_draw_indexed_indirect_count(_a0 : UInt64, _a1 : UInt64, _a2 : UInt64, _a3 : Int32, _a4 : Int32, _a5 : Int32, _a6 : Int32) -> Unit {
  backend_command_buffer_draw_indexed_indirect_count(_a0, _a1, _a2, _a3, _a4, _a5, _a6)
}

pub fn backend_render_pass_draw_indirect(_a0 : UInt64, _a1 : UInt64, _a2 : Int32, _a3 : Int32, _a4 : Int32) -> Unit {
  backend_command_buffer_draw_indirect(_a0, _a1, _a2, _a3, _a4)
}

pub fn backend_render_pass_draw_indirect_count(_a0 : UInt64, _a1 : UInt64, _a2 : UInt64, _a3 : Int32, _a4 : Int32, _a5 : Int32, _a6 : Int32) -> Unit {
  backend_command_buffer_draw_indirect_count(_a0, _a1, _a2, _a3, _a4, _a5, _a6)
}

pub fn backend_render_pass_draw_instanced(_a0 : UInt64, _a1 : Int32, _a2 : Int32, _a3 : Int32, _a4 : Int32) -> Unit {
  backend_command_buffer_draw_instanced(_a0, _a1, _a2, _a3, _a4)
}

pub fn backend_render_pass_draw_mesh_tasks(_a0 : UInt64, _a1 : Int32, _a2 : Int32, _a3 : Int32) -> Unit {
  backend_command_buffer_draw_mesh_tasks(_a0, _a1, _a2, _a3)
}

pub fn backend_render_pass_push_constants_bytes(_a0 : UInt64, _a1 : UInt64, _a2 : Bytes, _a3 : Int32) -> Unit {
  backend_command_buffer_push_constants_bytes(_a0, _a1, _a2, _a3)
}

pub fn backend_render_pass_push_constants_floats(_a0 : UInt64, _a1 : UInt64, _a2 : FixedArray[Float], _a3 : Int32) -> Unit {
  backend_command_buffer_push_constants_floats(_a0, _a1, _a2, _a3)
}

pub fn backend_render_pass_push_constants_mat4(_a0 : UInt64, _a1 : UInt64, _a2 : @tycho_math.Mat4) -> Unit {
  backend_command_buffer_push_constants_mat4(_a0, _a1, _a2, 0)
}

pub fn backend_render_pass_set_scissor(_a0 : UInt64, _a1 : Int32, _a2 : Int32, _a3 : Int32, _a4 : Int32) -> Unit {
  backend_command_buffer_set_scissor(_a0, _a1, _a2, _a3, _a4)
}

pub fn backend_render_pass_set_stencil_reference(_a0 : UInt64, _a1 : Int32) -> Unit {
  backend_command_buffer_set_stencil_reference(_a0, _a1)
}

pub fn backend_render_pass_set_viewport(_a0 : UInt64, _a1 : Float, _a2 : Float, _a3 : Float, _a4 : Float) -> Unit {
  backend_command_buffer_set_viewport(_a0, _a1, _a2, _a3, _a4)
}

pub fn backend_render_pass_transition_for_sampling(_a0 : UInt64, _a1 : UInt64) -> Unit {
  backend_command_buffer_transition_for_sampling(_a0, _a1)
}

