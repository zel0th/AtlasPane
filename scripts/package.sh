#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "$(uname -m)" = arm64 ]] || { echo "Requires Apple Silicon"; exit 1; }
swift build -c release
bin="$(swift build -c release --show-bin-path)/AtlasPane"
root="dist/AtlasPane.app/Contents"
rm -rf dist/AtlasPane.app
mkdir -p "$root/MacOS" "$root/Resources" dist/AtlasPane.iconset
cp "$bin" "$root/MacOS/AtlasPane"
cp Resources/Info.plist "$root/Info.plist"
swift scripts/icon.swift dist/icon.png
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" dist/icon.png --out "dist/AtlasPane.iconset/icon_${size}x${size}.png" >/dev/null
  sips -z "$((size*2))" "$((size*2))" dist/icon.png --out "dist/AtlasPane.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns dist/AtlasPane.iconset -o "$root/Resources/AppIcon.icns"
plutil -lint "$root/Info.plist"
codesign --force --sign - --timestamp=none dist/AtlasPane.app
codesign --verify --deep --strict --verbose=2 dist/AtlasPane.app
[[ "$(lipo -archs "$root/MacOS/AtlasPane")" = arm64 ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$root/Info.plist")" = 0.1.6 ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$root/Info.plist")" = 7 ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$root/Info.plist")" = com.zel0th.AtlasPane ]]
(cd dist && ditto -c -k --keepParent AtlasPane.app AtlasPane-0.1.6-macOS-arm64.zip && unzip -tq AtlasPane-0.1.6-macOS-arm64.zip && shasum -a 256 AtlasPane-0.1.6-macOS-arm64.zip > SHA256SUMS && shasum -a 256 -c SHA256SUMS)
