#!/bin/bash
# Builds "Voice Booth.app" and (with --install) copies it to /Applications.
set -euo pipefail
cd "$(dirname "$0")/.."
APP="build/Voice Booth.app"

echo "▸ compiling"
swift build -c release --arch arm64 2>&1 | grep -vE '^\[|^Building|^Build complete' || true
BIN="$(swift build -c release --arch arm64 --show-bin-path)/VoiceBooth"

echo "▸ icon"
mkdir -p build
if [ ! -f build/AppIcon.icns ] || [ scripts/make-icon.swift -nt build/AppIcon.icns ]; then
  swift scripts/make-icon.swift build/icon-1024.png >/dev/null
  ICONSET=build/AppIcon.iconset
  rm -rf "$ICONSET"; mkdir -p "$ICONSET"
  for s in 16 32 128 256 512; do
    sips -z $s $s build/icon-1024.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    d=$((s * 2))
    sips -z $d $d build/icon-1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o build/AppIcon.icns
fi

echo "▸ bundle"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/VoiceBooth"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "▸ sign (ad-hoc, this Mac only)"
codesign --force --deep --sign - "$APP"

if [ "${1:-}" = "--install" ]; then
  echo "▸ install"
  pkill -x VoiceBooth 2>/dev/null || true
  rm -rf "/Applications/Voice Booth.app"
  cp -R "$APP" "/Applications/Voice Booth.app"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "/Applications/Voice Booth.app" >/dev/null 2>&1 || true
  echo "✓ installed → /Applications/Voice Booth.app"
else
  echo "✓ built → $APP   (run with --install to copy it to /Applications)"
fi
