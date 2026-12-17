#!/bin/bash
# Builds Focal.app and packs it into dist/Focal-<version>.dmg (drag to Applications), plus a .sha256 file.
# Upload both to a GitHub release tagged v<version>; "Check for Updates" in the app installs from there.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
VERSION="${FOCAL_VERSION:-$(tr -d '[:space:]' < VERSION)}"
./build.sh
DIST="$ROOT/dist"; mkdir -p "$DIST"
DMG="$DIST/Focal-$VERSION.dmg"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "$ROOT/Focal.app" "$STAGE/Focal.app"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -volname "Focal $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" > /dev/null
(cd "$DIST" && shasum -a 256 "$(basename "$DMG")" > "$(basename "$DMG").sha256")
echo "✓ $DMG"
echo "✓ $DMG.sha256"
