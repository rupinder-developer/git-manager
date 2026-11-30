#!/bin/bash
# Builds "Git Manager.app" (universal: Apple Silicon + Intel) into app/dist/.
#
#   ./scripts/build.sh            # release build, ad-hoc signed (runs on this Mac)
#   SIGN_IDENTITY="Developer ID Application: …" ./scripts/build.sh
#
# Optional: GITHUB_CLIENT_ID=Ov23… enables "Sign in with browser" (GitHub OAuth App with Device Flow).
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$(pwd)"
DIST="$ROOT/dist"
APP="$DIST/Git Manager.app"

# App icon (generated from code, so it's reviewable and needs no design tools).
if [[ ! -f Resources/AppIcon.icns ]]; then
  echo "Drawing the app icon…"
  ICONSET="$(mktemp -d)/AppIcon.iconset"
  mkdir -p "$ICONSET"
  swift scripts/make-icon.swift "$ICONSET/icon_512x512@2x.png" >/dev/null
  for s in 16 32 128 256 512; do
    sips -z $s $s "$ICONSET/icon_512x512@2x.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    d=$((s * 2))
    [[ $s != 512 ]] && sips -z $d $d "$ICONSET/icon_512x512@2x.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o Resources/AppIcon.icns
fi

echo "Compiling (universal)…"
swift build -c release --arch arm64 --arch x86_64 2>&1 | grep -E "error|warning: |Compiling|Build complete" || true
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/GitManager"
[[ -x "$BIN" ]] || { echo "Build failed." >&2; exit 1; }

echo "Assembling the app bundle…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/GitManager"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"

if [[ -n "${GITHUB_CLIENT_ID:-}" ]]; then
  /usr/libexec/PlistBuddy -c "Set :GitHubClientID $GITHUB_CLIENT_ID" "$APP/Contents/Info.plist"
fi
if [[ -n "${VERSION:-}" ]]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
fi
if [[ -n "${BUILD_NUMBER:-}" ]]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$APP/Contents/Info.plist"
fi

if [[ -n "${SIGN_IDENTITY:-}" ]]; then
  echo "Signing with $SIGN_IDENTITY…"
  codesign --force --options runtime --timestamp --entitlements Resources/GitManager.entitlements \
    --sign "$SIGN_IDENTITY" "$APP"
else
  codesign --force --sign - "$APP"
fi
codesign --verify --strict "$APP"

echo "Built: $APP"
