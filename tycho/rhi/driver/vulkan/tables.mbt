// Isolated Vulkan 1.3 resource tables (SlotTable-backed, with slot recycling)
// and error / validation-counter state.

const MAX_FRAMES : Int = 2

const SETS_PER_FRAME : Int = 16

let g_last_error : Ref[String] = Ref("")

let g_vk_validation_errors : Ref[Int32] = Ref((0 : Int32))

let g_devices : @driver.SlotTable[VkDeviceState] = @driver.SlotTable::new()

let g_buffers : @driver.SlotTable[VkBufferState] = @driver.SlotTable::new()

let g_textures : @driver.SlotTable[VkTextureState] = @driver.SlotTable::new()

let g_samplers : @driver.SlotTable[VkSamplerState] = @driver.SlotTable::new()

let g_pipelines : @driver.SlotTable[VkPipelineState] = @driver.SlotTable::new()

let g_swaps : @driver.SlotTable[VkSwapState] = @driver.SlotTable::new()

let g_cmds : @driver.SlotTable[VkCmdState] = @driver.SlotTable::new()

let g_fences : @driver.SlotTable[VkFenceState] = @driver.SlotTable::new()

let g_timestamps : @driver.SlotTable[VkTimestampPoolState] = @driver.SlotTable::new()

let g_bindless : @driver.SlotTable[VkBindlessHeapState] = @driver.SlotTable::new()

fn set_error(msg : String) -> Unit {
  g_last_error.val = msg
}

fn get_error() -> String {
  g_last_error.val
}

fn store_device(state : VkDeviceState) -> UInt64 {
  g_devices.insert(state)
}

fn peek_vulkan(id : UInt64) -> VkDeviceState? {
  g_devices.get(id)
}

fn remove_device(id : UInt64) -> VkDeviceState? {
  g_devices.remove(id)
}

fn store_buffer(state : VkBufferState) -> UInt64 {
  g_buffers.insert(state)
}

fn peek_vk_buffer(id : UInt64) -> VkBufferState? {
  g_buffers.get(id)
}

fn remove_buffer(id : UInt64) -> VkBufferState? {
  g_buffers.remove(id)
}

fn store_texture(state : VkTextureState) -> UInt64 {
  g_textures.insert(state)
}

fn peek_vk_texture(id : UInt64) -> VkTextureState? {
  g_textures.get(id)
}

fn remove_texture(id : UInt64) -> VkTextureState? {
  g_textures.remove(id)
}

fn store_sampler(state : VkSamplerState) -> UInt64 {
  g_samplers.insert(state)
}

fn peek_vk_sampler(id : UInt64) -> VkSamplerState? {
  g_samplers.get(id)
}

fn remove_sampler(id : UInt64) -> VkSamplerState? {
  g_samplers.remove(id)
}

fn store_pipeline(state : VkPipelineState) -> UInt64 {
  g_pipelines.insert(state)
}

fn peek_vk_pipeline(id : UInt64) -> VkPipelineState? {
  g_pipelines.get(id)
}

fn remove_pipeline(id : UInt64) -> VkPipelineState? {
  g_pipelines.remove(id)
}

fn store_swap(state : VkSwapState) -> UInt64 {
  g_swaps.insert(state)
}

fn peek_vk_swap(id : UInt64) -> VkSwapState? {
  g_swaps.get(id)
}

fn remove_swap(id : UInt64) -> VkSwapState? {
  g_swaps.remove(id)
}

fn store_cmd(state : VkCmdState) -> UInt64 {
  g_cmds.insert(state)
}

fn peek_vk_cmd(id : UInt64) -> VkCmdState? {
  g_cmds.get(id)
}

fn remove_cmd(id : UInt64) -> VkCmdState? {
  g_cmds.remove(id)
}

fn store_fence(state : VkFenceState) -> UInt64 {
  g_fences.insert(state)
}

fn peek_fence(id : UInt64) -> VkFenceState? {
  g_fences.get(id)
}

fn remove_fence(id : UInt64) -> VkFenceState? {
  g_fences.remove(id)
}
