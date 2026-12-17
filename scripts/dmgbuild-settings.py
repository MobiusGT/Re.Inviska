"""dmgbuild settings for the Re:Inviska drag-to-Applications disk image.

scripts/package-dmg.sh runs (absolute paths, no shell interpolation of user input):

    dmgbuild -s scripts/dmgbuild-settings.py \
        -D app=<staged Re.Inviska.app> \
        -D background=<dmg-background.png; its @2x sibling is merged into a HiDPI TIFF> \
        -D badge_icon=<AppIcon.icns> \
        Re.Inviska <output.dmg>

dmgbuild executes this file with its option dictionary as the namespace, so every public
name below is a dmgbuild setting; helpers are underscore-prefixed to avoid collisions.
Window size, icon size, and icon centers mirror scripts/generate-dmg-background.swift.
"""

from __future__ import annotations

import importlib.metadata as _metadata
import importlib.util as _importlib_util
import os.path as _path

_APP_NAME = "Re.Inviska.app"
_REMOVABLE_DISK_ICON = (
    "/System/Library/Extensions/IOStorageFamily.kext/Contents/Resources/Removable.icns"
)

# Injected by dmgbuild from the -D key=value arguments.
_defines: dict[str, str] = globals().get("defines", {})


def _required_path(key: str, *, directory: bool = False) -> str:
    raw = _defines.get(key, "").strip()
    if not raw:
        raise ValueError(f"dmgbuild-settings.py: missing -D {key}=<path>")
    resolved = _path.abspath(raw)
    exists = _path.isdir(resolved) if directory else _path.isfile(resolved)
    if not exists:
        kind = "directory" if directory else "file"
        raise ValueError(f"dmgbuild-settings.py: -D {key} is not an existing {kind}: {resolved}")
    return resolved


def _dmgbuild_major_version() -> int:
    try:
        return int(_metadata.version("dmgbuild").split(".", 1)[0])
    except (_metadata.PackageNotFoundError, ValueError):
        return 0


def _badge_supported() -> bool:
    # Badging needs pyobjc's Quartz bridge (dmgbuild[badge_icons]) and the system disk icon.
    return _importlib_util.find_spec("Quartz") is not None and _path.isfile(_REMOVABLE_DISK_ICON)


_app_path = _required_path("app", directory=True)
_background_path = _required_path("background")
_volume_icon_path = _required_path("badge_icon")

# Image format: zlib-compressed, read-only HFS+ (mounts everywhere macOS 26 runs; hdiutil verify clean).
format = "UDZO"
filesystem = "HFS+"
if _dmgbuild_major_version() < 2:
    # dmgbuild 1.x hands this to hdiutil as zlib-level=9. dmgbuild 2.x builds with `diskutil image`,
    # ignores the setting (and warns), and its UDZO output is already no larger than a zlib-9 recompress.
    compression_level = 9

# Contents: the signed app (copied with ditto, preserving its signature) plus the Applications drop target.
files = [(_app_path, _APP_NAME)]
symlinks = {"Applications": "/Applications"}

# Volume icon: the app icon badged onto the removable-disk icon, else the plain app icon.
if _badge_supported():
    badge_icon = _volume_icon_path
else:
    icon = _volume_icon_path

# Background: 600x400 pt artwork with an arrow between the two icon slots and light label plates.
background = _background_path

# Finder window: 600x400 frame (origin is bottom-left screen coordinates), icon view, every bar hidden.
# The frame includes the title bar, so the artwork keeps its content inside the top 368 pt.
window_rect = ((400, 360), (600, 400))
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
show_icon_preview = False
show_item_info = False
include_icon_view_settings = True
include_list_view_settings = False

# Icon layout: centers (top-left origin) aligned with the background arrow.
arrange_by = None
icon_size = 128
text_size = 13
label_pos = "bottom"
icon_locations = {
    _APP_NAME: (150, 200),
    "Applications": (450, 200),
}
