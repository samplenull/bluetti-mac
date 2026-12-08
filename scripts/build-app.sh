#!/usr/bin/env bash
# Build "Bluetti Monitor.app" and a zip of it in build/.
#
#   scripts/build-app.sh                  ad-hoc signed, for this Mac
#   UNIVERSAL=1 scripts/build-app.sh      Apple silicon + Intel (needs Xcode)
#   SIGN_IDENTITY="Developer ID Application: …" NOTARY_PROFILE=name scripts/build-app.sh
#                                         signed and notarized, for sharing
#
# Needs macOS 14+ and Xcode or the Command Line Tools (xcode-select --install).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

APP="build/Bluetti Monitor.app"
ARCHS=()
[[ "${UNIVERSAL:-}" == 1 ]] && ARCHS=(--arch arm64 --arch x86_64)

swift build -c release --product BluettiMonitor ${ARCHS[@]+"${ARCHS[@]}"}
BIN="$(swift build -c release --product BluettiMonitor ${ARCHS[@]+"${ARCHS[@]}"} --show-bin-path)/BluettiMonitor"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/BluettiMonitor"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# Bundle the original critical-battery alert before code signing.
swift scripts/generate-alert-sound.swift "$APP/Contents/Resources/CriticalBattery.wav"

# Derive the bundle build number from the checked-out Git history.
# Source archives without Git metadata retain the Info.plist fallback.
BUILD_NUMBER="$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP/Contents/Info.plist")"
if [[ -e .git ]]; then
    if GIT_BUILD_NUMBER="$(git rev-list --count HEAD 2>/dev/null)" && [[ "$GIT_BUILD_NUMBER" =~ ^[1-9][0-9]*$ ]]; then
        BUILD_NUMBER="$GIT_BUILD_NUMBER"
        /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$APP/Contents/Info.plist"
    fi
    if [[ "$(git rev-parse --is-shallow-repository 2>/dev/null || true)" == true ]]; then
        echo "Warning: shallow Git history; build number counts only available commits." >&2
    fi
fi

# Identify the actual build, including locally built PRs. Set before signing.
REVISION="$(git rev-parse --short=12 HEAD 2>/dev/null || echo unknown)"
if [[ "$REVISION" != unknown ]] && [[ -n "$(git status --porcelain --untracked-files=no)" ]]; then
    REVISION="$REVISION-dirty"
fi
BUILD_DATE="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
/usr/libexec/PlistBuddy -c "Add :BluettiBuildRevision string $REVISION" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Add :BluettiBuildDate string $BUILD_DATE" "$APP/Contents/Info.plist"

# App icon from the 1024 px PNG.
ICONSET="build/AppIcon.iconset"
rm -rf "$ICONSET" && mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
    sips -z $size $size Resources/AppIcon.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    sips -z $((size * 2)) $((size * 2)) Resources/AppIcon.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

if [[ -n "${SIGN_IDENTITY:-}" ]]; then
    codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP"
else
    codesign --force --sign - "$APP" # ad-hoc: runs on this Mac
fi

ZIP="build/BluettiMonitor-$(defaults read "$PWD/$APP/Contents/Info" CFBundleShortVersionString).zip"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"

if [[ -n "${SIGN_IDENTITY:-}" && -n "${NOTARY_PROFILE:-}" ]]; then
    xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$APP"
    rm -f "$ZIP" && ditto -c -k --keepParent "$APP" "$ZIP"
fi

echo "Built $APP"
echo "      Build: $BUILD_NUMBER · Revision: $REVISION · $BUILD_DATE"
echo "      $ZIP"
