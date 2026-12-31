#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "${GITHUB_ACTIONS:-}" = true && "${RUNNER_ENVIRONMENT:-}" = github-hosted && "$(uname -m)" = arm64 ]] || {
  echo 'Launcher diagnostic requires disposable hosted Apple Silicon.' >&2; exit 2;
}
[[ -d dist/AtlasPane.app ]] || exit 2
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
xcrun swiftc -O scripts/launcher-ax.swift -o "$scratch/atlas-launcher-ax"
swift build -c debug -Xswiftc -DATLAS_LAUNCHER_QA
bin="$(swift build -c debug -Xswiftc -DATLAS_LAUNCHER_QA --show-bin-path)/AtlasPane"
app="$scratch/AtlasPaneLauncher.app"
ditto dist/AtlasPane.app "$app"
cp "$bin" "$app/Contents/MacOS/AtlasPane"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.zel0th.AtlasPane.QALauncher" "$app/Contents/Info.plist"
/usr/bin/codesign --force --sign - --timestamp=none "$app"
mkdir -p dist/launcher-report
ATLAS_QA_FIXTURE=1 ATLAS_LAUNCHER_QA=1 ATLAS_LAUNCHER_HELPER="$scratch/atlas-launcher-ax" \
 "$app/Contents/MacOS/AtlasPane" --qa-dir "$PWD/dist/launcher-report"
test -s dist/launcher-report/report.json
cat dist/launcher-report/report.json
