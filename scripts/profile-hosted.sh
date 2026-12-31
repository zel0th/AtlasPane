#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "${GITHUB_ACTIONS:-}" = true && "${RUNNER_ENVIRONMENT:-}" = github-hosted && "$(uname -m)" = arm64 ]] || exit 2
[[ -d dist/AtlasPane.app ]] || exit 2
scratch="$(mktemp -d)"
pid=""
bin=""
real_bin=""
cleanup() {
  if [[ -n "$pid" && -n "$bin" ]]; then
    actual="$(ps -p "$pid" -o comm= 2>/dev/null || true)"
    if [[ "$actual" == "$bin" || ( -n "$real_bin" && "$actual" == "$real_bin" ) ]]; then
      kill -TERM "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
    fi
  fi
  rm -rf "$scratch"
}
trap cleanup EXIT
app="$scratch/AtlasPaneIdleQA.app"
ditto dist/AtlasPane.app "$app"
/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier com.zel0th.AtlasPane.QAIdle' "$app/Contents/Info.plist"
/usr/bin/codesign --force --sign - --timestamp=none "$app"
/usr/bin/clang -std=c11 -O2 -Wall -Wextra scripts/idle-rusage.c -framework CoreFoundation -framework CoreGraphics -o "$scratch/idle-rusage"
mkdir -p dist/idle-profile
bin="$app/Contents/MacOS/AtlasPane"
real_bin="$(cd "$(dirname "$bin")" && pwd -P)/AtlasPane"
# Real packaged application, isolated bundle and volatile launch arguments;
# no owner settings, prompts, capture or drag listeners. Hotkeys on as usual.
"$bin" -didShowFirstRun YES -keys YES -drag NO -capture NO -launcherF4 NO >"$scratch/launch.log" 2>&1 &
pid=$!
sleep 10
if ! kill -0 "$pid" 2>/dev/null; then
  printf '{"outcome":"inconclusive_launch"}\n' > dist/idle-profile/report.json
  exit 2
fi
"$scratch/idle-rusage" "$pid" "$real_bin" > dist/idle-profile/report.json
cat dist/idle-profile/report.json
sw_vers > dist/idle-profile/os.txt
uname -m >> dist/idle-profile/os.txt
