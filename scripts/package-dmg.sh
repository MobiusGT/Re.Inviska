#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/Re.Inviska.app"
DMG_NAME="Re.Inviska-arm64.dmg"
DMG_PATH="$DIST_DIR/$DMG_NAME"
SHA_PATH="$DMG_PATH.sha256"
VOLUME_NAME="Re.Inviska"
EXECUTABLE_NAME="ReInviska"
DISPLAY_NAME="Re:Inviska"
BUNDLE_ID="com.mobiusgt.reinviska"

# Resolve version: CLI arg > VERSION env var > latest git tag (without leading v) > 1.0.0
RAW_VERSION="${1:-${VERSION:-}}"
if [[ -z "$RAW_VERSION" ]]; then
    if git -C "$ROOT_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        RAW_VERSION="$(git -C "$ROOT_DIR" describe --tags --abbrev=0 2>/dev/null || true)"
    fi
fi
RAW_VERSION="${RAW_VERSION#v}"
VERSION="${RAW_VERSION:-1.0.0}"

TMP_WORK="$(mktemp -d)"
MOUNT_DEV=""

cleanup() {
    if [[ -n "$MOUNT_DEV" ]]; then
        hdiutil detach "$MOUNT_DEV" -force >/dev/null 2>&1 || true
    fi
    rm -rf "$TMP_WORK"
}
trap cleanup EXIT

echo "==> Packaging ${DISPLAY_NAME} v${VERSION} (arm64)..."
cd "$ROOT_DIR"

echo "==> Building release arm64 binary..."
swift build -c release --arch arm64
BIN_DIR="$(swift build -c release --arch arm64 --show-bin-path)"
BUILT_BINARY="$BIN_DIR/$EXECUTABLE_NAME"

if [[ ! -x "$BUILT_BINARY" ]]; then
    echo "Error: expected executable at $BUILT_BINARY" >&2
    exit 1
fi

echo "==> Generating AppIcon.icns..."
ICONSET_DIR="$TMP_WORK/AppIcon.iconset"
swift "$ROOT_DIR/scripts/generate-icon.swift" "$ICONSET_DIR"
mkdir -p "$DIST_DIR"
rm -rf "$APP_BUNDLE" "$DMG_PATH" "$SHA_PATH"

mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
iconutil -c icns "$ICONSET_DIR" -o "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

echo "==> Assembling $APP_BUNDLE..."
cp "$BUILT_BINARY" "$APP_BUNDLE/Contents/MacOS/$EXECUTABLE_NAME"
chmod +x "$APP_BUNDLE/Contents/MacOS/$EXECUTABLE_NAME"

cat > "$APP_BUNDLE/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>${DISPLAY_NAME}</string>
    <key>CFBundleExecutable</key>
    <string>${EXECUTABLE_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${DISPLAY_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${VERSION}</string>
    <key>LSArchitecturePriority</key>
    <array>
        <string>arm64</string>
    </array>
    <key>LSMinimumSystemVersion</key>
    <string>26.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key>
            <string>Matroska Video</string>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
            <key>LSHandlerRank</key>
            <string>Alternate</string>
            <key>CFBundleTypeExtensions</key>
            <array>
                <string>mkv</string>
            </array>
            <key>LSItemContentTypes</key>
            <array>
                <string>org.matroska.mkv</string>
            </array>
        </dict>
        <dict>
            <key>CFBundleTypeName</key>
            <string>Matroska Audio</string>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
            <key>LSHandlerRank</key>
            <string>Alternate</string>
            <key>CFBundleTypeExtensions</key>
            <array>
                <string>mka</string>
            </array>
            <key>LSItemContentTypes</key>
            <array>
                <string>org.matroska.mka</string>
            </array>
        </dict>
        <dict>
            <key>CFBundleTypeName</key>
            <string>Matroska Subtitles</string>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
            <key>LSHandlerRank</key>
            <string>Alternate</string>
            <key>CFBundleTypeExtensions</key>
            <array>
                <string>mks</string>
            </array>
            <key>LSItemContentTypes</key>
            <array>
                <string>org.matroska.mks</string>
            </array>
        </dict>
        <dict>
            <key>CFBundleTypeName</key>
            <string>Matroska 3D Video</string>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
            <key>LSHandlerRank</key>
            <string>Alternate</string>
            <key>CFBundleTypeExtensions</key>
            <array>
                <string>mk3d</string>
            </array>
            <key>LSItemContentTypes</key>
            <array>
                <string>org.matroska.mk3d</string>
            </array>
        </dict>
        <dict>
            <key>CFBundleTypeName</key>
            <string>WebM Media</string>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
            <key>LSHandlerRank</key>
            <string>Alternate</string>
            <key>CFBundleTypeExtensions</key>
            <array>
                <string>webm</string>
            </array>
            <key>LSItemContentTypes</key>
            <array>
                <string>org.webmproject.webm</string>
            </array>
        </dict>
    </array>
    <key>UTImportedTypeDeclarations</key>
    <array>
        <dict>
            <key>UTTypeConformsTo</key>
            <array>
                <string>public.movie</string>
            </array>
            <key>UTTypeDescription</key>
            <string>Matroska Video</string>
            <key>UTTypeIdentifier</key>
            <string>org.matroska.mkv</string>
            <key>UTTypeTagSpecification</key>
            <dict>
                <key>public.filename-extension</key>
                <array>
                    <string>mkv</string>
                </array>
                <key>public.mime-type</key>
                <array>
                    <string>video/x-matroska</string>
                </array>
            </dict>
        </dict>
        <dict>
            <key>UTTypeConformsTo</key>
            <array>
                <string>public.audio</string>
            </array>
            <key>UTTypeDescription</key>
            <string>Matroska Audio</string>
            <key>UTTypeIdentifier</key>
            <string>org.matroska.mka</string>
            <key>UTTypeTagSpecification</key>
            <dict>
                <key>public.filename-extension</key>
                <array>
                    <string>mka</string>
                </array>
                <key>public.mime-type</key>
                <array>
                    <string>audio/x-matroska</string>
                </array>
            </dict>
        </dict>
        <dict>
            <key>UTTypeConformsTo</key>
            <array>
                <string>public.data</string>
            </array>
            <key>UTTypeDescription</key>
            <string>Matroska Subtitles</string>
            <key>UTTypeIdentifier</key>
            <string>org.matroska.mks</string>
            <key>UTTypeTagSpecification</key>
            <dict>
                <key>public.filename-extension</key>
                <array>
                    <string>mks</string>
                </array>
            </dict>
        </dict>
        <dict>
            <key>UTTypeConformsTo</key>
            <array>
                <string>public.movie</string>
            </array>
            <key>UTTypeDescription</key>
            <string>Matroska 3D Video</string>
            <key>UTTypeIdentifier</key>
            <string>org.matroska.mk3d</string>
            <key>UTTypeTagSpecification</key>
            <dict>
                <key>public.filename-extension</key>
                <array>
                    <string>mk3d</string>
                </array>
            </dict>
        </dict>
        <dict>
            <key>UTTypeConformsTo</key>
            <array>
                <string>public.movie</string>
            </array>
            <key>UTTypeDescription</key>
            <string>WebM Media</string>
            <key>UTTypeIdentifier</key>
            <string>org.webmproject.webm</string>
            <key>UTTypeTagSpecification</key>
            <dict>
                <key>public.filename-extension</key>
                <array>
                    <string>webm</string>
                </array>
                <key>public.mime-type</key>
                <array>
                    <string>video/webm</string>
                </array>
            </dict>
        </dict>
    </array>
</dict>
</plist>
EOF

echo "==> Ad-hoc signing $APP_BUNDLE (no sandbox entitlements)..."
codesign --force --deep --sign - "$APP_BUNDLE"

echo "==> Creating styled DMG ($DMG_PATH)..."
STAGING_DIR="$TMP_WORK/dmg-staging"
RW_DMG="$TMP_WORK/Re.Inviska-rw.dmg"
mkdir -p "$STAGING_DIR"
cp -R "$APP_BUNDLE" "$STAGING_DIR/Re.Inviska.app"
ln -s /Applications "$STAGING_DIR/Applications"

# Calculate read-write DMG size (staged content + 24 MB headroom for .VolumeIcon.icns and .DS_Store)
STAGED_KB="$(du -sk "$STAGING_DIR" | awk '{print $1}')"
DMG_SIZE_MB="$(( (STAGED_KB / 1024) + 24 ))"

hdiutil create \
    -volname "$VOLUME_NAME" \
    -srcfolder "$STAGING_DIR" \
    -fs HFS+ \
    -size "${DMG_SIZE_MB}m" \
    -format UDRW \
    -ov \
    "$RW_DMG"

ATTACH_PLIST="$TMP_WORK/attach.plist"
hdiutil attach "$RW_DMG" -readwrite -noverify -noautoopen -plist > "$ATTACH_PLIST"

MOUNT_INFO="$(python3 -c '
import plistlib, sys
with open(sys.argv[1], "rb") as f:
    pl = plistlib.load(f)
for ent in pl.get("system-entities", []):
    mp = ent.get("mount-point")
    dev = ent.get("dev-entry")
    if mp and dev:
        print(dev)
        print(mp)
        break
' "$ATTACH_PLIST")"

MOUNT_DEV="$(printf '%s\n' "$MOUNT_INFO" | sed -n '1p')"
MOUNT_POINT="$(printf '%s\n' "$MOUNT_INFO" | sed -n '2p')"

if [[ -z "$MOUNT_DEV" || -z "$MOUNT_POINT" ]]; then
    echo "Error: failed to mount read-write DMG" >&2
    exit 1
fi

echo "==> Applying custom volume icon..."
cp "$APP_BUNDLE/Contents/Resources/AppIcon.icns" "$MOUNT_POINT/.VolumeIcon.icns"
if command -v SetFile >/dev/null 2>&1; then
    SetFile -c icnC "$MOUNT_POINT/.VolumeIcon.icns" 2>/dev/null || true
    SetFile -a C "$MOUNT_POINT" 2>/dev/null || true
fi
swift -e '
import AppKit
let iconPath = CommandLine.arguments[1]
let mountPath = CommandLine.arguments[2]
if let img = NSImage(contentsOfFile: iconPath) {
    _ = NSWorkspace.shared.setIcon(img, forFile: mountPath, options: [])
}
' "$APP_BUNDLE/Contents/Resources/AppIcon.icns" "$MOUNT_POINT" 2>/dev/null || true

# Configure Finder icon view layout cleanly (gracefully skipped in headless CI)
if [[ -z "${CI:-}" ]]; then
    echo "==> Configuring Finder DMG window layout..."
    VOLUME_DISK_NAME="$(basename "$MOUNT_POINT")"
    osascript <<APPLESCRIPT || echo "Note: skipping Finder DMG layout styling (Finder GUI unavailable)."
with timeout of 15 seconds
    tell application "Finder"
        tell disk "${VOLUME_DISK_NAME}"
            open
            set current view of container window to icon view
            set toolbar visible of container window to false
            set statusbar visible of container window to false
            try
                set sidebar width of container window to 0
            end try
            set the bounds of container window to {200, 140, 740, 480}
            set viewOptions to the icon view options of container window
            set arrangement of viewOptions to not arranged
            set icon size of viewOptions to 128
            set position of item "Re.Inviska.app" of container window to {150, 165}
            set position of item "Applications" of container window to {390, 165}
            update without registering applications
            delay 1
            close
        end tell
    end tell
end timeout
APPLESCRIPT
else
    echo "==> Headless CI detected; skipping Finder AppleScript styling."
fi

sync
hdiutil detach "$MOUNT_DEV" || hdiutil detach "$MOUNT_DEV" -force
MOUNT_DEV=""

echo "==> Compressing final UDZO DMG..."
hdiutil convert "$RW_DMG" -format UDZO -imagekey zlib-level=9 -ov -o "$DMG_PATH"

echo "==> Generating SHA-256 checksum ($SHA_PATH)..."
shasum -a 256 "dist/$DMG_NAME" > "$SHA_PATH"

echo "==> Done! Packaged v${VERSION}:"
echo "    App:    $APP_BUNDLE"
echo "    DMG:    $DMG_PATH"
echo "    SHA256: $SHA_PATH"
