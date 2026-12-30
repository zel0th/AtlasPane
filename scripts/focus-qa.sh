#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "${GITHUB_ACTIONS:-}" = true && "${RUNNER_ENVIRONMENT:-}" = github-hosted && "$(uname -m)" = arm64 ]] || {
  echo 'Focus diagnostic requires a disposable hosted Apple Silicon runner.' >&2; exit 2;
}
[[ -d dist/AtlasPane.app ]] || { echo 'Build the normal package first.' >&2; exit 2; }
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
swift build -c debug -Xswiftc -DATLAS_FOCUS_QA
bin="$(swift build -c debug -Xswiftc -DATLAS_FOCUS_QA --show-bin-path)/AtlasPane"
for name in Driver Target; do
  app="$scratch/AtlasPaneFocus$name.app"
  ditto dist/AtlasPane.app "$app"
  cp "$bin" "$app/Contents/MacOS/AtlasPane"
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.zel0th.AtlasPane.QAFocus$name" "$app/Contents/Info.plist"
  codesign --force --sign - --timestamp=none "$app"
done
mkdir -p dist/focus-report
ATLAS_FOCUS_QA=1 "$scratch/AtlasPaneFocusDriver.app/Contents/MacOS/AtlasPane" \
  --qa-focus-executable "$scratch/AtlasPaneFocusTarget.app/Contents/MacOS/AtlasPane" \
  --qa-focus-output "$PWD/dist/focus-report/report.json"
test -s dist/focus-report/report.json
cat dist/focus-report/report.json
