// Target-agnostic tests for the RHI driver layer (SlotTable, tagged handles,
// DriverRouter dispatch, cross-backend guards, and default unsupported errors).

priv struct FakeDriver {
  backend_kind : @types.BackendKind
  label : String
  mut err : String
  devices : SlotTable[String]
  buffers : SlotTable[Int]
  cmds : SlotTable[String]
}

fn FakeDriver::new(kind : @types.BackendKind, label : String) -> FakeDriver {
  {
    backend_kind: kind,
    label,
    err: "",
    devices: SlotTable::new(),
    buffers: SlotTable::new(),
    cmds: SlotTable::new(),
  }
}

impl RhiDriver for FakeDriver with kind(self) {
  self.backend_kind
}

impl RhiDriver for FakeDriver with name(self) {
  self.label
}

impl RhiDriver for FakeDriver with last_error(self) {
  self.err
}

impl RhiDriver for FakeDriver with set_error(self, msg) {
  self.err = msg
}

impl RhiDriver for FakeDriver with device_new_desc(self, desc) {
  self.devices.insert(desc.app_name)
}

impl RhiDriver for FakeDriver with device_destroy(self, id) {
  let _ = self.devices.remove(id)
}

impl RhiDriver for FakeDriver with device_capabilities(self, id) {
  match self.devices.get(id) {
    Some(app) => { ..empty_capabilities(), device_name: "\{self.label}:\{app}" }
    None => empty_capabilities()
  }
}

impl RhiDriver for FakeDriver with device_create_buffer_usage(
  self,
  _dev,
  size,
  _usage,
  _loc,
) {
  self.buffers.insert(size)
}

impl RhiDriver for FakeDriver with buffer_size(self, id) {
  match self.buffers.get(id) {
    Some(sz) => sz
    None => 0
  }
}

impl RhiDriver for FakeDriver with device_begin_commands(self, _dev) {
  self.cmds.insert("cmd")
}

impl RhiDriver for FakeDriver with command_buffer_bind_vertex(
  self,
  _cmd,
  _slot,
  buf,
  _off,
) {
  match self.buffers.get(buf) {
    Some(_) => ()
    None => self.err = "missing buffer"
  }
}

test "tagged handles pack and unpack cleanly" {
  assert_eq(pack_handle(0, (1 : UInt64)), (0 : UInt64))
  assert_eq(pack_handle(1, (0 : UInt64)), (0 : UInt64))
  let h = pack_handle(3, (42 : UInt64))
  assert_eq(handle_slot(h), 3)
  assert_eq(handle_local(h), (42 : UInt64))
}

test "SlotTable recycles freed slots without leaking indices" {
  let table : SlotTable[String] = SlotTable::new()
  let a = table.insert("a")
  let b = table.insert("b")
  assert_eq(a, (1 : UInt64))
  assert_eq(b, (2 : UInt64))
  assert_eq(table.active_count(), 2)
  assert_eq(table.remove(a), Some("a"))
  assert_eq(table.active_count(), 1)
  assert_eq(table.get(a), None)
  let c = table.insert("c")
  assert_eq(c, (1 : UInt64))
  assert_eq(table.get(c), Some("c"))
  assert_eq(table.active_count(), 2)
}

test "DriverRouter dispatches by BackendKind and guards cross-backend handles" {
  let vk : &RhiDriver = FakeDriver::new(@types.BackendKind::Vulkan, "vulkan")
  let dx : &RhiDriver = FakeDriver::new(@types.BackendKind::Dx12, "dx12")
  let router = DriverRouter::new([vk, dx])

  let d_vk = router.device_new_desc(
    @types.DeviceDesc::new("app", backend=@types.BackendKind::Vulkan),
  )
  let d_dx = router.device_new_desc(
    @types.DeviceDesc::new("app", backend=@types.BackendKind::Dx12),
  )
  assert_true(d_vk != (0 : UInt64))
  assert_true(d_dx != (0 : UInt64))
  assert_eq(router.device_backend(d_vk), @types.BackendKind::Vulkan)
  assert_eq(router.device_backend(d_dx), @types.BackendKind::Dx12)
  assert_eq(router.device_capabilities(d_vk).device_name, "vulkan:app")
  assert_eq(router.device_capabilities(d_dx).device_name, "dx12:app")

  // Unregistered Metal backend fails honestly instead of substituting Vulkan.
  let d_mtl = router.device_new_desc(
    @types.DeviceDesc::new("app", backend=@types.BackendKind::Metal),
  )
  assert_eq(d_mtl, (0 : UInt64))
  assert_true(router.last_error().contains("metal"))

  // Cross-backend buffer on Vulkan command buffer is rejected at the router.
  let cmd_vk = router.device_begin_commands(d_vk)
  let buf_dx = router.device_create_buffer(d_dx, 64, @types.BufferKind::Vertex)
  assert_eq(router.buffer_size(buf_dx), 64)
  router.command_buffer_bind_vertex(cmd_vk, 0, buf_dx, 0)
  assert_true(router.last_error().contains("cross-backend"))

  // Default unsupported method returns deterministic error instead of silent 0.
  let ts = router.device_create_timestamp_pool(d_vk, 2)
  assert_eq(ts, (0 : UInt64))
  assert_true(router.last_error().contains("timestamp"))
}

test "DriverRouter fallback mode routes default Vulkan desc to single JS driver" {
  let wgpu : &RhiDriver = FakeDriver::new(@types.BackendKind::WebGpu, "wgpu-js")
  let router = DriverRouter::new([wgpu], allow_default_fallback=true)
  let dev = router.device_new("browser-app", false)
  assert_true(dev != (0 : UInt64))
  assert_eq(router.device_backend(dev), @types.BackendKind::WebGpu)
  assert_eq(router.device_capabilities(dev).device_name, "wgpu-js:browser-app")
}
