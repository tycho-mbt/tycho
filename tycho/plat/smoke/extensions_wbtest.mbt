// Extension resolution: candidates must be filtered by what the loader reports,
// and an incomplete loader must be reported as "not supported" instead of
// enabling extensions that would make `vkCreateInstance` fail.

let lavapipe_x11 : Array[String] = [
  "VK_KHR_surface", "VK_KHR_xlib_surface", "VK_KHR_xcb_surface",
  "VK_EXT_debug_utils",
]

test "x11 resolves to xlib only" {
  let exts = @plat.surface_extensions_for(@plat.SurfaceKind::Xlib, lavapipe_x11)
  assert_eq(exts.length(), 2)
  assert_eq(exts[0], "VK_KHR_surface")
  assert_eq(exts[1], "VK_KHR_xlib_surface")
}

test "xcb is never advertised without being usable" {
  // A loader without VK_KHR_xcb_surface must not produce an xcb request.
  let no_xcb : Array[String] = ["VK_KHR_surface", "VK_KHR_xlib_surface"]
  let exts = @plat.surface_extensions_for(@plat.SurfaceKind::Xcb, no_xcb)
  assert_eq(exts.length(), 1)
  assert_false(@plat.surface_supported(@plat.SurfaceKind::Xcb, no_xcb))
}

test "supported kinds need every candidate" {
  assert_true(@plat.surface_supported(@plat.SurfaceKind::Xlib, lavapipe_x11))
  let missing_surface : Array[String] = ["VK_KHR_xlib_surface"]
  assert_false(@plat.surface_supported(@plat.SurfaceKind::Xlib, missing_surface))
}

test "web canvas has no vulkan surface" {
  let exts = @plat.surface_extensions_for(@plat.SurfaceKind::CanvasGpu, lavapipe_x11)
  assert_eq(exts.length(), 0)
  assert_false(@plat.surface_supported(@plat.SurfaceKind::CanvasGpu, lavapipe_x11))
}

test "metal also needs portability enumeration on apple" {
  let apple : Array[String] = [
    "VK_KHR_surface", "VK_EXT_metal_surface",
    "VK_KHR_portability_enumeration",
  ]
  assert_true(@plat.surface_supported(@plat.SurfaceKind::Metal, apple))
  let incomplete : Array[String] = ["VK_KHR_surface", "VK_EXT_metal_surface"]
  assert_false(@plat.surface_supported(@plat.SurfaceKind::Metal, incomplete))
}
