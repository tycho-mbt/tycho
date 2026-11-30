#!/usr/bin/env python3
"""Sync the vendored Vulkan headers and vk.xml from a local Vulkan SDK.

Default policy: refresh the header set this package already vendors (contents
follow the SDK) and *report* headers the SDK newly ships. Adopting new platform
headers changes the compilable command surface, which is also the denominator
used by tools/vulkan-coverage.py, so it stays an explicit decision: --add-headers.

Usage:
    python tools/update-vulkan-headers.py [--add-headers] <vulkan-sdk-arch-dir>

<vulkan-sdk-arch-dir> is the SDK's architecture directory, i.e. $VULKAN_SDK or
…/VulkanSDK/<ver>/x86_64.
"""

from __future__ import annotations

import re
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
VENDORED = ROOT / "vulkan" / "include" / "vulkan"
REGISTRY = ROOT / "codegen" / "registry"

# codegen/main.mbt reads a fixed set of headers to build its "is this type
# available in the build" set and its platform guards. A rename or removal there
# must be mirrored in the generator.
GENERATOR_HEADERS = (
    "vulkan.h",
    "vulkan_core.h",
    "vulkan_beta.h",
    "vulkan_xlib.h",
    "vulkan_xcb.h",
    "vulkan_wayland.h",
    "vulkan_win32.h",
    "vulkan_metal.h",
)

INCLUDE_PATTERN = re.compile(r'#include "(vk_platform|vulkan_[a-z0-9_]*)\.h"')


def fail(message: str) -> "None":
    print(message, file=sys.stderr)
    raise SystemExit(1)


def main(argv: list[str]) -> int:
    args = argv[1:]
    add_headers = False
    if args and args[0] == "--add-headers":
        add_headers = True
        args = args[1:]

    if not args:
        fail(
            "Usage: update-vulkan-headers.py [--add-headers] <vulkan-sdk-arch-dir> "
            "(e.g. $VULKAN_SDK, i.e. …/VulkanSDK/<ver>/x86_64)"
        )

    sdk = Path(args[0])
    for required in (
        sdk / "include" / "vulkan",
        sdk / "include" / "vk_video",
        sdk / "share" / "vulkan" / "registry" / "vk.xml",
    ):
        if not required.exists():
            fail(
                f"ERROR: {required} not found — pass the SDK's <arch> directory "
                "(…/VulkanSDK/<ver>/x86_64)."
            )

    # The include closure of vulkan.h: itself plus every `#include "vulkan_*.h"`
    # behind its VK_USE_PLATFORM_* guards. Deriving it keeps the check correct
    # when upstream adds or renames a platform header (vulkan_ohos.h in 1.4).
    vulkan_h = sdk / "include" / "vulkan" / "vulkan.h"
    closure = {"vulkan.h"}
    closure.update(
        f"{name}.h" for name in INCLUDE_PATTERN.findall(vulkan_h.read_text(encoding="utf-8"))
    )
    closure = sorted(closure)
    if len(closure) <= 1:
        fail(f"ERROR: could not derive the header closure from {vulkan_h}")

    # vulkan.h references headers the SDK does not ship for unsupported
    # platforms (vulkan_sci.h). Those includes are guarded, so ignore them.
    available = [h for h in closure if (sdk / "include" / "vulkan" / h).is_file()]
    unavailable = [h for h in closure if h not in available]
    if unavailable:
        print("Not shipped by this SDK (guarded in vulkan.h, ignored): " + " ".join(unavailable))

    VENDORED.mkdir(parents=True, exist_ok=True)
    REGISTRY.mkdir(parents=True, exist_ok=True)
    old_list = sorted(p.name for p in VENDORED.glob("*.h"))

    # A header we vendor disappearing upstream means vk.xml/macros moved: that
    # needs a human, because codegen/main.mbt reads specific filenames.
    dropped = [h for h in old_list if not (sdk / "include" / "vulkan" / h).is_file()]
    if dropped:
        print(
            "ERROR: these vendored headers no longer exist in the SDK: " + " ".join(dropped),
            file=sys.stderr,
        )
        fail("       Update the header reads in codegen/main.mbt, then re-run.")

    # Refresh contents of what we already vendor (drop stale .h first so a rename
    # cannot leave a shadow copy behind).
    for stale in VENDORED.glob("*.h"):
        stale.unlink()
    for header in old_list:
        shutil.copy2(sdk / "include" / "vulkan" / header, VENDORED / header)

    newly_shipped = [h for h in available if h not in old_list]
    if newly_shipped:
        if add_headers:
            print("Adopting headers newly shipped by the SDK:")
            for header in newly_shipped:
                print(f"  + {header}")
                shutil.copy2(sdk / "include" / "vulkan" / header, VENDORED / header)
        else:
            print("Headers newly shipped by the SDK (not vendored):")
            for header in newly_shipped:
                print(f"  + {header}")
            print("  -> re-run with --add-headers to vendor them, or add a VK_USE_PLATFORM_*")
            print("     entry to codegen/main.mbt if they are needed by a new backend.")

    target_vk_video = VENDORED / "vk_video"
    shutil.rmtree(target_vk_video, ignore_errors=True)
    shutil.copytree(sdk / "include" / "vk_video", target_vk_video)
    shutil.copy2(sdk / "share" / "vulkan" / "registry" / "vk.xml", REGISTRY / "vk.xml")

    missing = [h for h in GENERATOR_HEADERS if not (VENDORED / h).is_file()]
    for header in missing:
        print(f"  MISSING header read by codegen: {header}", file=sys.stderr)
    if not (VENDORED / "vk_video" / "vulkan_video_codec_h264std.h").is_file():
        print("  MISSING vk_video/ headers (vulkan_core.h includes them)", file=sys.stderr)
        missing.append("vk_video/vulkan_video_codec_h264std.h")
    if missing:
        fail(
            "Update the header list in codegen/main.mbt before running "
            "python3 tools/codegen.py generate."
        )

    for line in (VENDORED / "vulkan_core.h").read_text(encoding="utf-8").splitlines():
        if re.search(r"VK_HEADER_VERSION\b", line):
            print(line)
    vendored = len(list(VENDORED.glob("*.h")))
    print(f"Vendored {vendored} headers + codegen/registry/vk.xml.")
    print("Run python3 tools/codegen.py generate to regenerate bindings.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
