# general/frog-ferry

Frog Ferry — a small complete game on `tycho_3d` + `tycho_2d`: a procedural pond,
a hero rowboat with arcade physics, and a damped spring tower of frogs that hops
on when you drift close and hops off at the home pad matching its hat colour.
Consecutive deliveries at one home chain for bonus points.

The port keeps the whole reference game loop: pond data (`src/scene/PondData`),
boat physics (`src/scene/Boat`), frog stack (`src/game/FrogStack`), frog manager
(`src/game/FrogManager`) and the day cycle + HUD coordinator (`src/game/Game`).

## Play

```bash
moon build --target native examples/general/frog-ferry
./_build/native/debug/build/laplaceliu/tycho_vulkan_examples/general/frog-ferry/frog-ferry --window
```

`WASD` / arrow keys row, `Space` croaks a ripple, the wheel zooms. Without
`--window` the example runs headless and verifies itself.

## Gameplay video

Autopiloted 30 s play session (1800 frames rendered at 60 fps, encoded at 30 fps)
captured from the headless
render path of this example:

<video src="./frog-ferry.mp4" poster="./screenshot.png" autoplay loop muted playsinline width="800"></video>

## Screenshot

![general/frog-ferry screenshot](./screenshot.png)

## What the headless run verifies

1. Renders the pond floor (custom lit shader with caustics) and the transparent
   water surface (custom shader with depth-based absorption, foam, wake and
   lily-pad tint) into an 800x600 target and asserts the pixel mix
   (`lit` / `teal` / `warm` / `green`).
2. Scripts 120 frames of rowing with a seeded five-frog tower so the wake, oars
   and spring tower all animate, then composites the 2D HUD over the 3D frame
   and asserts that the HUD actually changed pixels (`hud`).
3. Drives the real gameplay state machine end to end: parks the boat on a
   waiting frog's pad (pickup), then on the matching-colour home (delivery and
   chain score), and asserts `picked >= 1`, `ferried >= 1`, `score > 0`.

Expected output:

```text
[general/frog-ferry] screenshot=examples/general/frog-ferry/screenshot.png ok
[general/frog-ferry] draws=... teal=... warm=... green=... hud=... stack=5 ferried=0 score=0 errs=0
[general/frog-ferry] gameplay picked=1 ferried=1 score=1
[general/frog-ferry] OK — pond, water, boat, tower, HUD + pickup/delivery loop
```

## Regenerating the video

`FROG_FERRY_RECORD=<dir>` swaps the single verification frame for an autopiloted
run that writes `<dir>/frame_0000.png` … (`FROG_FERRY_RECORD_FRAMES=<n>` overrides
the default 900 frames = 15 s at 60 fps). The frames are encoded outside the
example, so no video codec is linked into it:

```bash
moon build --target native examples/general/frog-ferry
rm -rf /tmp/frog-ferry-frames && mkdir -p /tmp/frog-ferry-frames
FROG_FERRY_RECORD=/tmp/frog-ferry-frames FROG_FERRY_RECORD_FRAMES=1800 \
  ./_build/native/debug/build/laplaceliu/tycho_vulkan_examples/general/frog-ferry/frog-ferry
ffmpeg -framerate 60 -i /tmp/frog-ferry-frames/frame_%04d.png \
  -vf fps=30 -c:v libx264 -pix_fmt yuv420p -crf 30 -preset slow -movflags +faststart \
  examples/general/frog-ferry/frog-ferry.mp4
```

Every recorded frame is the same 3D pass + 2D HUD composite the screenshot is
taken from — the video shows exactly what the assertions look at. The pilot only
touches the input the player would: it gathers frogs (preferring the colour on
top of the tower so deliveries chain), swings wide around occupied pads while
carrying, then ferries the tower to the matching home. It is documentation
scaffolding, not a second game mode: without `FROG_FERRY_RECORD` the example
behaves exactly as before.
