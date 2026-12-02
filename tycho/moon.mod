name = "laplaceliu/tycho"

version = "0.12.3"

license = "Apache-2.0"

readme = "README.md"

repository = "https://github.com/tycho-mbt/tycho"

preferred_target = "native"

description = "Tycho RHI — unified pure-MoonBit render hardware interface: Vulkan 1.3, Direct3D 12, Metal, and WebGPU (native + browser) drivers behind one virtual ABI"

keywords = [ "graphics", "rhi", "vulkan", "dx12", "metal", "webgpu", "gpu", "tycho" ]

import {
  "laplaceliu/tycho_vulkan@0.9.0",
  "laplaceliu/tycho_dx12@0.1.1",
  "laplaceliu/tycho_metal@0.1.1",
  "laplaceliu/tycho_webgpu@0.1.1",
  "laplaceliu/tycho_window@0.10.1",
  "laplaceliu/tycho_shader@0.10.0",
  "laplaceliu/tycho_math@0.10.0",
}
