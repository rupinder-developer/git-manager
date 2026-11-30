#!/bin/bash
# Builds a signed, notarised release of Git Manager that opens on any Mac without a warning.
#
#   ./scripts/release.sh               # build, sign, notarise, staple and verify into dist/
#   ./scripts/release.sh 1.0.1         # same, after setting the version to 1.0.1 (bumps the build number)
#   ./scripts/release.sh --publish     # also upload to the GitHub release v<version> (creates it if missing)
#
# Needs, once per Mac (both live in the login Keychain):
#   - a "Developer ID Application" certificate with its private key
#       check: security find-identity -v -p codesigning
#   - a notarytool profile (default name "pocket-album"; set NOTARY_PROFILE to use another)
#       create: xcrun notarytool store-credentials <name> --apple-id <apple id> --team-id <team id>
#
# Optional: GITHUB_CLIENT_ID=Ov23… turns on "Sign in with browser" (GitHub OAuth App with Device Flow).
set -euo pipefail

cd "$(dirname "$0")/.."

IDENTITY="${SIGN_IDENTITY:-Developer ID Application: Rupinder Singh (5945K5HJH8)}"
PROFILE="${NOTARY_PROFILE:-pocket-album}"
PUBLISH=0
NEW_VERSION=""
for arg in "$@"; do
  case "$arg" in
    --publish) PUBLISH=1 ;;
    [0-9]*) NEW_VERSION="$arg" ;;
    *) echo "Unknown argument: $arg" >&2; exit 2 ;;
  esac
done

PLIST=Resources/Info.plist
if [[ -n "$NEW_VERSION" ]]; then
  BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$PLIST")
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $NEW_VERSION" "$PLIST"
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $((BUILD + 1))" "$PLIST"
  echo "Version set to $NEW_VERSION (build $((BUILD + 1)))."
fi
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$PLIST")

if ! security find-identity -v -p codesigning | grep -qF "$IDENTITY"; then
  echo "The signing certificate \"$IDENTITY\" is not in the Keychain." >&2
  exit 1
fi
if ! xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1; then
  echo "The notary profile \"$PROFILE\" is missing or its password no longer works. Create it with:" >&2
  echo "  xcrun notarytool store-credentials $PROFILE --apple-id <apple id> --team-id <team id>" >&2
  exit 1
fi

echo "Running tests…"
swift test 2>&1 | grep -E "Executed .* tests" | tail -1

SIGN_IDENTITY="$IDENTITY" ./scripts/build.sh

DIST=dist
APP="$DIST/Git Manager.app"
ZIP="$DIST/GitManager-$VERSION.zip"
DMG="$DIST/GitManager-$VERSION.dmg"
LATEST_DMG="$DIST/GitManager.dmg"
rm -f "$DIST"/*.zip "$DIST"/*.dmg

echo "Notarising the app (a few minutes)…"
ditto -c -k --keepParent "$APP" "$DIST/notarize.zip"
xcrun notarytool submit "$DIST/notarize.zip" --keychain-profile "$PROFILE" --wait
rm "$DIST/notarize.zip"
xcrun stapler staple "$APP"

echo "Packing…"
ditto -c -k --keepParent "$APP" "$ZIP"
STAGE="$(mktemp -d)"
ditto "$APP" "$STAGE/Git Manager.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "Git Manager" -srcfolder "$STAGE" -ov -format UDZO -quiet "$DMG"
rm -rf "$STAGE"
codesign --force --timestamp --sign "$IDENTITY" "$DMG"

echo "Notarising the disk image…"
xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$DMG"
cp "$DMG" "$LATEST_DMG"

echo "Checking Gatekeeper…"
spctl -a -vv "$APP" 2>&1 | grep -q "Notarized Developer ID" || { echo "App is not accepted as notarised." >&2; exit 1; }
spctl -a -t open --context context:primary-signature -vv "$DMG" 2>&1 | grep -q "Notarized Developer ID" \
  || { echo "DMG is not accepted as notarised." >&2; exit 1; }
echo "App and DMG accepted: Notarized Developer ID."
( cd "$DIST" && shasum -a 256 "$(basename "$DMG")" "$(basename "$ZIP")" > SHA256SUMS.txt )

if [[ "$PUBLISH" == 1 ]]; then
  TAG="v$VERSION"
  FILES=("$LATEST_DMG" "$DMG" "$ZIP" "$DIST/SHA256SUMS.txt")
  if gh release view "$TAG" >/dev/null 2>&1; then
    echo "Replacing files on release $TAG…"
    gh release upload "$TAG" "${FILES[@]}" --clobber
  else
    echo "Creating release $TAG…"
    NOTES="$(mktemp)"
    if [[ -f "../.github/release-notes/$TAG.md" ]]; then cp "../.github/release-notes/$TAG.md" "$NOTES"; else echo "Git Manager $VERSION" > "$NOTES"; fi
    gh release create "$TAG" "${FILES[@]}" --target main --title "Git Manager $VERSION" --notes-file "$NOTES"
  fi
  gh release view "$TAG" --json url --jq .url
fi

echo
echo "Done:"
ls -lh "$DIST" | tail -n +2
