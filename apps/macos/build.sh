#!/bin/bash
# Builds Focal.app next to this script. Needs only Xcode Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"
ROOT="$(pwd)"
VERSION="${FOCAL_VERSION:-$(tr -d '[:space:]' < "$ROOT/VERSION")}"
UPDATE_REPO="${FOCAL_UPDATE_REPO:-PKRacha/focal}"   # GitHub repo whose releases "Check for Updates" reads
SHARED="$ROOT/../../shared"   # brand assets shared by every Focal app
APP="$ROOT/Focal.app"
CLT_SDKS="/Library/Developer/CommandLineTools/SDKs"

# FOCAL_BUILD_PATH moves SwiftPM's build cache (default .build) elsewhere.
SP=(); if [ -n "${FOCAL_BUILD_PATH:-}" ]; then SP=(--scratch-path "$FOCAL_BUILD_PATH"); fi
build() { swift build -c release --product Focal ${SP[@]+"${SP[@]}"} "$@" > "$ROOT/.build-log.txt" 2>&1; }

echo "→ Compiling…"
if ! build; then
  # Some CLT releases ship an SDK whose SwiftUI needs a macro plugin the CLT lacks; fall back to an older SDK.
  ok=0
  for sdk in $(ls -d "$CLT_SDKS"/MacOSX2*.*.sdk 2>/dev/null | sort -r); do
    echo "  retrying with $(basename "$sdk")"
    rm -rf "${FOCAL_BUILD_PATH:-$ROOT/.build}" 2>/dev/null || true   # an editor indexer may be writing in .build
    if SDKROOT="$sdk" build; then ok=1; break; fi
  done
  if [ "$ok" != 1 ]; then tail -30 "$ROOT/.build-log.txt"; exit 1; fi
fi
BIN="$(swift build -c release ${SP[@]+"${SP[@]}"} --show-bin-path)/Focal"

echo "→ Icon…"
ICON="$ROOT/Resources/AppIcon.icns"
if [ ! -f "$ICON" ] || [ "$ROOT/Scripts/make_icon.swift" -nt "$ICON" ]; then
  mkdir -p "$ROOT/Resources"
  T="$(mktemp -d)"
  swift "$ROOT/Scripts/make_icon.swift" "$T/icon_1024.png" > /dev/null
  SET="$T/AppIcon.iconset"; mkdir -p "$SET"
  for s in 16 32 128 256 512; do
    sips -z $s $s "$T/icon_1024.png" --out "$SET/icon_${s}x${s}.png" > /dev/null
    d=$((s*2)); sips -z $d $d "$T/icon_1024.png" --out "$SET/icon_${s}x${s}@2x.png" > /dev/null
  done
  iconutil -c icns "$SET" -o "$ICON"
  cp "$T/icon_1024.png" "$SHARED/brand/logo.png"
  rm -rf "$T"
fi

echo "→ Bundling…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Focal"
cp "$ICON" "$APP/Contents/Resources/AppIcon.icns"
mkdir -p "$APP/Contents/Resources/Fonts"
cp "$SHARED"/brand/fonts/*.otf "$SHARED/brand/fonts/OFL.txt" "$APP/Contents/Resources/Fonts/"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Focal</string>
  <key>CFBundleDisplayName</key><string>Focal</string>
  <key>CFBundleExecutable</key><string>Focal</string>
  <key>CFBundleIdentifier</key><string>local.focal.app</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>FocalUpdateRepo</key><string>$UPDATE_REPO</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>ATSApplicationFontsPath</key><string>Fonts</string>
</dict></plist>
PLIST
codesign -s - --force "$APP" > /dev/null 2>&1
echo "✓ Built $APP ($VERSION)"
