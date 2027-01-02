#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "${GITHUB_ACTIONS:-}" = true ]] || { echo 'Synthetic render runs only on a hosted macOS CI GUI.' >&2; exit 2; }
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
ditto dist/AtlasPane.app "$scratch/AtlasPane.app"
app="$scratch/AtlasPane.app"
# Unique bundle, no user prefs, no live permissions or window/app enumeration.
# The fixture does not register hooks or alter the desktop.
 /usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier com.zel0th.AtlasPane.QAFixture' "$app/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$app"
mkdir -p dist/screenshots/{en,ru}
for lang in en ru; do
  ATLAS_QA_FIXTURE=1 "$app/Contents/MacOS/AtlasPane" --qa-dir "$PWD/dist/screenshots/$lang" -AppleLanguages "($lang)"
  for screen in windows windows-search layout launcher launcher-scroll launcher-free-grid launcher-folder launcher-hidden settings settings-denied settings-dark settings-denied-dark switcher-shortcuts settings-shortcuts filters launcher-settings launcher-behavior; do
    test -s "dist/screenshots/$lang/$screen.png"
    sips -g pixelWidth -g pixelHeight "dist/screenshots/$lang/$screen.png"
  done
done
(cd dist/screenshots && shasum -a 256 */*.png > SHA256SUMS)
