#!/bin/bash
# Hosted-only, unique temporary signed fixture. No owner files, global input,
# or system setting changes. All mode measurements belong to its one process.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "${GITHUB_ACTIONS:-}" = true && "${RUNNER_ENVIRONMENT:-}" = github-hosted && "$(uname -m)" = arm64 ]] || exit 2
[[ -d dist/AtlasPane.app ]] || exit 2
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
swift build -c release -Xswiftc -DATLAS_MODE_QA
bin="$(swift build -c release -Xswiftc -DATLAS_MODE_QA --show-bin-path)/AtlasPane"
app="$scratch/AtlasPaneMode.app"
ditto dist/AtlasPane.app "$app"
cp "$bin" "$app/Contents/MacOS/AtlasPane"
/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier com.zel0th.AtlasPane.QAMode' "$app/Contents/Info.plist"
/usr/bin/codesign --force --sign - --timestamp=none "$app"
# The 128 inert synthetic app directories deliberately use distinct cache
# keys, even though their source icon art is shared. Never launch any of them.
python3 - "$scratch" <<'PY'
import pathlib,plistlib,sys
root=pathlib.Path(sys.argv[1])
source=root/"AtlasPaneMode.app/Contents/Resources/AppIcon.icns"
assert source.is_file()
for i in range(128):
    contents=root/"ModeApps"/f"Fixture{i:03d}.app"/"Contents"
    resources=contents/"Resources"
    resources.mkdir(parents=True)
    (resources/"AppIcon.icns").symlink_to(source)
    (contents/"Info.plist").write_bytes(plistlib.dumps({
        "CFBundleIdentifier":f"demo.atlas.mode.{i:03d}",
        "CFBundleName":f"QA fixture {i:03d}",
        "CFBundlePackageType":"APPL","CFBundleIconFile":"AppIcon",
        "CFBundleVersion":"1","CFBundleShortVersionString":"1.0",
    }))
PY
mkdir -p dist/mode-profile
ATLAS_QA_FIXTURE=1 ATLAS_MODE_QA=1 "$app/Contents/MacOS/AtlasPane" --qa-dir "$PWD/dist/mode-profile"
test -s dist/mode-profile/report.json
python3 - <<'PY'
import json, math, pathlib
r=json.loads(pathlib.Path("dist/mode-profile/report.json").read_text())
assert r["outcome"]=="measured_all_modes",r
names={"idle_before","switcher_thumbnails","switcher_icons","switcher_titles","layout_panel","snap_settings",
       "launcher_wallpaper","launcher_glass","launcher_sort_search","launcher_folder_scroll","launcher_hidden",
       "launcher_windowed_free","settings_sections","close_cycle_1","close_cycle_2","close_cycle_3","idle_retained_after",
       "close_release_cycle_1","close_release_cycle_2","close_release_cycle_3","idle_after"}
assert set(r["modes"])==names,r["modes"].keys()
assert r["distinctSyntheticBundlePaths"]>10
assert r["iconCacheMisses"]>0 and r["iconCacheHits"]>0
assert r["launcherIconCompleted"]>10
for name,m in r["modes"].items():
    assert m["samples"]>=9 and m["elapsed_s"]>0,name
    for key in ("cpu_seconds","cpu_percent_one_core","elapsed_s"):
        assert math.isfinite(m[key]) and m[key]>=0,(name,key,m)
    for key in ("footprint_start_bytes","footprint_end_bytes","footprint_sampled_peak_bytes","rss_sampled_peak_bytes","lifetime_physical_peak_bytes"):
        assert isinstance(m[key],int) and m[key]>0,(name,key,m)
    assert m["footprint_sampled_peak_bytes"]>=max(m["footprint_start_bytes"],m["footprint_end_bytes"]),name
    assert m["lifetime_physical_peak_bytes"]>=m["footprint_sampled_peak_bytes"],name
    c=m["checks"]
    assert c["steps"]==8
    for k in ("open_call_ms","open_until_ready_ms"):
        assert math.isfinite(c[k]) and c[k]>=0,(name,k,c)
    assert c["open_until_ready_ms"]>=c["open_call_ms"],name
    if name.startswith("close_") or name in {"launcher_wallpaper","launcher_glass","launcher_sort_search","launcher_folder_scroll","launcher_hidden"}:
        assert c["fullscreen_scope_verified"] is True,name
    if name.startswith(("idle_","close_")):
        assert not c["visible_panel_at_end"] and c["content_released"],name
        assert c["launcher_pending_after_close"]==0,name
    else:
        assert c["visible_panel_at_start"] and c["visible_panel_at_end"],name
    if name.startswith("close_cycle_"):
        assert c["controller_released_panel"] is False,name
    if name.startswith("close_release_cycle_") or name=="idle_after":
        assert c["controller_released_panel"] is True,name
    if name in {"launcher_wallpaper","launcher_glass","launcher_folder_scroll"}:
        assert c["scroll_clip_moved"] is True,name
assert r["modes"]["switcher_thumbnails"]["checks"]["fixture_thumbnail_count"]>0
assert r["modes"]["launcher_hidden"]["checks"]["hidden_only"]
print("Native mode resource evidence and controller release/retention checks passed")
PY
sw_vers > dist/mode-profile/os.txt
uname -m >> dist/mode-profile/os.txt
