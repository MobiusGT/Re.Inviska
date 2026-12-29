#!/usr/bin/env bash
#
# Builds dist/Re.Inviska.app, dist/Re.Inviska-arm64.dmg, and dist/Re.Inviska-arm64.dmg.sha256 (Apple Silicon only).
#
# Usage: ./scripts/package-dmg.sh [VERSION]
#   VERSION (argument or environment variable) overrides CFBundleShortVersionString and CFBundleVersion from
#   Info.plist.in and must match ^[0-9]+(\.[0-9]+){1,3}$. Without it, the Info.plist.in version ships unchanged.
#   dmgbuild comes from $DMGBUILD_BIN, else `dmgbuild` on PATH, else a cached venv at $DMGBUILD_VENV
#   (default .build/dmgbuild-venv) that this script creates on first use.
#
# Everything is staged in a private temp directory and only moved into dist/ after every check passes.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
INFO_PLIST_TEMPLATE="$ROOT_DIR/Info.plist.in"
DMGBUILD_SETTINGS="$ROOT_DIR/scripts/dmgbuild-settings.py"
APP_NAME="Re.Inviska.app"
APP_BUNDLE="$DIST_DIR/$APP_NAME"
DMG_NAME="Re.Inviska-arm64.dmg"
DMG_PATH="$DIST_DIR/$DMG_NAME"
SHA_PATH="$DMG_PATH.sha256"
VOLUME_NAME="Re.Inviska"
EXECUTABLE_NAME="ReInviska"
DISPLAY_NAME="Re:Inviska"
BUNDLE_ID="com.mobiusgt.reinviska"
DMGBUILD_REQUIREMENT="dmgbuild[badge_icons]>=1.6.7"
VERSION_PATTERN='^[0-9]+(\.[0-9]+){1,3}$'

die() {
    echo "Error: $*" >&2
    exit 1
}

plist_value() {
    plutil -extract "$1" raw -o - "$2"
}

# ---- Resolve the version before doing any work ----
[[ $# -le 1 ]] || die "usage: $0 [VERSION]"
[[ -f "$INFO_PLIST_TEMPLATE" ]] || die "missing $INFO_PLIST_TEMPLATE"
plutil -lint -s "$INFO_PLIST_TEMPLATE" || die "Info.plist.in is not a valid property list"

VERSION_OVERRIDE="${1:-${VERSION:-}}"
if [[ -n "$VERSION_OVERRIDE" ]]; then
    if [[ ! "$VERSION_OVERRIDE" =~ $VERSION_PATTERN ]]; then
        printf 'Error: invalid VERSION "%s" (expected 2-4 dot-separated numbers such as 1.2.0)\n' \
            "${VERSION_OVERRIDE//[^[:alnum:]._-]/?}" >&2
        exit 1
    fi
    APP_VERSION="$VERSION_OVERRIDE"
else
    APP_VERSION="$(plist_value CFBundleShortVersionString "$INFO_PLIST_TEMPLATE")" \
        || die "Info.plist.in has no CFBundleShortVersionString"
    [[ "$APP_VERSION" =~ $VERSION_PATTERN ]] || die "Info.plist.in CFBundleShortVersionString is not a release version"
fi

# ---- Private staging area; detach anything this run attached, then delete it ----
TMP_BASE="${TMPDIR:-/tmp}"
TMP_WORK="$(mktemp -d "${TMP_BASE%/}/re-inviska-package.XXXXXX")"
TMP_WORK_REAL="$(cd "$TMP_WORK" && pwd -P)"

detach_staged_images() {
    # Detach only disk images whose backing file lives in this run's staging directory.
    local info="$TMP_WORK/hdiutil-info.plist" index=0 image_path device
    hdiutil info -plist >"$info" 2>/dev/null || return 0
    while image_path="$(plist_value "images.$index.image-path" "$info" 2>/dev/null)"; do
        if [[ "$image_path" == "$TMP_WORK"/* || "$image_path" == "$TMP_WORK_REAL"/* ]]; then
            device="$(plist_value "images.$index.system-entities.0.dev-entry" "$info" 2>/dev/null || true)"
            if [[ -n "$device" ]]; then
                diskutil eject "$device" >/dev/null 2>&1 || hdiutil detach "$device" -force >/dev/null 2>&1 || true
            fi
        fi
        index=$((index + 1))
    done
}

cleanup() {
    [[ -d "$TMP_WORK" ]] || return 0
    detach_staged_images
    if mount | grep -Fq -e " on $TMP_WORK/" -e " on $TMP_WORK_REAL/"; then
        echo "Warning: a volume is still mounted inside $TMP_WORK; leaving it in place." >&2
        return 0
    fi
    rm -rf "$TMP_WORK"
}
trap 'exit 130' INT
trap 'exit 143' TERM
trap cleanup EXIT

# ---- Locate dmgbuild (installing it into a cached venv when absent) ----
resolve_dmgbuild() {
    if [[ -n "${DMGBUILD_BIN:-}" ]]; then
        [[ -f "$DMGBUILD_BIN" && -x "$DMGBUILD_BIN" ]] || die "DMGBUILD_BIN is not an executable file: $DMGBUILD_BIN"
        DMGBUILD="$DMGBUILD_BIN"
        return
    fi
    if command -v dmgbuild >/dev/null 2>&1; then
        DMGBUILD="$(command -v dmgbuild)"
        return
    fi

    local venv="${DMGBUILD_VENV:-$ROOT_DIR/.build/dmgbuild-venv}"
    local marker="$venv/.re-inviska-requirement"
    if [[ -x "$venv/bin/dmgbuild" && -f "$marker" ]] \
        && [[ "$(cat "$marker")" == "$DMGBUILD_REQUIREMENT" ]] \
        && "$venv/bin/python" -I -c 'import dmgbuild' >/dev/null 2>&1; then
        DMGBUILD="$venv/bin/dmgbuild"
        return
    fi

    command -v python3 >/dev/null 2>&1 || die "python3 is required to install $DMGBUILD_REQUIREMENT"
    if [[ -e "$venv" ]]; then
        # Only ever replace something that is a Python venv.
        [[ -f "$venv/pyvenv.cfg" ]] || die "DMGBUILD_VENV exists and is not a Python venv: $venv"
        rm -rf "$venv"
    fi
    echo "==> Installing $DMGBUILD_REQUIREMENT into $venv..."
    mkdir -p "$(dirname "$venv")"
    python3 -m venv "$venv"
    "$venv/bin/python" -m pip install --quiet --disable-pip-version-check "$DMGBUILD_REQUIREMENT"
    printf '%s' "$DMGBUILD_REQUIREMENT" >"$marker"
    DMGBUILD="$venv/bin/dmgbuild"
}

DMGBUILD=""
resolve_dmgbuild
echo "==> Using $("$DMGBUILD" --version 2>/dev/null || echo dmgbuild) ($DMGBUILD)"

echo "==> Packaging ${DISPLAY_NAME} v${APP_VERSION} (arm64)..."
cd "$ROOT_DIR"

# ---- arm64 release binary ----
echo "==> Building release arm64 binary..."
swift build -c release --arch arm64
BIN_DIR="$(swift build -c release --arch arm64 --show-bin-path)"
BUILT_BINARY="$BIN_DIR/$EXECUTABLE_NAME"
[[ -x "$BUILT_BINARY" ]] || die "expected executable at $BUILT_BINARY"

ARCH_INFO="$(file "$BUILT_BINARY")"
if [[ "$ARCH_INFO" != *"arm64"* || "$ARCH_INFO" == *"x86_64"* ]]; then
    die "expected arm64-only executable, got: $ARCH_INFO"
fi

STAGED_APP_BUNDLE="$TMP_WORK/$APP_NAME"
STAGED_INFO_PLIST="$STAGED_APP_BUNDLE/Contents/Info.plist"
STAGED_ICNS="$STAGED_APP_BUNDLE/Contents/Resources/AppIcon.icns"
STAGED_DMG_PATH="$TMP_WORK/$DMG_NAME"
STAGED_SHA_PATH="$TMP_WORK/$DMG_NAME.sha256"

# ---- App bundle ----
echo "==> Generating AppIcon.icns..."
ICONSET_DIR="$TMP_WORK/AppIcon.iconset"
swift "$ROOT_DIR/scripts/generate-icon.swift" "$ICONSET_DIR"
mkdir -p "$STAGED_APP_BUNDLE/Contents/MacOS" "$STAGED_APP_BUNDLE/Contents/Resources"
iconutil -c icns "$ICONSET_DIR" -o "$STAGED_ICNS"

echo "==> Assembling staged bundle ($STAGED_APP_BUNDLE)..."
cp "$BUILT_BINARY" "$STAGED_APP_BUNDLE/Contents/MacOS/$EXECUTABLE_NAME"
chmod +x "$STAGED_APP_BUNDLE/Contents/MacOS/$EXECUTABLE_NAME"

# Keep SwiftPM's bundle names and layout intact for Bundle.module. Swift Build
# compiles catalogs itself. Older command-line SwiftPM copies the raw catalog.
echo "==> Staging SwiftPM resource bundles..."
RESOURCES="$STAGED_APP_BUNDLE/Contents/Resources"
CORE_BUNDLE="ReInviska_ReInviskaCore.bundle"
for bundle in "$BIN_DIR"/*.bundle; do
    [[ -d "$bundle" ]] || continue
    ditto "$bundle" "$RESOURCES/$(basename "$bundle")"
done

core_resources="$RESOURCES/$CORE_BUNDLE"
[[ -d "$core_resources" ]] || die "missing SwiftPM bundle: $CORE_BUNDLE"
if [[ -d "$core_resources/Contents/Resources" ]]; then
    core_resources="$core_resources/Contents/Resources"
fi
if [[ -f "$core_resources/Localizable.xcstrings" ]]; then
    xcrun xcstringstool compile "$core_resources/Localizable.xcstrings" --output-directory "$core_resources"
fi
strings_path="${core_resources#"$RESOURCES/"}"/en.lproj/Localizable.strings
[[ -s "$RESOURCES/$strings_path" ]] || die "missing compiled English localization"

# SwiftPM does not produce App Intents metadata, and Shortcuts cannot see an app without it.
echo "==> Extracting App Intents metadata..."
INTENTS_SOURCE="$ROOT_DIR/Sources/ReInviskaCore/Intents/ReInviskaShortcuts.swift"
INTENTS_DIR="$TMP_WORK/app-intents"
INTENTS_ACTIONS="Metadata.appintents/extract.actionsdata"
INTENTS_PROCESSOR="$(xcrun --find appintentsmetadataprocessor 2>/dev/null)" \
    || die "Xcode is required to extract App Intents metadata"
XCODE_BUILD="$(xcodebuild -version | awk '/^Build version/ {print $3}')"
SWIFTC="$(xcrun --find swiftc)"
TOOLCHAIN_DIR="${SWIFTC%/usr/bin/swiftc}"
SDK_ROOT="$(xcrun --sdk macosx --show-sdk-path)"
DEPLOYMENT_TARGET="$(plist_value LSMinimumSystemVersion "$INFO_PLIST_TEMPLATE")"
TARGET_TRIPLE="arm64-apple-macos$DEPLOYMENT_TARGET"

mkdir -p "$INTENTS_DIR"
printf '%s\n' '["AppIntent","AppShortcutsProvider","AppEntity","AppEnum"]' >"$INTENTS_DIR/protocols.json"
printf '%s\n' "$INTENTS_SOURCE" >"$INTENTS_DIR/sources.txt"
printf '%s\n' "$INTENTS_DIR/intents.swiftconstvalues" >"$INTENTS_DIR/const-values.txt"
other_sources=()
while IFS= read -r -d '' source; do
    other_sources+=("$source")
done < <(find "$ROOT_DIR/Sources/ReInviskaCore" -name '*.swift' ! -path "$INTENTS_SOURCE" -print0)
"$SWIFTC" -frontend -typecheck -primary-file "$INTENTS_SOURCE" "${other_sources[@]}" \
    -module-name ReInviskaCore -swift-version 6 -target "$TARGET_TRIPLE" -sdk "$SDK_ROOT" \
    -plugin-path "$TOOLCHAIN_DIR/usr/lib/swift/host/plugins" \
    -const-gather-protocols-file "$INTENTS_DIR/protocols.json" \
    -emit-const-values-path "$INTENTS_DIR/intents.swiftconstvalues"
# Xcode 26 builds pass --compile-time-extraction and the binary. Later releases still accept both.
"$INTENTS_PROCESSOR" --force --compile-time-extraction --binary-file "$BUILT_BINARY" \
    --output "$RESOURCES" --module-name ReInviskaCore \
    --toolchain-dir "$TOOLCHAIN_DIR" --sdk-root "$SDK_ROOT" --xcode-version "$XCODE_BUILD" \
    --platform-family macOS --deployment-target "$DEPLOYMENT_TARGET" --target-triple "$TARGET_TRIPLE" \
    --source-file-list "$INTENTS_DIR/sources.txt" --swift-const-vals-list "$INTENTS_DIR/const-values.txt"
plist_value actions.ExtractWithPresetIntent.identifier "$RESOURCES/$INTENTS_ACTIONS" >/dev/null \
    || die "App Intents metadata is missing ExtractWithPresetIntent"

echo "==> Writing Info.plist from Info.plist.in..."
cp "$INFO_PLIST_TEMPLATE" "$STAGED_INFO_PLIST"
if [[ -n "$VERSION_OVERRIDE" ]]; then
    # APP_VERSION is digits and dots only (validated above), so it cannot alter the PlistBuddy commands.
    /usr/libexec/PlistBuddy \
        -c "Set :CFBundleShortVersionString $APP_VERSION" \
        -c "Set :CFBundleVersion $APP_VERSION" \
        "$STAGED_INFO_PLIST"
fi
plutil -lint "$STAGED_INFO_PLIST"

expect_plist_value() {
    local actual
    actual="$(plist_value "$1" "$STAGED_INFO_PLIST" 2>/dev/null || true)"
    [[ "$actual" == "$2" ]] || die "Info.plist $1 is '$actual', expected '$2'"
}
expect_plist_value CFBundleIdentifier "$BUNDLE_ID"
expect_plist_value CFBundleExecutable "$EXECUTABLE_NAME"
expect_plist_value CFBundleName "$DISPLAY_NAME"
expect_plist_value CFBundleDisplayName "$DISPLAY_NAME"
expect_plist_value CFBundleIconFile "AppIcon"
expect_plist_value LSMinimumSystemVersion "26.0"
expect_plist_value LSArchitecturePriority.0 "arm64"
expect_plist_value CFBundleShortVersionString "$APP_VERSION"
if [[ -n "$VERSION_OVERRIDE" ]]; then
    expect_plist_value CFBundleVersion "$APP_VERSION"
else
    [[ "$(plist_value CFBundleVersion "$STAGED_INFO_PLIST")" =~ $VERSION_PATTERN ]] \
        || die "Info.plist.in CFBundleVersion is not a release version"
fi

echo "==> Ad-hoc signing staged bundle (no sandbox entitlements)..."
codesign --force --deep --sign - "$STAGED_APP_BUNDLE"
codesign --verify --deep --strict "$STAGED_APP_BUNDLE"

# ---- Disk image ----
echo "==> Rendering DMG background (1x + 2x)..."
BACKGROUND_DIR="$TMP_WORK/dmg-background"
swift "$ROOT_DIR/scripts/generate-dmg-background.swift" "$BACKGROUND_DIR"
[[ -f "$BACKGROUND_DIR/dmg-background.png" && -f "$BACKGROUND_DIR/dmg-background@2x.png" ]] \
    || die "DMG background was not rendered"

echo "==> Building DMG with dmgbuild..."
"$DMGBUILD" \
    -s "$DMGBUILD_SETTINGS" \
    -D "app=$STAGED_APP_BUNDLE" \
    -D "background=$BACKGROUND_DIR/dmg-background.png" \
    -D "badge_icon=$STAGED_ICNS" \
    "$VOLUME_NAME" \
    "$STAGED_DMG_PATH"
[[ -f "$STAGED_DMG_PATH" ]] || die "dmgbuild did not produce $STAGED_DMG_PATH"

echo "==> Verifying DMG checksum..."
hdiutil verify "$STAGED_DMG_PATH"

echo "==> Verifying DMG contents (read-only mount)..."
VERIFY_MOUNT="$TMP_WORK/verify-mount"
ATTACH_PLIST="$TMP_WORK/verify-attach.plist"
# macOS 26 `diskutil image attach` exits 64 when the mount point is missing; only later releases create it.
mkdir -p "$VERIFY_MOUNT"
diskutil image attach --plist --readOnly --nobrowse --mountPoint "$VERIFY_MOUNT" "$STAGED_DMG_PATH" >"$ATTACH_PLIST"
VERIFY_DEVICE="$(plist_value system-entities.0.dev-entry "$ATTACH_PLIST")"

VISIBLE_ENTRIES="$(cd "$VERIFY_MOUNT" && ls -1 | tr '\n' ' ')"
[[ "$VISIBLE_ENTRIES" == "Applications $APP_NAME " ]] || die "unexpected DMG contents: $VISIBLE_ENTRIES"
[[ -L "$VERIFY_MOUNT/Applications" && "$(readlink "$VERIFY_MOUNT/Applications")" == "/Applications" ]] \
    || die "DMG Applications entry is not a symlink to /Applications"
mounted_resources="$VERIFY_MOUNT/$APP_NAME/Contents/Resources"
[[ -d "$mounted_resources/$CORE_BUNDLE" && -s "$mounted_resources/$strings_path" ]] \
    || die "DMG is missing the SwiftPM bundle or its English localization"
[[ -s "$mounted_resources/$INTENTS_ACTIONS" ]] || die "DMG is missing its App Intents metadata"
codesign --verify --deep --strict "$VERIFY_MOUNT/$APP_NAME"
[[ "$(plist_value CFBundleShortVersionString "$VERIFY_MOUNT/$APP_NAME/Contents/Info.plist")" == "$APP_VERSION" ]] \
    || die "DMG app version does not match $APP_VERSION"
[[ -f "$VERIFY_MOUNT/.DS_Store" ]] || die "DMG is missing its Finder layout (.DS_Store)"
[[ -f "$VERIFY_MOUNT/.VolumeIcon.icns" ]] || die "DMG is missing its volume icon"
[[ -f "$VERIFY_MOUNT/.background.tiff" ]] || die "DMG is missing its HiDPI background (.background.tiff)"
BACKGROUND_REPS="$(tiffutil -info "$VERIFY_MOUNT/.background.tiff" 2>/dev/null | grep -c '^Directory at' || true)"
[[ "$BACKGROUND_REPS" -ge 2 ]] || die "DMG background has $BACKGROUND_REPS representation(s); expected 1x + 2x"

diskutil eject "$VERIFY_DEVICE" >/dev/null

# ---- Checksum and publish ----
echo "==> Generating SHA-256 checksum..."
DMG_HASH="$(shasum -a 256 "$STAGED_DMG_PATH" | awk '{print $1}')"
# Record the bare DMG name so downloaders can run `shasum -a 256 -c` next to the DMG (e.g. in ~/Downloads).
printf '%s  %s\n' "$DMG_HASH" "$DMG_NAME" >"$STAGED_SHA_PATH"

echo "==> Publishing verified artifacts to $DIST_DIR..."
mkdir -p "$DIST_DIR"
rm -rf "$APP_BUNDLE"
mv "$STAGED_APP_BUNDLE" "$APP_BUNDLE"
mv -f "$STAGED_DMG_PATH" "$DMG_PATH"
mv -f "$STAGED_SHA_PATH" "$SHA_PATH"

(cd "$DIST_DIR" && shasum -a 256 -c "$DMG_NAME.sha256")

echo "==> Done! Packaged ${DISPLAY_NAME} v${APP_VERSION}:"
echo "    App:    $APP_BUNDLE"
echo "    DMG:    $DMG_PATH"
echo "    SHA256: $SHA_PATH"
