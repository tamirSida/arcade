#!/bin/bash
# Build Arcade.app from the Swift package.
# Usage: scripts/build_app.sh [release|debug]
#   ARCH=native scripts/build_app.sh   -> this Mac's architecture only (faster)
#   default                            -> universal binary (Apple silicon + Intel)
#   ZIP=1 scripts/build_app.sh         -> also writes build/Arcade-macOS.zip (for sharing)
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG="${1:-release}"
APP="build/Arcade.app"
VERSION="${VERSION:-1.1}"

if [ "${ARCH:-universal}" = "native" ]; then
  ARCH_FLAGS=()
else
  ARCH_FLAGS=(--arch arm64 --arch x86_64)
fi

echo "==> swift build -c $CONFIG ${ARCH_FLAGS[*]:-}"
swift build -c "$CONFIG" ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} --product ArcadeApp
BIN_DIR="$(swift build -c "$CONFIG" ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} --show-bin-path)"

echo "==> assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/ArcadeApp" "$APP/Contents/MacOS/Arcade"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Arcade</string>
  <key>CFBundleDisplayName</key><string>Arcade</string>
  <key>CFBundleIdentifier</key><string>local.arcade.cabinet</string>
  <key>CFBundleExecutable</key><string>Arcade</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.arcade-games</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>GCSupportsControllerUserInteraction</key><true/>
  <key>GCSupportedGameControllers</key>
  <array>
    <dict><key>ProfileName</key><string>ExtendedGamepad</string></dict>
    <dict><key>ProfileName</key><string>MicroGamepad</string></dict>
  </array>
</dict>
</plist>
PLIST

echo "==> icon"
ICON_TMP="$(mktemp -d)"
swift scripts/make_icon.swift "$ICON_TMP/icon.png"
ICONSET="$ICON_TMP/AppIcon.iconset"; mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z $s $s "$ICON_TMP/icon.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) "$ICON_TMP/icon.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$ICON_TMP"

echo "==> ad-hoc codesign (not notarized)"
codesign --force --sign - "$APP"
lipo -info "$APP/Contents/MacOS/Arcade"

if [ "${ZIP:-0}" = "1" ]; then
  rm -f build/Arcade-macOS.zip
  # ditto keeps the bundle structure and signature intact (plain zip can break it).
  ditto -c -k --keepParent "$APP" build/Arcade-macOS.zip
  echo "Zipped: $(pwd)/build/Arcade-macOS.zip"
fi

echo "Built: $(pwd)/$APP"
