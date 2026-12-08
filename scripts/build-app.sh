#!/usr/bin/env bash
# Build "Bluetti Monitor.app" and a zip of it in build/.
#
#   scripts/build-app.sh                  local identity if configured, otherwise ad-hoc
#   UNIVERSAL=1 scripts/build-app.sh      universal distribution build (ad-hoc by default)
#   RELEASE=1 scripts/build-app.sh        distribution build for this architecture
#   LOCAL_SIGN_IDENTITY=<SHA-1> scripts/build-app.sh  override the local identity
#   SIGN_IDENTITY="Developer ID Application: …" NOTARY_PROFILE=name scripts/build-app.sh
#                                         signed and notarized, for sharing
#
# Needs macOS 14+ and Xcode or the Command Line Tools (xcode-select --install).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

APP="build/Bluetti Monitor.app"
# The same user-owned identity can be reused by other local macOS projects.
# Never source this file as shell code. Its only content is a certificate SHA-1.
LOCAL_IDENTITY_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/local-macos-signing/identity"
LOCAL_IDENTITY=""
SIGNING_MODE="ad-hoc"
if [[ -n "${SIGN_IDENTITY:-}" ]]; then
    SIGNING_MODE="distribution identity"
elif [[ "${UNIVERSAL:-}" != 1 && "${RELEASE:-}" != 1 ]]; then
    LOCAL_IDENTITY="${LOCAL_SIGN_IDENTITY:-}"
    if [[ -z "$LOCAL_IDENTITY" && -f "$LOCAL_IDENTITY_FILE" ]]; then
        LOCAL_IDENTITY="$(cat "$LOCAL_IDENTITY_FILE")"
        if [[ -z "$LOCAL_IDENTITY" ]]; then
            echo "Empty local signing identity file: $LOCAL_IDENTITY_FILE" >&2
            exit 1
        fi
    fi
    if [[ -n "$LOCAL_IDENTITY" ]]; then
        if [[ ! "$LOCAL_IDENTITY" =~ ^[[:xdigit:]]{40}$ ]]; then
            echo "Local signing identity must be a 40-character certificate SHA-1." >&2
            exit 1
        fi
        LOCAL_IDENTITY="$(printf '%s' "$LOCAL_IDENTITY" | tr '[:lower:]' '[:upper:]')"
        if ! security find-identity -v -p codesigning | awk -v id="$LOCAL_IDENTITY" '$2 == id { found = 1 } END { exit !found }'; then
            echo "Configured local signing identity is not available: $LOCAL_IDENTITY" >&2
            echo "Check Keychain Access or use RELEASE=1 for an ad-hoc build." >&2
            exit 1
        fi
        SIGNING_MODE="local certificate"
    fi
fi

if [[ -n "${NOTARY_PROFILE:-}" && -z "${SIGN_IDENTITY:-}" ]]; then
    echo "NOTARY_PROFILE requires a distribution SIGN_IDENTITY." >&2
    exit 1
fi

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
elif [[ -n "$LOCAL_IDENTITY" ]]; then
    codesign --force --timestamp=none --sign "$LOCAL_IDENTITY" "$APP"
else
    codesign --force --sign - "$APP" # ad-hoc: runs on this Mac
fi
codesign --verify --strict "$APP"

ZIP_SUFFIX=""
[[ -n "$LOCAL_IDENTITY" ]] && ZIP_SUFFIX="-local"
ZIP="build/BluettiMonitor-$(defaults read "$PWD/$APP/Contents/Info" CFBundleShortVersionString)${ZIP_SUFFIX}.zip"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"

if [[ -n "${SIGN_IDENTITY:-}" && -n "${NOTARY_PROFILE:-}" ]]; then
    xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$APP"
    rm -f "$ZIP" && ditto -c -k --keepParent "$APP" "$ZIP"
fi

echo "Built $APP"
echo "      Build: $BUILD_NUMBER · Revision: $REVISION · $BUILD_DATE"
echo "      Signing: $SIGNING_MODE"
echo "      $ZIP"
