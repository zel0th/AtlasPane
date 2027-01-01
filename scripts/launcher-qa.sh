#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "${GITHUB_ACTIONS:-}" = true && "${RUNNER_ENVIRONMENT:-}" = github-hosted && "$(uname -m)" = arm64 ]] || {
  echo 'Launcher diagnostic requires disposable hosted Apple Silicon.' >&2; exit 2;
}
[[ -d dist/AtlasPane.app ]] || exit 2
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
swift build -c debug -Xswiftc -DATLAS_LAUNCHER_QA
bin="$(swift build -c debug -Xswiftc -DATLAS_LAUNCHER_QA --show-bin-path)/AtlasPane"
app="$scratch/AtlasPaneLauncher.app"
ditto dist/AtlasPane.app "$app"
cp "$bin" "$app/Contents/MacOS/AtlasPane"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.zel0th.AtlasPane.QALauncher" "$app/Contents/Info.plist"
/usr/bin/codesign --force --sign - --timestamp=none "$app"
mkdir -p dist/launcher-report
# The sole HID route is compiled into and enabled for this temporary signed
# fixture, after the hosted/arm64 check above. Never supplied to release builds.
ATLAS_QA_FIXTURE=1 ATLAS_LAUNCHER_QA=1 ATLAS_LAUNCHER_HID_QA=1 ATLAS_LAUNCHER_FIXTURE_PATH="$app" \
 "$app/Contents/MacOS/AtlasPane" --qa-dir "$PWD/dist/launcher-report"
test -s dist/launcher-report/report.json
cat dist/launcher-report/report.json

mkdir -p dist/launcher-report/perf
ATLAS_QA_FIXTURE=1 ATLAS_LAUNCHER_PERF_QA=1 "$app/Contents/MacOS/AtlasPane" --qa-dir "$PWD/dist/launcher-report/perf"
test -s dist/launcher-report/perf/report.json
cat dist/launcher-report/perf/report.json

# Acceptance: geometry and lifecycle are mandatory; physical scroll-wheel
# delivery and compositor detection are separately reported limitations.
python3 - <<'PY'
import json,pathlib
root=pathlib.Path("dist/launcher-report")
launcher=json.loads((root/"report.json").read_text())
perf=json.loads((root/"perf/report.json").read_text())
assert launcher.get("hostedHIDPermitted") is True, launcher
assert launcher.get("menuBarLifecycleOutcome")=="pass_owned_panel_geometry_and_dismissal_paths", launcher
settings=launcher.get("settingsF4",{})
assert settings.get("outcome")=="pass_persistent_preferences_and_owned_standard_F4", settings
assert settings.get("route") in ("consuming_standard_F4","Carbon_standard_F4"), settings
for key in ("focusLossPreservesWindow","reopenPreservesFrame","matchesOnlyStandardF4",
            "opensOnce","parkedPreferencesVisible","secondF4RestoresPreferences","explicitCloseReleasesSettings"):
    assert settings.get(key) is True,(key,settings)
for key in ("menuBarReleasedControllerOnEscape","menuBarReleasedControllerOnActivation","menuBarReleasedControllerOnHide"):
    assert launcher.get(key) is True,(key,launcher)
assert launcher.get("menuBarRetainedOnStaleResign") is True and launcher.get("menuBarRestoredOnOwnAppHide") is True, launcher
assert launcher.get("menuBarAppInactiveAfterOwnHide") is True, launcher
assert launcher.get("menuBarScopedAboveMenuLevel") is True and launcher.get("presentationOptionsUnchanged") is True, launcher
assert launcher.get("menuBarStackingOutcome")!="fail_menu_layer_order", launcher
assert launcher.get("pagedFolderOutcome")=="pass_folder_page_and_reset", launcher
assert launcher.get("hiddenOutcome")=="pass_hidden_only_restore_back_escape", launcher
assert launcher.get("hiddenOnlyFullscreen") is True and launcher.get("hiddenRestoreAndReturnToWindow") is True and launcher.get("hiddenEscapeReturnedToLauncher") is True, launcher
assert launcher.get("nativeDragOutcome")=="pass_pointer_create_join_and_edge_reorder", launcher
assert launcher.get("nativeFolderCreationAndAutoCustom") is True and launcher.get("nativeFolderJoin") is True and launcher.get("nativeEdgeReorderVerified") is True, launcher
assert launcher.get("sortModeReturnsCustomOrder") is True and launcher.get("folderPlacementRoundTrip") is True and launcher.get("zeroUsageAlphabeticalTie") is True, launcher
assert launcher.get("nativeSparseModeOutcome")=="pass_automatic_folders_first_drag_preserved_mixed_gaps", launcher
assert launcher.get("nativeSparseCrossModeReorder") is True, launcher
assert launcher.get("nativeFolderAutomaticName") in ("Office","Офис"), launcher
assert launcher.get("nativeFolderRenameFieldInput") is True and launcher.get("nativeFolderRenamePreservedSparse") is True, launcher
assert launcher.get("nativeFolderExtractPreservedSparse") is True, launcher
for key in ("nativeOpenForRename","nativeRenameBegin","nativeRenameField","nativeRenameSave","nativeExtractedAppVisible"):
    assert launcher.get(key,{}).get("deliveredOwnedPanel") is True, (key,launcher)
e=launcher.get("nativeExtractFolderMember",{})
assert e.get("action")=="hosted_owned_hid_pointer_drag" and e.get("ownedKeyPanel") is True and e.get("sourceAndTargetPanelTopmost") is True, e
assert e.get("initialPathOwned") is True and e.get("cursorVerified") is True and e.get("driveOutcome")=="posted_owned_hid_sequence" and e.get("cleanup")=="none", e
assert [e.get("postedMove"),e.get("postedDown"),e.get("postedDrag"),e.get("postedUp")]==[1,1,16,1], e
assert e.get("observedButtonReleased") is True and e.get("ownedPanelRetained") is True and e.get("deliveredOwnedPanel") is True, e
assert e.get("localDown",0)>0 and (e.get("localDrag",0)>0 or e.get("taggedWitnessComplete") is True) and (e.get("localUp",0)>0 or e.get("taggedWitnessComplete") is True), e
if e.get("taggedWitnessComplete") is True:
    assert all(e.get(k,0)>0 for k in ("taggedSessionDown","taggedSessionDrag","taggedSessionUp")), e
drop=e.get("localPointerDrop",{})
assert drop.get("accepted") is True and drop.get("insideRootExit") is True and drop.get("insideViewport") is False, drop
assert drop.get("gestureSource")==drop.get("source") and "launcher.item."+drop.get("source","")==e.get("source"), drop
assert drop.get("target")=="folder.move-out" and e.get("target")=="launcher.folder.move-out", e
for key in ("nativeCreateFolder","nativeJoinFolder","nativeEdgeReorder","nativeSparseDenseReorder"):
    e=launcher.get(key,{})
    assert e.get("action")=="hosted_owned_hid_pointer_drag", (key,e)
    assert e.get("ownedKeyPanel") is True and e.get("sourceAndTargetPanelTopmost") is True, (key,e)
    assert e.get("initialPathOwned") is True and e.get("cursorVerified") is True, (key,e)
    assert e.get("driveOutcome")=="posted_owned_hid_sequence" and e.get("cleanup")=="none", (key,e)
    assert [e.get("postedMove"),e.get("postedDown"),e.get("postedDrag"),e.get("postedUp")]==[1,1,16,1], (key,e)
    assert e.get("observedButtonReleased") is True and e.get("ownedPanelRetained") is True, (key,e)
    assert e.get("localDown",0)>0 and (e.get("localDrag",0)>0 or e.get("taggedWitnessComplete") is True), (key,e)
    assert e.get("localUp",0)>0 or e.get("taggedWitnessComplete") is True, (key,e)
    if e.get("taggedWitnessComplete") is True:
        assert all(e.get(k,0)>0 for k in ("taggedSessionDown","taggedSessionDrag","taggedSessionUp")), (key,e)
    assert e.get("deliveredOwnedPanel") is True, (key,e)
    drop=e.get("localPointerDrop",{})
    assert drop.get("accepted") is True and drop.get("insideViewport") is True, (key,drop)
    assert drop.get("gestureSource")==drop.get("source"), (key,drop)
    assert "launcher.item."+drop.get("source","")==e.get("source") and "launcher.item."+drop.get("target","")==e.get("target"), (key,drop)
assert not launcher.get("outcome","fail_missing").startswith("fail_"), launcher
assert perf.get("deterministicOutcome")=="pass_anchor_and_preblur", perf
assert perf.get("iconCachePointerReused") is True and perf.get("iconConcrete256Pixels") is True, perf
assert perf.get("programmaticScrollOutcome")=="native_clip_moved_not_wheel", perf
print("Launcher scoped presentation, lifecycle, folder/page, anchor, preblur, icon and native clip acceptance passed")
PY
