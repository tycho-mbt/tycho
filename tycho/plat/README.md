# laplaceliu/tycho_plat

> Part of the [Tycho](https://github.com/tycho-mbt/tycho) graphics stack — used as the `laplaceliu/tycho/plat` subpackage.

Target-neutral platform description and window API for Tycho.

## Why this exists

`laplaceliu/tycho_window` names three operating systems (`Linux` / `Windows` / `MacOS`) and cannot
express "Linux but headless", "Android", "iOS" or "web canvas". It also owns its native codec
directly, so nothing above it can be compiled for the JS target.

This module splits the problem in two:

- **`laplaceliu/tycho/plat`** (this package, concrete): `Target`, `Window`, `Surface` and their
  methods. Pure MoonBit, **compiles on every backend** — including `js`.
- **`laplaceliu/tycho/plat/backend`** (virtual): primitive-only free functions
  (`UInt64` handles, `Int32` codes, `String`). One implementation per target:
  - `backend/native` — forwards to `tycho_window` (X11 / Wayland / Win32 / Cocoa C stubs)
  - `backend/web` — canvas + DOM via `extern "js"` (planned)

A virtual package cannot carry methods or concrete types, so the typed API lives here and the
boundary is deliberately primitive. See the M0 V1 spike, `roadmap/spikes/m0-v1-virtual-package-boundary.md` in the workspace.

## Using it

Because a virtual package's override may only be declared by the package being built, the
**executable** picks the backend:

```moonbit
// examples/.../moon.pkg
import {
  "laplaceliu/tycho/plat" @plat,
}

pkgtype(kind: "executable")
supported_targets = "native"
options(overrides: [ "laplaceliu/tycho/plat/backend/native" ])
```

```moonbit
let target = @plat.Target::current()
println("os=\{target.os.name()} window_system=\{target.window_system.name()}")
let win = @plat.Window::new(800, 600, "hello")   // raises WindowError
let surface = win.surface()                      // kind + native handles
```

## Status

| Piece | State |
|---|---|
| `Target` / `Os` / `WindowSystem` / `SurfaceKind` | done |
| `Window` (create / size / title / fullscreen / DPI / surface / destroy) | done |
| `Event` / `KeyCode` / `Modifiers` / `MouseButton` / `CursorMode` / `CursorShape` | done |
| `Window::poll_events` / `mouse_pos` / `is_mouse_down` / `set_cursor_*` / clipboard / `wait_events` | done |
| `surface_extensions_for` / `surface_supported` (capability intersection) | done (pure part; RHI wiring in M2) |
| `backend/native` (desktop) | done |
| `backend/native` (Android / iOS) | pending (M4 / M5) |
| `backend/web` | pending (M6) |

## Verification

```sh
moon run --target native tycho/plat/smoke     # prints the resolved target and opens one window
moon test --target native tycho/plat/smoke    # target capability rules
moon check --target js tycho/plat             # typed layer must have no native dependency
```
