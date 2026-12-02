# Tycho Backend Matrix Architecture (v2)

This document describes the rendering backend matrix architecture for Tycho across MoonBit's **`native`** and **`js`** compilation targets, covering the active backends (**Vulkan**, **DX12**, **Metal**, **WebGPU-native**, **WebGPU-JS**) and the reserved extension seam for **iOS**.

## 1. Why the Previous Layout Stalled

MoonBit's virtual package system (`virtual(implement: "laplaceliu/tycho/rhi/backend")`) binds **one** implementation package per build target (`rhi/backend/native` for `native`, `rhi/backend/js` for `js`).

Previously, `tycho/rhi/backend/native` tried to implement every native backend inside one flat package:
- 7+ hand-maintained tagged unions (`NativeDevice`, `NativeSwap`, `NativeBuffer`, `NativeTexture`, `NativeSampler`, `NativePipeline`, `NativeCmd`),
- 180+ flat `backend_*` ABI functions manually switching on every union,
- Direct imports of Vulkan, WebGPU, DX12, and window FFI in the same package,
- Silent zero-returning skeleton stubs in `impl.mbt`.

Every time a backend was added or extended (DX12, WebGPU-native, Metal, mobile), every single resource table and ABI function had to be edited by hand, causing backends to drift and break each other.

## 2. Layered Architecture (Backend Matrix v2)

```
L5  Renderers & Apps      2d / 3d / ui / examples / tycho/app
                              │  (target-agnostic, zero graphics API imports)
L3  Typed RHI Core        tycho/rhi  (Device, Swapchain, Buffer, Texture, Pipeline, CommandBuffer)
                              │  (calls flat virtual ABI: tycho/rhi/backend)
L2  Thin Virtual Shims    tycho/rhi/backend/native        tycho/rhi/backend/js
                          (3 files: moon.pkg,             (3 files: moon.pkg,
                           router.mbt, abi_generated.mbt)  router.mbt, abi_generated.mbt)
                              │  (ZERO graphics API imports; 100% generated ABI forwarding)
L1.5 Driver Contract      tycho/rhi/driver
     & Router             (RhiDriver trait, DriverRouter, tagged handles, SlotTable, RegionPool)
                              │  (O(1) trait-object dispatch by 16-bit driver tag)
L1.5 Isolated Drivers     ┌────────────────┬───────────────┬───────────────────┬───────────────┐
                          │ driver/vulkan  │ driver/dx12   │ driver/wgpu_native│ driver/metal  │  (native)
                          │ (@vk + @wsi)   │ (@d3d12)      │ (tycho_webgpu/    │ (@mtl + @win) │
                          │                │               │  native + common) │               │
                          └────────────────┴───────────────┴───────────────────┴───────────────┘
                          ┌────────────────────────────────────────────────────────────────────┐
                          │ driver/wgpu_js  (tycho_webgpu/js + wgpu_common, supported="js")    │  (js)
                          └────────────────────────────────────────────────────────────────────┘
L1.5 WebGPU Shared Logic  tycho/rhi/driver/wgpu_common  (target-agnostic mappings, layout, WGSL validation)
L0   WebGPU L0 Module     webgpu/{types, native, js}    (one module, target-scoped subpackages)
L0   Metal L0 Module      metal/                        (laplaceliu/tycho_metal, dlopen + objc_msgSend)
L1   Pure Data Contracts  tycho/rhi/types               (BackendKind, ShaderLanguage, ExternalSurface, *Desc)
```

### WebGPU Native & JS Unification

Rather than splitting `webgpu-js` into a separate repository, the single L0 module `laplaceliu/tycho_webgpu` (`webgpu/`) is organized into target-scoped subpackages:
- `laplaceliu/tycho_webgpu/types`: pure MoonBit WebGPU enums, usage bitflags (`bits()` for C ABI + `js_bits()` for browser), descriptors, and WGSL word helpers (compiles on both `native` and `js`).
- `laplaceliu/tycho_webgpu/native`: `supported_targets = "native"`, `foreign_library` wrapping `webgpu.h` via `wgpu_stub.c`.
- `laplaceliu/tycho_webgpu/js`: `supported_targets = "js"`, typed opaque JS handle wrappers (`Device`, `Surface`, `Buffer`, `Texture`, `Sampler`, `RenderPipeline`, `ComputePipeline`, `CommandEncoder`, `RenderPass`, `ComputePass`) with zero global `globalThis` registries.
- `laplaceliu/tycho_webgpu` (root): backward-compatible native facade re-exporting `types` + `native`.

At L1.5, `tycho/rhi/driver/wgpu_common` (target-agnostic) owns all RHI ↔ WebGPU format/usage/blend/depth/stencil/vertex-layout mappings, `@group(0)` binding & emulated push-constant slot planning, WGSL word validation, and shared blit WGSL — consumed by both `driver/wgpu_native` (synchronous `webgpu.h` + `@win`) and `driver/wgpu_js` (asynchronous browser Promise lifecycle + dirty buffer flush).

### Key Architectural Invariants

1. **Isolated Driver Packages (`tycho/rhi/driver/*`)**
   - Each graphics API lives in its own MoonBit package and implements `pub(open) trait RhiDriver`.
   - No driver can ever import a sibling driver's graphics API bindings (enforced statically by `tools/check-gates.py` gate `driver-isolation`).
   - Adding or modifying a backend touches **only** its own driver package + 1 line in `router.mbt`.

2. **Tagged 64-bit Handles (`tycho/rhi/driver/handle.mbt`)**
   - `DriverRouter` packs every driver-local 1-based `SlotTable` ID with its 16-bit driver slot:
     ```
     handle = (driver_slot << 48) | local_id
     ```
   - `DriverRouter` routes every handle call in **O(1)** time (`drivers[handle_slot(id) - 1]`) with zero `match Native*` boilerplate.
   - Cross-backend handle misuse (e.g. passing a Vulkan buffer to a DX12 command buffer) is rejected automatically with an explicit error before reaching any driver.
   - Embedded handles inside descriptors (`PipelineDesc.bindless_heap`, `MeshPipelineDesc.bindless_heap`, `RenderTargetDesc.texture`/`resolve_texture`, `DepthTargetDesc.texture`, `RayGeometryDesc`, `RayInstanceDesc`) are unpacked and validated by `DriverRouter` centrally.

3. **Honest Default Methods (No Silent Stubs)**
   - Every optional method on `RhiDriver` has a default implementation that records an explicit `"<driver>: <feature> is not supported"` error and returns a failure sentinel (`0` or `-1`).
   - Drivers only override what they support; unsupported calls never silently return `0` and crash downstream.

4. **Generated Thin Virtual Shims**
   - `tools/gen-rhi-backend.py --abi-router-out <path>` generates `abi_generated.mbt` directly from `tycho/rhi/backend/pkg.mbti`.
   - Both `tycho/rhi/backend/native` and `tycho/rhi/backend/js` consist solely of `moon.pkg`, `router.mbt` (~15 lines), and `abi_generated.mbt`.

## 3. Current Matrix Status (`matrix.toml`)

| Target | Backend | Driver Package | Platforms | Status |
|---|---|---|---|---|
| `native` | `Vulkan` | `tycho/rhi/driver/vulkan` | Linux (X11/Wayland), Windows, macOS (MoltenVK), Android (NativeActivity, verified on emulator) | `verified` |
| `native` | `Dx12` | `tycho/rhi/driver/dx12` | Windows (Hardware & WARP + D3D12 Debug Layer) | `verified` |
| `native` | `WebGpu` | `tycho/rhi/driver/wgpu_native` | Linux (Lavapipe / Vulkan), Windows, macOS (`wgpu-native v29.0.1.1`) | `verified` |
| `native` | `Metal` | `tycho/rhi/driver/metal` | macOS (Apple Metal + `MTL_DEBUG_LAYER=1`), iOS (`CAMetalLayer` seam) | `verified` |
| `js` | `WebGpu` | `tycho/rhi/driver/wgpu_js` | Browser (`navigator.gpu`) | `verified` |

## 4. Platform & Native Backend Integration (Metal, WebGPU-native, iOS, Android)

All upper-layer contracts needed for Metal, WebGPU-native, iOS, and Android are in place in `tycho/rhi/types` and `tycho/plat`:
- `BackendKind::Metal`, `BackendKind::WebGpu`, `ShaderLanguage::Msl`, and `ShaderLanguage::Wgsl` (`tycho/rhi/types/types.mbt`)
- `ExternalSurface` & `ExternalSurfaceKind` (`MetalLayer`, `AndroidNativeWindow`, `Win32`, `Xlib`, `Xcb`, `Wayland`, `WebCanvas`, `Headless`) on `SwapchainDesc.external_surface`
- `@tycho_plat.Target` capability helpers (`supports_metal`, `supports_dx12`, `supports_webgpu`, `is_mobile`, `uses_external_surface`)
- Mobile touch & host lifecycle events (`TouchDown`, `TouchMove`, `TouchUp`, `SurfaceCreated`, `SurfaceDestroyed`, `AppSuspended`, `AppResumed`) in `tycho/plat/input.mbt`

### 4.1 Metal (macOS & iOS) — IMPLEMENTED & VERIFIED
- **L0 binding module**: `metal/` (`laplaceliu/tycho_metal`, `supported_targets = "native"`, `metal_stub.c`) dynamically loads `libobjc`, `Foundation`, `Metal`, and `QuartzCore` via `dlopen`/`dlsym` + `objc_msgSend` (zero Apple headers or `-framework` link flags, compiles cleanly on Linux/Windows/macOS).
- **Driver implementation**: `tycho/rhi/driver/metal` (`MetalDriver`, isolated from Vulkan/DX12/WebGPU by `driver-isolation`) implements full `RhiDriver`: `CAMetalLayer` swapchain (managed Cocoa window via `@win` and `ExternalSurfaceKind::MetalLayer`), Shared/Private buffers, 2D/Array/Cubemap/Mipmapped/MSAA textures, per-slot samplers (honest `supports_border_color` & `D24S8 -> Depth32Float_Stencil8` fallback), render & compute pipelines with `// TYCHO_MSL_META` binding reflection, MRT, depth-only shadow passes, stencil + dynamic ref, push constants (`[[buffer(30)]]`), Tier 2 Argument Buffer `BindlessHeap` (`[[buffer(21)]]`), indirect & indexed indirect draw, async `Fence` submission, timestamps, and GPU error accounting (`MTL_DEBUG_LAYER=1`).
- **MSL shader pipeline**: `tools/gen-msl-shaders.py` (SPIR-V -> SPIRV-Cross `--msl --msl-version 20400 --flip-vert-y`) generates `2d/shaders_msl.mbt`, `3d/shaders_msl.mbt`, and all 12 unified `examples/rhi/*/shaders_msl.mbt` selected automatically when `device.shader_language() == ShaderLanguage::Msl`.
- **CI verification**: Verified on `macos-15` (`Apple Paravirtual device`, `TYCHO_BACKEND=metal`, `MTL_DEBUG_LAYER=1`) via `python3 tools/run-ci-suite.py --mode metal --backend metal --require-pass 36` (36/36 passed, 0 validation errors, `2d/svg-icons` SSIM=0.9834).

### 4.2 WebGPU-Native (`wgpu-native v29.0.1.1`) — IMPLEMENTED & VERIFIED
- **L0 binding module**: `webgpu/` (`laplaceliu/tycho_webgpu/native`, `supported_targets = "native"`, `wgpu_stub.c`) runtime-loads `libwgpu_native.so` / `libwgpu_native.dylib` / `wgpu_native.dll` via `dlopen`/`LoadLibraryA` + `TYCHO_WGPU_LIB` (zero `cc-link-flags`; builds cleanly and returns `available() == false` when absent).
- **Driver implementation**: `tycho/rhi/driver/wgpu_native` (`WgpuNativeDriver`) + `tycho/rhi/driver/wgpu_common` (pure-MoonBit WGSL `@group(0)` reflector & binding planner) implements full `RhiDriver`: real adapter limits & optional features (`TimestampQuery`, `IndirectFirstInstance`, `MultiDrawIndirectCount`, `TextureBindingArray`, `AddressModeClampToBorder`), buffer readback & copy, compute pipelines & storage resources, MRT & depth-only shadow passes, comparison shadow samplers & depth bias, cubemaps & mipmapped cubemaps, texture arrays & subregions, dynamic viewport/scissor/stencil ref, emulated 256 B push constants, fullscreen resampling blits, indirect & indirect-count draw, `BindlessHeap` (`@group(1)` `binding_array`), `Fence` (`wgpuQueueOnSubmittedWorkDone`), timestamp query pools, error scopes & uncaptured validation error accounting (`device_validation_errors() == 0`), and honest `supports_ray_query = false` / `device_raytracing_tier = 0`.
- **WGSL shader pipeline**: `tools/gen-wgsl-shaders.py` (`glslangValidator` -> `naga`) generates `2d/shaders_wgsl.mbt` (including `prim2d_bindless`) and `--3d` generates `3d/shaders_wgsl.mbt` (all 29 3D shader variants), selected automatically by `3d/shader_choice.mbt` when `device.shader_language() == ShaderLanguage::Wgsl`.
- **CI verification**: Verified on GitHub Actions CI across Linux (`ubuntu-latest`, Lavapipe Vulkan `backend=6`, `2d/svg-icons` SSIM=0.9833), Windows (`windows-latest`, `wgpu_native.dll`, `2d/svg-icons` SSIM=0.9833), and macOS (`macos-15`, Apple Paravirtual Metal `backend=5`, `2d/svg-icons` SSIM=0.9834) via `python3 tools/run-ci-suite.py --mode webgpu --backend webgpu --require-pass 36` (36/36 passed on all 3 desktop OSes, 0 validation errors, `3d/gpu-driven` diff=0, `3d/brdf-fallback` diff=0).

### 4.3 iOS Host Integration
- Mobile hosts own the OS event loop (`UIApplication` / `CADisplayLink`).
- Add `tycho/plat/backend/ios` (or host bridge) implementing `plat/backend` to forward UIKit touch/lifecycle events (`TouchDown`/`TouchMove`/`TouchUp`, `SurfaceCreated`/`SurfaceDestroyed`, `AppSuspended`/`AppResumed`) and expose the `CAMetalLayer*` handle via `ExternalSurface::metal_layer(ptr, w, h, scale)`.
- `tycho/app` drives frames via host display-link callbacks instead of a blocking desktop `while !should_close()` loop.

### 4.4 Android Host Integration — IMPLEMENTED (see `docs/android-design.md`)
- `window/window_android.c` (NativeActivity + vendored `android_native_app_glue`) exports the desktop `tycho_win_*` ABI; `plat/backend/native` forwards unchanged, `tycho_window.Platform::Android` maps to `Os::Android` / `WindowSystem::Android` / `SurfaceKind::Android`. Lifecycle & touch arrive as the reserved `plat` events (codes 15–21).
- `window/wsi` creates the surface via `vkCreateAndroidSurfaceKHR` (`VK_KHR_android_surface`), both for the managed path (`Window::new` adopts the host `ANativeWindow`) and for `ExternalSurfaceKind::AndroidNativeWindow` injection (`create_surface_from_handles`).
- `vk_swapchain.mbt` recreates `VkSurfaceKHR` + `VkSwapchainKHR` on `SurfaceDestroyed` / `SurfaceCreated` while keeping the `VkDevice` and GPU resources alive (`surface_valid` / `owns_window`); `tycho/app` pauses on `AppSuspended` and resumes on `AppResumed`.
- Cross-build: `tools/android/` (NDK cc wrapper + mimalloc v2.1.7 rebuild + backtrace stub + aapt2 APK packaging); verify with `python3 tools/android/run-device-suite.py`.

## 5. Verification Gates

Run all architectural gates at any time:
```bash
python3 tools/check-gates.py
```
This checks:
- `examples-pure`
- `math-layering`
- `3d-layering`
- `rhi-layering`
- `driver-isolation` (L1.5 purity, thin shims, per-driver API isolation, JS target declaration)
- `example-overrides`
- `rhi-reexport`
- `matrix-cells`

## 6. Cross-Target Examples & Native/JS Image Parity (`laplaceliu/tycho_examples`)

All cross-target examples (`2d/*`, `3d/*`, `ui/*`, `geometry/*`, `nurbs/*`, `general/3d-hud`, and the 12 unified cross-backend `rhi/*` scenes) follow a uniform 3-package structure:
- `examples/<cat>/<name>/`: target-agnostic `library` (`scene.mbt`, `pub async fn run()`, zero virtual overrides, zero L0 graphics/window API imports), driven by `examples/exwin` (`--backend`, `--screenshot`, `--window`, `--size`, `--frames`) and `examples/exwin_rhi` (`open_device`, `read_texture`, `select_shaders`, `next_frame_async` backed by `tycho/app`).
- `examples/<cat>/<name>/native/`: thin `supported_targets = "native"` executable overriding `rhi/backend/native` + `plat/backend/native`.
- `examples/<cat>/<name>/js/`: thin `supported_targets = "js"` executable overriding `rhi/backend/js` + `plat/backend/js`.

Both native (`--screenshot <path>`) and browser JS (`TYCHO_SCREENSHOT=/capture.png` via `tycho_io`'s in-page file map + preloaded fonts at `/fonts/<canonical>`) run the exact same `exwin` 800x600 letterbox + pure-MoonBit PNG encoder. Automated pixel & 8x8 windowed SSIM parity between native Vulkan and real Chrome WebGPU is verified with:
```bash
VK_DRIVER_FILES=/usr/share/vulkan/icd.d/lvp_icd.json xvfb-run -a \
    python3 tools/verify-js-parity.py --all-runnable
```
Note on AOT shader pipelines: `2d/` and `3d/` ship reproducible AOT shader tables for all four backend languages — SPIR-V (`tools/gen-glsl-shaders.py`), DXIL (`tools/gen-dxil-shaders.py`), MSL 2.4 (`tools/gen-msl-shaders.py`), and WGSL (`tools/gen-wgsl-shaders.py` / `--3d`). All 36 unified examples (`smoke` + 12 `rhi/*` + 2 `2d/*` + 2 `ui/*` + 19 `3d/*`) are verified end-to-end across Vulkan, DX12 (Windows WARP), Metal (`macos-15`), and WebGPU-native (`wgpu-native v29.0.1.1`).
