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

python3 - <<'PY'
import json,math,pathlib
r=json.loads(pathlib.Path("dist/focus-report/report.json").read_text())
if r.get("layoutOutcome")=="pass_left_right_restore_save_apply_exact_B":
    assert r.get("centeredResizeOutcome")=="pass_shrink_enlarge_restore_exact_B",r
    for name in ("centeredShrink","centeredEnlarge","centeredRestore"):
        e=r.get(name,{})
        assert e.get("accepted") and e.get("frameMatches") and e.get("otherWindowUnchanged"),e
    m=r.get("layoutModeResources",{})
    assert m.get("samples",0)>2 and m.get("elapsed_s",0)>0,m
    assert math.isfinite(m["cpu_seconds"]) and m["cpu_seconds"]>=0,m
    assert m["footprint_sampled_peak_bytes"]>=max(m["footprint_start_bytes"],m["footprint_end_bytes"])>0,m
    assert m["lifetime_physical_peak_bytes"]>0,m
else:
    print("Layout resource measurement did not reach the exact positive-control operations:",r.get("layoutOutcome"))
PY
