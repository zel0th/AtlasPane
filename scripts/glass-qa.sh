#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "${GITHUB_ACTIONS:-}" = true && "${RUNNER_ENVIRONMENT:-}" = github-hosted && "$(uname -m)" = arm64 ]] || {
  echo 'Glass diagnostic requires a disposable hosted Apple Silicon runner.' >&2; exit 2;
}
[[ -d dist/AtlasPane.app ]] || { echo 'Build the normal package first.' >&2; exit 2; }
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
mkdir -p dist/glass-report
# Check existing capture trust without prompting before a diagnostic build.
cat >"$scratch/preflight.swift" <<'SWIFT'
import AppKit
import CoreGraphics
if !CGPreflightScreenCaptureAccess(){exit(1)}
if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency{exit(2)}
SWIFT
set +e
swift "$scratch/preflight.swift"
preflight=$?
set -e
if [[ "$preflight" != 0 ]]; then
  printf '{"outcome":"inconclusive_preflight","preflightExit":%s}\n' "$preflight" >dist/glass-report/report.json
  cat dist/glass-report/report.json
  exit 0
fi
swift build -c debug -Xswiftc -DATLAS_GLASS_QA
bin="$(swift build -c debug -Xswiftc -DATLAS_GLASS_QA --show-bin-path)/AtlasPane"
app="$scratch/AtlasPaneGlassFixture.app"
ditto dist/AtlasPane.app "$app"
cp "$bin" "$app/Contents/MacOS/AtlasPane"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.zel0th.AtlasPane.QAGlass" "$app/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$app"
ATLAS_QA_FIXTURE=1 ATLAS_GLASS_QA=1 python3 - "$app/Contents/MacOS/AtlasPane" "$PWD/dist/glass-report" <<'PY'
import os,pathlib,subprocess,sys,json
report=pathlib.Path(sys.argv[2])/"report.json"
try:
    p=subprocess.run([sys.argv[1],"--qa-dir",sys.argv[2]],timeout=60,check=False,env=os.environ)
    if not report.exists():
        report.write_text(json.dumps({"outcome":"inconclusive_fixture_exit","exit":p.returncode}))
except subprocess.TimeoutExpired:
    if not report.exists():report.write_text(json.dumps({"outcome":"inconclusive_watchdog"}))
PY
test -s dist/glass-report/report.json
cat dist/glass-report/report.json
