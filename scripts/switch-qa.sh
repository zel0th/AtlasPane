#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "${GITHUB_ACTIONS:-}" = true && "${RUNNER_ENVIRONMENT:-}" = github-hosted && "$(uname -m)" = arm64 ]] || {
  echo 'Switch diagnostic requires disposable hosted Apple Silicon.' >&2; exit 2;
}
[[ -d dist/AtlasPane.app ]] || exit 2
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
swift build -c debug -Xswiftc -DATLAS_SWITCH_QA -Xswiftc -DATLAS_FOCUS_QA
bin="$(swift build -c debug -Xswiftc -DATLAS_SWITCH_QA -Xswiftc -DATLAS_FOCUS_QA --show-bin-path)/AtlasPane"
for name in SwitchDriver FocusTarget; do
  app="$scratch/AtlasPane$name.app"
  ditto dist/AtlasPane.app "$app"
  cp "$bin" "$app/Contents/MacOS/AtlasPane"
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.zel0th.AtlasPane.QA$name" "$app/Contents/Info.plist"
  /usr/bin/codesign --force --sign - --timestamp=none "$app"
done
mkdir -p dist/switch-report/command
ATLAS_QA_FIXTURE=1 ATLAS_SWITCH_QA=1 ATLAS_SWITCH_TARGET="$scratch/AtlasPaneFocusTarget.app/Contents/MacOS/AtlasPane" \
  "$scratch/AtlasPaneSwitchDriver.app/Contents/MacOS/AtlasPane" --qa-dir "$PWD/dist/switch-report"
test -s dist/switch-report/report.json
cat dist/switch-report/report.json
ATLAS_QA_FIXTURE=1 ATLAS_SWITCH_QA=1 ATLAS_SWITCH_COMMAND=1 ATLAS_SWITCH_TARGET="$scratch/AtlasPaneFocusTarget.app/Contents/MacOS/AtlasPane" \
  "$scratch/AtlasPaneSwitchDriver.app/Contents/MacOS/AtlasPane" --qa-dir "$PWD/dist/switch-report/command"
test -s dist/switch-report/command/report.json
cat dist/switch-report/command/report.json
