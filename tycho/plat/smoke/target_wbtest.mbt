// Target capability rules that must hold on every host, independent of the
// backend the tests happen to run on.
//
// The tests live in `smoke/` rather than next to `target.mbt` because a virtual
// package's override may only be declared by the package being built, and tests
// build an executable. `smoke` already declares the native backend.

test "web targets have no vulkan" {
  let target : @plat.Target = { os: Web, window_system: Canvas }
  assert_false(target.supports_vulkan())
}

test "desktop targets support vulkan" {
  let linux : @plat.Target = { os: Linux, window_system: Wayland }
  let windows : @plat.Target = { os: Windows, window_system: Win32 }
  let macos : @plat.Target = { os: MacOS, window_system: Cocoa }
  assert_true(linux.supports_vulkan())
  assert_true(windows.supports_vulkan())
  assert_true(macos.supports_vulkan())
}

test "mobile targets support vulkan" {
  let android : @plat.Target = { os: Android, window_system: Android }
  let ios : @plat.Target = { os: IOS, window_system: UIKit }
  assert_true(android.supports_vulkan())
  assert_true(ios.supports_vulkan())
}

test "names are stable for logging" {
  assert_eq(@plat.Os::MacOS.name(), "macos")
  assert_eq(@plat.WindowSystem::UIKit.name(), "uikit")
  assert_eq(@plat.SurfaceKind::CanvasGpu.name(), "canvas-gpu")
}
