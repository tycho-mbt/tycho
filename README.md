# Tycho — Pure-MoonBit Native & Browser Graphics Stack

> Build Vulkan, Direct3D 12, Metal & WebGPU graphics in pure MoonBit — one stack for the RHI, 2D, 3D and UI, on desktop, Android and in the browser — with **zero user C**, packaged cleanly for [mooncakes.io](https://mooncakes.io) under the `laplaceliu/*` namespace.

![Tycho 3D PBR Showcase — Cook-Torrance GGX, Cubemap IBL, PCF Shadows, HDR Bloom & ACES](https://raw.githubusercontent.com/tycho-mbt/examples/main/rhi/pbr-showcase/screenshot.png)

*Rendered in pure MoonBit via `examples/rhi/pbr-showcase`.*

![Tycho 2D SDF UI Batcher — Per-Corner Rounded Rects, Analytical Shadows, Texture Atlas & Hardware Scissor](https://raw.githubusercontent.com/tycho-mbt/examples/main/rhi/2d-sdf-batch/screenshot.png)

*2D SDF UI batching & high-frequency `CpuToGpu` ring-SSBO benchmark via `examples/rhi/2d-sdf-batch`.*

![Tycho 2D Engine Showcase — Stencil-then-Cover Paths, Gradients, TrueType Text & Frosted Backdrop Blur](https://raw.githubusercontent.com/tycho-mbt/examples/main/2d/showcase/screenshot.png)

*`laplaceliu/tycho_2d` showcase via `examples/2d/showcase`.*

![Tycho UI Declarative Gallery — Three-Tree Widgets, Signals, Controls & 100K Virtual ListView](https://raw.githubusercontent.com/tycho-mbt/examples/main/ui/gallery/screenshot.png)

*`laplaceliu/tycho_ui` declarative gallery via `examples/ui/gallery`.*

![Tycho 3D Layer — binary glTF, physical glass, thin-film iridescence, HDR sky & spot shadows](https://raw.githubusercontent.com/tycho-mbt/examples/main/3d/iridescence-lamp/screenshot.png)

*`laplaceliu/tycho_3d` layer via `examples/3d/iridescence-lamp` (three.js `webgl_loader_gltf_iridescence` port).*

![Tycho NURBS CAD Gallery — extrude, revolve, sweep, loft and a bored beveled gear rendered through tycho_3d](https://raw.githubusercontent.com/tycho-mbt/examples/main/nurbs/surfaces/screenshot.png)

*`laplaceliu/tycho_nurbs` CAD gallery via `examples/nurbs/surfaces`: four tensor-product surfaces plus a gear from a 2D NURBS profile, tessellated onto the R3D pipeline.*

[![Frog Ferry — autopiloted 30 s gameplay session](https://raw.githubusercontent.com/tycho-mbt/examples/main/general/frog-ferry/screenshot.png)](https://raw.githubusercontent.com/tycho-mbt/examples/main/general/frog-ferry/frog-ferry.mp4)

*`Frog Ferry` — a complete pond game in pure MoonBit (3D world + 2D HUD composition) via `examples/general/frog-ferry`. Click the frame to watch the 30 s gameplay clip, recorded from the example's own headless render path ([example README](https://github.com/tycho-mbt/examples/blob/main/general/frog-ferry/README.md)).*

## What's New

- **WebGPU, native *and* browser** — `laplaceliu/tycho_webgpu` (0.1) binds the standard
  `webgpu.h` C ABI and runtime-loads `wgpu-native v29.0.1.1` or Dawn (no import library, no link
  flags, no build-time SDK). `tycho/rhi/driver/wgpu_native` + `wgpu_common` implements the full
  RHI (`36/36` verified across Linux, Windows, and macOS CI with 0 validation errors:
  `examples/webgpu/smoke`, 12/12 unified `examples/rhi/*`, `2d/svg-icons` SSIM=0.9833–0.9834,
  `2d/showcase`, `ui/*`, and 19/19 `examples/3d/*`, driven by WGSL shaders from
  `tools/gen-wgsl-shaders.py` / `--3d`), while the `js` target renders pixel-checked frames in
  Chrome through `navigator.gpu`.
- **Native Metal (macOS)** — `laplaceliu/tycho_metal` (`metal/`) binds Metal,
  QuartzCore (`CAMetalLayer`), and Foundation via pure C99 `dlopen` + `objc_msgSend` (zero
  Apple headers or `-framework` link flags), and `tycho/rhi/driver/metal` implements the full
  RHI (`36/36` verified on `macos-15` with `MTL_DEBUG_LAYER=1` and 0 validation errors:
  `examples/metal/smoke`, 12/12 unified `examples/rhi/*`, `2d/svg-icons` SSIM=0.9834,
  `2d/showcase`, `ui/*`, and 19/19 `examples/3d/*`, driven by MSL 2.4 shaders from
  `tools/gen-msl-shaders.py`).
- **One RHI, five matrix cells** — `RhiDriver` + `DriverRouter` sit behind a virtual ABI
  (`tycho/rhi/backend`), with Vulkan, DX12, Metal, wgpu-native and wgpu-js as isolated
  drivers in `tycho/rhi/driver/*`. `2d`, `3d` and `ui` draw through that seam, so the same scene
  code runs on desktop GPUs (Linux, Windows, macOS) and in the browser; `matrix.toml` records
  each cell's status and `tools/check-gates.py` keeps the layering honest. See
  [docs/backend-matrix.md](docs/backend-matrix.md).
- **Android** — the `native + Vulkan` cell cross-builds through the NDK toolchain: headless
  `adb` runs over the whole example suite, NativeActivity APKs render on screen, touch is mapped
  to mouse events, and a GameActivity host is packaged by
  `tools/android/package-gameactivity-apk.py` (offscreen readback verified; on-screen
  compositing still in progress).
- **`laplaceliu/tycho_3d` (0.13)** — a three.js-inspired 3D layer on top of the RHI: arena scene graph
  with generation-checked `NodeId`s, glTF/binary-glTF loading, `AnimationClip` / `AnimationMixer`,
  forward PBR with split-sum IBL, shadow atlas, TAA, SSAO, MSAA, bloom + ACES, physical
  clearcoat/sheen/iridescence/transmission, GPU skinning, morph targets, distance LOD, automatic
  instancing, GPU-driven culling, picking with a per-mesh BVH, and `ShaderMaterial`-style custom
  shader pipelines.
- **`laplaceliu/tycho_geometry` (0.11.1)** — zero-dependency mesh data layer: canonical
  `MeshData`, parametric primitives (box/sphere/cylinder/cone/torus/tube/capsule/plane,
  `catmull_rom_chain`, …), merging/transform/normal utilities and geometry-only glTF/OBJ IO.
  Compiles on `native`, `wasm` and `js`.
- **`laplaceliu/tycho_nurbs` (0.1)** — zero-dependency pure-MoonBit B-spline/NURBS kernel: a
  math-only generic `BSpline[V]` core (NURBS as a homogeneous 4D projection, so one algorithm set
  serves curves/surfaces and 2D/3D), knot algebra (insert/remove, split, degree elevate/reduce,
  Bézier decomposition), exact arc length, interpolation/least-squares fitting,
  `extrude`/`revolve`/`sweep`/`loft`, closest-point projection, curve/curve-surface/surface-surface
  intersection, and a 2D offset/boolean/fillet + CDT toolkit. The optional
  **`laplaceliu/tycho_nurbs_mesh` (0.1)** adapter converts Double tessellations into
  `tycho_geometry::MeshData` for rendering, keeping the core math-only. Compiles on `native`,
  `wasm` and `js`.
- **`laplaceliu/tycho_image` (0.10)** — pure-MoonBit `stb_image` v2.34 decoder (PNG, JPEG, BMP,
  TGA, GIF, PSD, HDR, PNM) plus `Image` helpers; the C `stb_image.h` shim is gone.
- **`laplaceliu/tycho_io` (0.1)** — the four-function IO seam `tycho_image` needed: `read_file`,
  `write_file`, `asset_exists` and `now_ms`, implemented per target (POSIX + executable-directory
  walk-up on `native`, an in-page virtual file system on `js`) instead of through the
  native-only shader stub, so image decoding builds for the browser too.
- **DX12 is complete** — the generated full-surface COM layer covers 125 interfaces / 2753 methods
  (100% of `d3d12.h` + `dxgi*.h`) behind coverage gates, with raw device/command-list/DXGI/state
  examples, ray query and a live Vulkan↔DX12 shared-memory + fence interop example.
- **One example contract** — `examples/exwin` owns the CLI, window and 800x600 capture policy for
  every example, and each example verifies headless before it ever opens a window.
- **`Frog Ferry`** — a full game example (pond, rowboat physics, frog tower, day cycle, HUD) that
  cross-checks gameplay state, ships a screenshot and a recorded gameplay video.

## Repository Layout

The RHI core lives in this repository; every other module is its own repository
under the [`tycho-mbt`](https://github.com/tycho-mbt) organisation, mounted as a
git submodule exactly where `moon.work` expects it. One `python3 tools/build.py`
still builds the whole stack.

| Directory | Repository | Module |
|---|---|---|
| `tycho/` | **this repository** | `laplaceliu/tycho` (RHI) |
| `metal/` | **this repository** | `laplaceliu/tycho_metal` (native Metal L0) |
| `vulkan/` | [`tycho-mbt/vulkan`](https://github.com/tycho-mbt/vulkan) | `laplaceliu/tycho_vulkan` |
| `dx12/` | [`tycho-mbt/dx12`](https://github.com/tycho-mbt/dx12) | `laplaceliu/tycho_dx12` |
| `webgpu/` | [`tycho-mbt/webgpu`](https://github.com/tycho-mbt/webgpu) | `laplaceliu/tycho_webgpu` |
| `window/` | [`tycho-mbt/window`](https://github.com/tycho-mbt/window) | `laplaceliu/tycho_window` |
| `shader/` | [`tycho-mbt/shader`](https://github.com/tycho-mbt/shader) | `laplaceliu/tycho_shader` |
| `io/` | [`tycho-mbt/io`](https://github.com/tycho-mbt/io) | `laplaceliu/tycho_io` |
| `image/` | [`tycho-mbt/image`](https://github.com/tycho-mbt/image) | `laplaceliu/tycho_image` |
| `math/` | [`tycho-mbt/math`](https://github.com/tycho-mbt/math) | `laplaceliu/tycho_math` |
| `geometry/` | [`tycho-mbt/geometry`](https://github.com/tycho-mbt/geometry) | `laplaceliu/tycho_geometry` |
| `nurbs/` | [`tycho-mbt/nurbs`](https://github.com/tycho-mbt/nurbs) | `laplaceliu/tycho_nurbs` |
| `nurbs_mesh/` | [`tycho-mbt/nurbs_mesh`](https://github.com/tycho-mbt/nurbs_mesh) | `laplaceliu/tycho_nurbs_mesh` |
| `3d/` | [`tycho-mbt/3d`](https://github.com/tycho-mbt/3d) | `laplaceliu/tycho_3d` |
| `2d/` | [`tycho-mbt/2d`](https://github.com/tycho-mbt/2d) | `laplaceliu/tycho_2d` |
| `ui/` | [`tycho-mbt/ui`](https://github.com/tycho-mbt/ui) | `laplaceliu/tycho_ui` |
| `codegen/` | [`tycho-mbt/codegen`](https://github.com/tycho-mbt/codegen) | `laplaceliu/tycho_codegen` *(not published)* |
| `examples/` | [`tycho-mbt/examples`](https://github.com/tycho-mbt/examples) | `laplaceliu/tycho_examples` *(not published)* |

```bash
# First checkout
git clone --recurse-submodules git@github.com:tycho-mbt/tycho.git

# Existing checkout that predates the split
git submodule update --init --recursive
```

A change that spans modules lands in the module repository first; the commit here
then only moves the recorded pointer, so a partial push leaves the tree
referring to commits nobody else can fetch:

```bash
git -C math commit -am "feat(math): ..." && git -C math push
git add math && git commit -m "chore: bump math"      # records the new SHA
```

`tycho/` is the only module whose sources live next to this README, so it never
needs a pointer bump.

## Backends & Targets

One virtual RHI ABI (`tycho/rhi/backend`) is served by target-selected packages,
and the drivers behind it are peers: each lives in `tycho/rhi/driver/`, registers
with `DriverRouter`, and only sees the contract in `tycho/rhi/types`. `matrix.toml`
lists every (compilation target × backend) cell with its verification status — this
table is that file, rendered:

| Target | Backend | Driver | Platforms | Status |
|---|---|---|---|---|
| `native` | Vulkan 1.3 | `driver/vulkan` | Linux (X11 / Wayland), Windows, macOS (MoltenVK), Android | **verified** |
| `native` | Direct3D 12 | `driver/dx12` | Windows | **verified** |
| `native` | Metal | `driver/metal` | macOS (iOS seam) | **verified** |
| `native` | WebGPU (`webgpu.h` → `wgpu-native v29.0.1.1` / Dawn) | `driver/wgpu_native` + `driver/wgpu_common` | Linux, Windows, macOS | **verified** |
| `js` | WebGPU (`navigator.gpu`) | `driver/wgpu_js` + `driver/wgpu_common` | browser | **verified** |

- `verified` — a frame has been rendered and its pixels checked on that cell.
- `compiles` — the driver builds, links and routes through `DriverRouter`.
- `planned` — the seam and contract exist, the implementation does not.

The rest of the RHI module is layered the same way: `tycho/app` owns the frame
loop (and is the only place that knows a browser device starts *pending* and how to
wait for it without blocking the promise), `tycho/pool` holds the `FrameRing`
double-slot upload ring and the `RtPool` render-target pool shared by `2d`/`3d`,
and `tycho/plat` carries the window, typed input/events, Vulkan surface, and
`CAMetalLayer` extensions. The `laplaceliu/tycho` root facade re-exports all of them, so consumers
still write `@tycho.Device` and nothing else.

Browser builds are ordinary `moon build --target js`:

```bash
moon check --target js                            # the whole module must type-check for the browser
moon build --target js tycho/rhi/smoke_js         # RHI over navigator.gpu
moon build --target js 2d/smoke_js                # 2D engine
node tools/smoke-js.js                            # headed Chrome; checks the rendered pixels
python3 tools/verify-js-parity.py --all-runnable  # native PNG vs browser PNG (MAE + windowed SSIM)
```

`tools/verify-js-parity.py` renders the same cross-target example twice — native
under Vulkan and inside real Chrome WebGPU — and compares the exported PNGs, so
"the browser backend draws the same picture" is a measurement rather than a claim.

## Architecture (Multi-Module Workspace)

| Module (`mooncakes.io`) | Directory | Purpose | Native Link Deps |
|---|---|---|---|
| `laplaceliu/tycho_vulkan` | `vulkan/` | Pure-MoonBit Vulkan bindings generated from `vk.xml` 1.4.363 (root package, headers vendored in-package: no Vulkan SDK needed; runtime loads `libvulkan.so.1` / `vulkan-1.dll` / `libvulkan.1.dylib` / `MoltenVK` dynamically) | *(none)* |
| `laplaceliu/tycho_dx12` | `dx12/` | Pure-MoonBit Direct3D 12 bindings: device, command list, DXIL pipeline, render target + readback, resource-state tracking, DXGI flip-model swapchain, plus a generated **full-surface** COM dispatch layer (125 interfaces / 2753 methods, 100% of d3d12.h + dxgi*.h, with a coverage gate); runtime loads `d3d12.dll` / `dxgi.dll`, no import libs | *(none)* |
| `laplaceliu/tycho_metal` | `metal/` | Pure-MoonBit + C99 `dlopen`/`objc_msgSend` native Apple Metal bindings (`MTLDevice`, `CAMetalLayer`, Tier 2 Argument Buffers, render/compute/blit encoders, fences, timestamps; zero Apple headers or `-framework` link flags, compiles cleanly on macOS, Linux, and Windows) | *(none)* |
| `laplaceliu/tycho_webgpu` | `webgpu/` | Pure-MoonBit WebGPU bindings over the standard `webgpu.h` C ABI, runtime-loaded from wgpu-native or Dawn (no import library, no link flags, no build-time SDK); `native/` drives wgpu-native/Dawn, `js/` drives `navigator.gpu`, and the two share the standard subset so one WGSL pipeline description serves both | *(none)* |
| `laplaceliu/tycho_window` | `window/` | Thin native window + input events + Vulkan WSI surface helper across Linux (Wayland/X11 via `dlopen`), Windows (Win32 via `LoadLibraryA`), and macOS (Cocoa + `CAMetalLayer` via `dlopen`) | *(none)* |
| `laplaceliu/tycho_shader` | `shader/` | GLSL (`glslangValidator`), Slang (`slangc`), pure-MoonBit SPIR-V reflection (`reflect_spirv`), & PPM/BMP/PNG/HDR image helpers | *(none)* |
| `laplaceliu/tycho_io` | `io/` | Backend-neutral file, asset and clock seam: `read_file` / `write_file` / `asset_exists` / `now_ms`, one implementation per target — POSIX file system with an executable-directory walk-up (12 levels) on `native` via a small C stub, an in-page virtual file system on `js` — so `tycho_image` and everything above it never inherit a native-only edge | *(none)* |
| `laplaceliu/tycho` | `tycho/` | Unified pure-MoonBit RHI over Vulkan 1.3 dynamic rendering, sync2, 2 frames-in-flight, free-list sub-allocator, auto-reflected pipelines (`from_spirv`), MRT, mipmaps, storage images, bindless, mesh shaders, inline Ray Query (BLAS/TLAS), stencil state, GPU timestamps, and custom `ShaderMaterial` pipelines with aligned UBO slots; typed math seams via `tycho_math` (`push_constants_mat4`, `RayInstanceDesc::from_affine3`); `BackendKind::{Vulkan, Dx12, Metal, WebGpu}` are resolved by `DriverRouter` into the isolated drivers in `tycho/rhi/driver/*` (including verified `MetalDriver` over `CAMetalLayer` + MSL 2.4 + Tier 2 Argument Buffer bindless, and `Dx12Driver` over DX12/WARP); a cell with no registered driver raises `BackendUnsupported` instead of silently doing nothing | *(none)* |
| `laplaceliu/tycho_math` | `math/` | Zero-dependency pure-MoonBit fixed-dimension graphics & geometry math: `Vec2/3/4`, `IVec`/`UVec`, `Quat`, column-major `Mat2/3/4`, `Affine2/3`, `Transform`, clip-space-aware projections, `Ray`/`Aabb`/`Frustum`, std140/std430 packing, batch kernels | *(none)* |
| `laplaceliu/tycho_geometry` | `geometry/` | Zero-dependency CPU content layer: canonical `MeshData` (positions/normals/uvs/indices + optional tangents, colors, skin, morph targets), parametric primitive generators, merge/transform/line/tube utilities, and geometry-only glTF/OBJ parsing; no GPU dependency, runs on `native` / `wasm` / `js` | *(none)* |
| `laplaceliu/tycho_nurbs` | `nurbs/` | Zero-dependency pure-MoonBit B-spline/NURBS kernel: a **math-only** generic `BSpline[V]` core (NURBS = homogeneous 4D projection, so one algorithm set serves curves/surfaces and 2D/3D), exact knot algebra (insert/remove, split, degree elevate/reduce, Bézier decomposition), arc length, interpolation/least-squares fitting, `extrude`/`revolve`/`sweep`/`loft`, closest-point projection, curve/curve-surface/surface-surface intersection, and a 2D offset/boolean/fillet + CDT toolkit; runs on `native` / `wasm` / `js` | *(none)* |
| `laplaceliu/tycho_nurbs_mesh` | `nurbs_mesh/` | Optional ports-&-adapters **mesh adapter**: down-casts Double-precision `tycho_nurbs` tessellations into `tycho_geometry::MeshData` (the only place that knows geometry), so the NURBS core stays math-only; render consumers (`tycho_3d`) take this, pure CAD/analysis takes only the core | *(none)* |
| `laplaceliu/tycho_image` | `image/` | Typed image IO: pure-MoonBit `stb_image` v2.34 decoder (PNG/JPEG/BMP/TGA/GIF/PSD/HDR/PNM + zlib), `Image`/`ImageFormat` helpers, and golden-data parity with the upstream C implementation | *(none)* |
| `laplaceliu/tycho_2d` | `2d/` | Skia/Impeller-inspired pure-MoonBit 2D engine: `Canvas`/`DisplayList`, AOT embedded SPIR-V / DXIL / MSL pipelines, Tier-1 SDF/gradient/atlas batcher, pure-MoonBit TrueType + built-in font & `Paragraph` layout, Tier-2 Stencil-then-Cover paths & strokes, `save_layer`, and Gaussian `BackdropFilter` blur | *(none)* |
| `laplaceliu/tycho_3d` | `3d/` | three.js-inspired 3D layer over the RHI: arena scene graph with generation-checked `NodeId`, dirty-flag transforms, frustum culling and reparenting; `AnimationClip` / `AnimationMixer`; `Renderer3D` forward PBR (metallic-roughness, clearcoat, sheen, thin-film iridescence, screen-space transmission), shadow atlas with PCF, point cube shadows, split-sum IBL + PMREM, TAA, SSAO, MSAA, bloom + ACES; glTF/GLB instances with physical extensions; skinning, morph targets, distance LOD, automatic instancing, GPU-driven culling, BVH picking, fog, debug/line nodes, `OrbitCamera`/`FlyCamera`, and 2D HUD composition | *(none)* |
| `laplaceliu/tycho_ui` | `ui/` | Flutter-inspired declarative UI framework: Widget/Element/RenderObject/Layer trees, fine-grained `Signal[T]`, single-pass `BoxConstraints` (`Row`/`Column`/`Stack`/`Wrap`), `GestureArena`, `TextField`, `ThemeData`, virtualized `ListView`, `AppRunner` & headless `WidgetTester` | *(none)* |
| `laplaceliu/tycho_codegen` *(not published)* | `codegen/` | Khronos `vk.xml` → MoonBit + C shim generator | *(none)* |
| `laplaceliu/tycho_examples` *(not published)* | `examples/` | 134 pure-MoonBit examples grouped by the module they teach: `examples/vulkan/` (32 low-level `tycho_vulkan` API suites), `examples/rhi/` (25 unified `@tycho` RHI demos), `examples/dx12/` (23 DX12 binding + backend demos), `examples/metal/` (native Metal L0 + RHI smoke), `examples/3d/` (29 `tycho_3d` scenes), `examples/2d/` (7), `examples/ui/` (2), `examples/window/` (2), `examples/geometry/` (1), `examples/nurbs/` (2: headless CAD validation + a rendered NURBS gallery), `examples/android/` (8 host probes: headless smoke, window smoke, UBO/SSBO/depth/render-target probes and frog-ferry), and `examples/general/` (2 cross-module compositions: `frog-ferry`, `3d-hud`); every cross-target example splits into a `scene.mbt` plus thin `native/`, `js/` and `android/` entry points, and the shared window/CLI policy lives in `examples/exwin`, `examples/exwin_rhi`, `examples/exwin_native` and `examples/exwin_2d` | *(none)* |

Documentation:
- [Architecture Overview](docs/architecture.md)
- [Backend Matrix — every target × backend cell and its gates](docs/backend-matrix.md)
- [RHI Programming Guide](docs/rhi-guide.md)
- [Running the examples on Android](examples/ANDROID.md)
- [`laplaceliu/tycho_3d` guide and three.js mapping](https://github.com/tycho-mbt/3d)
- [`laplaceliu/tycho_geometry`](https://github.com/tycho-mbt/geometry) · [`laplaceliu/tycho_io`](https://github.com/tycho-mbt/io) · [`laplaceliu/tycho_image`](https://github.com/tycho-mbt/image) · [`laplaceliu/tycho_nurbs`](https://github.com/tycho-mbt/nurbs) · [`laplaceliu/tycho_nurbs_mesh`](https://github.com/tycho-mbt/nurbs_mesh)
- [Example conventions (CLI, headless-first, 800x600 screenshots)](https://github.com/tycho-mbt/examples/blob/main/README.md)

Roadmap:
- **iOS host integration**: wire UIKit touch/lifecycle + `CADisplayLink` into the existing
  `CAMetalLayer` & `MetalDriver` seam.
- **Metal hardware ray tracing**: add `MTLAccelerationStructure` / `intersectionFunctionTable`
  support when running on Apple Silicon (`supportsRaytracingFromRender`) GPUs.
- Per-object motion vectors so TAA stops ghosting fast geometry; ray-traced SSAO/GI next to the
  existing ray-query sun shadows.
- Grow `tycho_3d` toward the rest of the three.js example catalogue (skinned crowds, morph-heavy
  characters, post-processing chain) and keep every port verified at 800x600.

## Key Design Improvements for `mooncakes.io`

1. **Clean root package import**: users import `"laplaceliu/tycho_vulkan" @vk` or `"laplaceliu/tycho" @tycho` directly (no `/generated` subpackage).
2. **Self-contained vendored headers**: Vulkan 1.4.363 C headers (including `vk_video/`) live inside `vulkan/include/vulkan/` and are included via relative `#include "include/vulkan/vulkan.h"` — requiring **zero `-I` flags** and **zero Vulkan SDK** for downstream consumers. `1.4.363` is only the Khronos header/spec revision shipped with the package: it never forces a matching loader, because every command is fetched through `vkGetInstanceProcAddr` / `vkGetDeviceProcAddr` and the RHI requests API version **1.3**.
3. **Zero link flags across Linux, Windows & macOS**: `laplaceliu/tycho_vulkan`, `laplaceliu/tycho_metal`, and `laplaceliu/tycho_window` load Vulkan (`libvulkan.so.1` / `vulkan-1.dll` / `libvulkan.1.dylib` / `libMoltenVK.dylib`), Metal (`Metal.framework` + `QuartzCore.framework`), and windowing libraries (`libwayland-client.so.0`, `libX11.so.6`, `user32.dll`, `AppKit` + `QuartzCore`) dynamically at runtime, so downstream executables need **no `cc-link-flags`** (`-lvulkan`, `-lX11`, `vulkan-1.lib`, or `-framework`). `laplaceliu/tycho_webgpu` keeps the same invariant by loading wgpu-native or Dawn at runtime. `vk.xml` stays in `codegen/registry/` so the published `laplaceliu/tycho_vulkan` tarball stays compact (~1.3 MB).
4. **Compile-time ABI audit**: generated stubs embed thousands of static-assert checks (`_Static_assert` / C89 fallback for MSVC) enforcing `sizeof(C type) <= MoonBit type width` across all generated struct fields and scalar command parameters.
5. **Layered 2D/3D instead of one monolith**: `tycho_math` and `tycho_geometry` are leaf packages, `tycho` (RHI) depends only on the math façade, and `tycho_2d` / `tycho_3d` compose the RHI with the content layers — enforced by `tools/check-gates.py` (`math-layering` and `3d-layering`), which also pins the `tycho_nurbs` core to be math-only (its mesh adapter is a separate module).

## Runtime Requirements (downstream users)

The `1.4.363` number is the Khronos header/spec revision used **at generation time only**. It does not dictate what the end user must install:

| Requirement | Why | Not required |
|---|---|---|
| Vulkan loader (`libvulkan.so.1` / `vulkan-1.dll` / `libvulkan.1.dylib` or `libMoltenVK.dylib`), 1.1 or newer | `tycho/rhi/driver/vulkan/vk_device.mbt` requests 1.3 and clamps to what `vkEnumerateInstanceVersion` reports, so a 1.1/1.2 loader is accepted | LunarG **Vulkan SDK** at build time |
| GPU driver with `dynamicRendering` + `synchronization2` — core on Vulkan 1.3, or via `VK_KHR_dynamic_rendering` / `VK_KHR_synchronization2` on 1.1/1.2 (the Android path), e.g. NVIDIA, AMD, Mesa `lavapipe`, MoltenVK | Checked explicitly; 1.2-only features (indirect count, descriptor indexing / bindless) are gated off on a 1.1 device, and a driver with neither path raises `DeviceFailed` instead of crashing | matching 1.4.363 headers on the system |
| macOS Metal (`Metal.framework` + `QuartzCore.framework`, built into macOS) — for `BackendKind::Metal` | `tycho_metal` loads them dynamically via `dlopen` + `objc_msgSend`; MSL 2.4 shaders are pre-embedded | Xcode SDK headers or `-framework` link flags |
| `libwgpu_native.so` / `.dylib` / `wgpu_native.dll` (or Dawn) — only for `BackendKind::WebGpu` | `tycho_webgpu` loads it at runtime; `TYCHO_WGPU_LIB` overrides the search path | linking wgpu-native/Dawn, or any WebGPU SDK at build time |
| Zero `cc-link-flags` in `moon.pkg` | Dynamic runtime loading (`dlopen` / `LoadLibraryA`) replaces `-lvulkan`, `-lX11`, `-framework Cocoa`, `-framework Metal`, `vulkan-1.lib` and `wgpu_native` import libs | `-I`, `VULKAN_SDK`, `-lX11`, or `libx11-dev` / `libvulkan-dev` |

Bindings never reference 1.4-only entry points: all 813 commands go through `vkGetInstanceProcAddr` / `vkGetDeviceProcAddr`, so an older 1.3 loader is enough (verified against `libvulkan.so.1.3.204` on Ubuntu 22.04, which does not even export 1.4 or `NV` extension symbols). Below 1.3 the instance is created at the reported version and the two required features are taken from the KHR extensions; if neither the core features nor the extensions are available, the device fails with an explicit message instead of crashing.

## Upgrading to a Newer Vulkan SDK / `vk.xml`

Bindings are generated, not hand-written, so an upstream bump is a regeneration rather than a port:

```bash
python3 tools/update-vulkan-headers.py /path/to/VulkanSDK/<new>/x86_64   # headers + vk.xml
python3 tools/codegen.py generate                                        # vk.xml -> 6 generated files, rebuild
python3 tools/codegen.py check                                           # committed output must match
moon test --target native
python3 tools/run-ci-suite.py --mode all && python3 tools/vulkan-coverage.py
```

Automatic on upgrade:

| Area | Behaviour |
|---|---|
| New commands | `Entry` / `InstanceFn` / `DeviceFn` regenerate; pointers stay lazily resolved, so a new command adds no link-time dependency |
| New structs / members | accessors and `sType` auto-fill regenerate from `vk.xml` |
| ABI drift | regenerated `_Static_assert(sizeof(C field) <= MoonBit width)` fails the build loudly instead of corrupting memory |
| New enum / bitmask values | typed `UInt32` / `UInt64` constants; 64-bit groups are detected from the header typedefs |
| Types with platform-only members | skipped, not fatal — the rest of the binding still builds |

Still manual:

1. **New platform header**: the update script only refreshes the headers this package already vendors and *lists* the ones upstream adds; pass `--add-headers` to adopt them (this also widens the compilable surface that `tools/vulkan-coverage.py` measures). If a backend needs one, add a matching `VK_USE_PLATFORM_*` entry to the `platforms` map in `codegen/main.mbt` (plus WSI wiring in `tycho_window`).
2. **The RHI is hand-written** and stays on Vulkan 1.3 (with the 1.1/1.2 KHR-extension fallback): header bumps do not move its runtime requirement. Adopting a newer core version is a deliberate change in `tycho/rhi/driver/vulkan/vk_device.mbt` (`set_apiVersion`), not part of an upgrade.
3. **Doc numbers** (`813` commands, `5,520` constants, `664/664` coverage) are quoted for 1.4.363 and need a refresh; `tools/vulkan-coverage.py` recomputes them from `vk.xml`.
4. **Package versions**: bump the twelve published `moon.mod` versions (`vulkan`, `shader`, `window`, `webgpu`, `math`, `geometry`, `io`, `image`, `tycho`, `2d`, `3d`, `ui`) and republish in dependency order; dependents pin exact versions (`@0.1.0` / `@0.9.0` / `@0.10.0` / `@0.12.0` / `@0.13.0` today), so their `import` lines move too.

## Linux Vulkan API Coverage

`python3 tools/build.py && python3 tools/run-ci-suite.py --mode all` is the release gate: it walks
every package under `examples/<module>/<name>` and fails on any validation error. Pick the driver
with `VK_DRIVER_FILES` (`lvp` for lavapipe, unset for the native GPU). `OK` always implies at least
one executed command: an example whose extension batch a driver cannot provide reports `SKIP`
(exit 0, tallied separately by `tools/run-ci-suite.py`), and an example that advertises a group but
executes none of it reports `FAIL`:
- Desktop Vulkan commands in `vk.xml`: **813 / 813** exercised in pure MoonBit
- Host-reachable commands on Linux (`lavapipe` + `nvidia`): **664 / 664 (100.0%)**

## Quick Start (Linux & macOS)

```bash
# 1. Setup C99 compiler toolchain & check native dependencies
./setup-unix.sh

# 2. Build all modules and verification suites
python3 tools/build.py

# 3. Run unit tests
moon test --target native

# 4. Run every pure-MoonBit verification example (pin a driver with VK_DRIVER_FILES, or use Metal on macOS)
python3 tools/run-ci-suite.py --mode all
MTL_DEBUG_LAYER=1 TYCHO_BACKEND=metal python3 tools/run-ci-suite.py --mode metal --backend metal --require-pass 36

# 5. 2D and 3D family gates (every installed ICD, plus layer-purity checks)
python3 tools/run-gates.py

# 6. Measure reproducible Linux Vulkan API coverage
./tools/vulkan-coverage.py

# 7. CI gates
python3 tools/verify.py         # fast gate: moon check + every package's unit tests + 10 headless examples
python3 tools/codegen.py check  # codegen zero-diff check
python3 tools/check-gates.py          # examples stay pure MoonBit; math/3d layering contracts
moon check --target js                # the module must type-check for the browser (CI `web` job)
```

`tools/verify.py` builds on demand and only needs *a* Vulkan driver, so it is the
quick loop while developing (it asserts each example prints `OK`, i.e. zero
validation errors). `python3 tools/run-ci-suite.py --mode all` is the release gate and
walks every example; set `VK_DRIVER_FILES` to choose the driver.

## Quick Start (Android)

Android is the same `native + Vulkan` cell of the backend matrix
(`VK_KHR_android_surface`, touch + lifecycle events), with no scene changes: each
cross-target example already splits into `scene.mbt` + thin `native/`, `js/` and
`android/` executables. See [examples/ANDROID.md](examples/ANDROID.md) for the full
design (two host modes, portrait size policy, touch mapping, probes).

```bash
# Requires Android SDK + NDK (ANDROID_NDK_HOME); min API 28, arm64-v8a.
python3 tools/android/setup-toolchain.sh

# Headless over adb: cross-build, push assets/fonts, run, assert "OK", pull a screenshot
python3 tools/android/run-example.py 2d/svg-icons

# On-screen APK: --apk packages, installs and launches; package-apk.py does the packaging alone
python3 tools/android/run-example.py 3d/hello --apk
python3 tools/android/package-apk.py --package io.tycho.hello --label Hello

# Device suite: the smoke scenes plus screenshots on an attached device/emulator
python3 tools/android/run-device-suite.py
```

NativeActivity is the default on-screen host. A GameActivity (`androidx.games`)
host is also wired — `bash tools/android/gameactivity/setup-gameactivity.sh`, then
build with `TYCHO_ANDROID_GAMEACTIVITY=1 TYCHO_ANDROID_SO=1` and package with
`tools/android/package-gameactivity-apk.py`; its offscreen readback is verified,
while on-screen SurfaceView compositing is still in progress.

## Quick Start (Windows)

```powershell
# 1. Check the MSVC + Windows SDK toolchain and native dependencies
#    (add -SlangPath C:\path\to\slang-release to link third_party\slang)
.\setup-windows.ps1

# 2. Build all modules and verification suites
python tools\build.py

# 3. Run unit tests (or the full fast gate: python tools\verify.py)
moon test --target native

# 4. Run the pure-MoonBit verification examples (GPU-less runners use Mesa lavapipe + WARP)
python tools\run-ci-suite.py --mode all --skip vulkan/slang,window/wayland --require-pass 35

# 5. Measure reproducible Vulkan + DX12 API coverage
python tools\vulkan-coverage.py
python tools\gen-dx12-bindings.py --check
python tools\dx12-coverage.py --check
python tools\dx12-exec-coverage.py --check
python tools\dx12-exec-coverage.py --live-only
```

`setup-windows.ps1` verifies the MSVC x64 compiler and Windows SDK that `moon` drives
(located through `vswhere`, so no developer prompt is required), the Vulkan loader (1.3+),
`glslangValidator`, and the vendored headers/`vk.xml`. With `-SlangPath` it links a Slang
release into `third_party\slang` as a junction. If PowerShell blocks the script, run
`powershell -ExecutionPolicy Bypass -File .\setup-windows.ps1`.

## Example Window & CLI Policy

Every example takes the same flags **and the same frame size**, because the
policy is written once: `examples/exwin` parses the command line and owns the
size/capture policy, `examples/exwin_rhi` owns the `@tycho` swapchain and event
loop, `examples/exwin_native` wraps the platform window of the examples that
own their swapchain (raw `tycho_vulkan` / `tycho_dx12`), and `examples/exwin_2d`
letterboxes a fixed-size 2D canvas into the shared window.

| Flag | Meaning |
|---|---|
| `--window` | open an interactive window |
| `--screenshot <path>` | write the verified frame as an **800x600** PNG |
| `--size <W>x<H>` | window size in pixels, default **800x600** |
| `--help` | print the contract above and exit |

There is exactly one spelling per option. `TYCHO_WINDOW=1` and
`TYCHO_SCREENSHOT=<path>` set the window and screenshot options for tools that
cannot pass arguments.

Headless is the default: the example renders offscreen, asserts its pixels and
prints a single `OK — …` / `FAIL — …` line, so a GPU-less CI runner can verify
it. Interactive runs close on Esc or the window button, adopt a resize
(`sync_size`) instead of rendering into a stale swapchain, and report a capture
as `[<module>/<name>] screenshot=<path> ok`.

Every window is 800x600 and every `--screenshot` is 800x600, so the committed
`screenshot.png` files all share one size. The examples also verify at 800x600,
so the PNG fills the frame instead of being letterboxed; `Options::capture`
still letterboxes a differently sized canvas as a safety net (aspect preserved,
centred on black, never cropped or stretched).

**Android is the exception:** phones are portrait, so Android runs use the host
surface size (e.g. 1080x2424) and `Options::capture` saves the native frame size
rather than letterboxing into 800x600. Desktop and browser keep the 800x600
contract. See [`examples/ANDROID.md`](examples/ANDROID.md).

## Publishing to `mooncakes.io`

Install in downstream MoonBit packages with:

```bash
moon add laplaceliu/tycho_vulkan
moon add laplaceliu/tycho_metal
moon add laplaceliu/tycho_shader
moon add laplaceliu/tycho_window
moon add laplaceliu/tycho_webgpu
moon add laplaceliu/tycho_math
moon add laplaceliu/tycho_geometry
moon add laplaceliu/tycho_nurbs
moon add laplaceliu/tycho_nurbs_mesh
moon add laplaceliu/tycho_io
moon add laplaceliu/tycho_image
moon add laplaceliu/tycho
moon add laplaceliu/tycho_2d
moon add laplaceliu/tycho_3d
moon add laplaceliu/tycho_ui
```

No native `cc-link-flags` are needed in downstream `moon.pkg` files on Linux, Windows, or macOS — Vulkan, Metal, and OS windowing APIs are resolved dynamically at runtime.

Or publish from source in dependency order (after `moon login` as `laplaceliu`):

```bash
(cd vulkan && moon publish)
(cd metal && moon publish)
(cd shader && moon publish)
(cd window && moon publish)
(cd math && moon publish)
(cd geometry && moon publish)   # 3d depends on it
(cd nurbs && moon publish)      # math-only core; nurbs_mesh depends on it
(cd nurbs_mesh && moon publish) # adapter: nurbs + geometry + math
(cd io && moon publish)         # backend-neutral file/asset/clock seam; image depends on it
(cd image && moon publish)      # 2d / 3d depend on it
(cd webgpu && moon publish)     # webgpu.h bindings (wgpu-native / Dawn); tycho needs it
(cd tycho && moon publish)      # RHI: needs math
(cd 2d && moon publish)
(cd 3d && moon publish)
(cd ui && moon publish)
```

Use `moon publish --dry-run` to validate packaging and standalone `moon check` before releasing.
