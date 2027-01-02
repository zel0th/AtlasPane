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
mkdir -p dist/switch-report/command dist/switch-report/search
ATLAS_QA_FIXTURE=1 ATLAS_SWITCH_QA=1 ATLAS_SWITCH_TARGET="$scratch/AtlasPaneFocusTarget.app/Contents/MacOS/AtlasPane" \
  "$scratch/AtlasPaneSwitchDriver.app/Contents/MacOS/AtlasPane" --qa-dir "$PWD/dist/switch-report"
test -s dist/switch-report/report.json
cat dist/switch-report/report.json
ATLAS_QA_FIXTURE=1 ATLAS_SWITCH_QA=1 ATLAS_SWITCH_COMMAND=1 ATLAS_SWITCH_TARGET="$scratch/AtlasPaneFocusTarget.app/Contents/MacOS/AtlasPane" \
  "$scratch/AtlasPaneSwitchDriver.app/Contents/MacOS/AtlasPane" --qa-dir "$PWD/dist/switch-report/command"
test -s dist/switch-report/command/report.json
cat dist/switch-report/command/report.json
ATLAS_QA_FIXTURE=1 ATLAS_SWITCH_QA=1 ATLAS_SWITCH_SEARCH=1 ATLAS_SWITCH_TARGET="$scratch/AtlasPaneFocusTarget.app/Contents/MacOS/AtlasPane" \
  "$scratch/AtlasPaneSwitchDriver.app/Contents/MacOS/AtlasPane" --qa-dir "$PWD/dist/switch-report/search"
test -s dist/switch-report/search/report.json
cat dist/switch-report/search/report.json

# Acceptance: a failed/missing report must fail CI. A genuinely denied
# Screen Recording preflight is separate from failure with granted access.
python3 - <<'PY'
import json,math,pathlib
root=pathlib.Path("dist/switch-report")
option=json.loads((root/"report.json").read_text())
command=json.loads((root/"command/report.json").read_text())
search=json.loads((root/"search/report.json").read_text())
assert search.get("mode")=="search" and search.get("outcome")=="pass_spatial_search_release_enter_exact_B",search
assert search.get("launchServicesTarget") is True and search.get("targetLaunchDateVerified") is True,search
assert search.get("exactBFrontAfterEnter") is True and search.get("releaseCommits")==0,search
assert search.get("searchGridRows")==7 and 2<=search.get("searchGridColumns",0)<7,search
assert len(search.get("spatialTrace",[]))==4,search
assert all(search.get(k) is True for k in ("spatialArrowDelivery","heldSearchTypedAndSelectedB","searchReleaseNoCommit","escapeClearedQueryKeptPanel","escapeLeftSearchKeptPanel","plainSearchTypedAgain","committedB")),search
for mode,report in (("option",option),("command",command)):
    assert report.get("mode")==mode, report
    assert report.get("launchServicesTarget") is True and report.get("targetLaunchDateVerified") is True, report
    assert report.get("outcome")=="pass_global_open_panel_release_exact_B", report
    assert report.get("exactBFrontAfterRelease") is True and report.get("releaseCommits")==1, report
    metrics=report.get("modeResources",{})
    assert metrics.get("samples",0)>=2 and metrics.get("elapsed_s",0)>0,(mode,metrics)
    assert math.isfinite(metrics["cpu_seconds"]) and metrics["cpu_seconds"]>=0,(mode,metrics)
    assert metrics["footprint_sampled_peak_bytes"]>=max(metrics["footprint_start_bytes"],metrics["footprint_end_bytes"])>0,(mode,metrics)
    assert metrics["lifetime_physical_peak_bytes"]>0,(mode,metrics)
assert option.get("thumbnailResizeGrewAndKeptB") is True, option
assert option.get("thumbnailResizeRestoredAndKeptB") is True, option
assert option.get("thumbnailSizeBefore")==100 and option.get("thumbnailSizeAfter")==110, option
if option.get("thumbnailScreenPreflight") is False:
    assert option.get("thumbnailOutcome")=="inconclusive_permission_not_granted", option
    print("SCK acceptance inconclusive: Screen Recording not authorized")
else:
    assert option.get("thumbnailScreenPreflight") is True, option
    assert option.get("thumbnailExactCaptureIDs") is True, option
    diagnostic=option.get("thumbnailDiagnostics", {})
    assert diagnostic.get("inputEntries")==2 and diagnostic.get("eligibleTargets")==2 and diagnostic.get("targets")==2, option
    assert diagnostic.get("missingLaunchDate",0)==0, option
    assert option.get("thumbnailOutcome")=="pass_exact_owned_B_blue_content", option
    fallback=option.get("thumbnailFallbackEvidence",{})
    assert all(fallback.get(k) is True for k in ("exactCachedWindow","differentAXRejected","expiredRejected","bounded")),fallback
    print("SCK acceptance passed: exact B blue-window thumbnail")
PY
