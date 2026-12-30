#!/usr/bin/env python3
"""Profile only disposable synthetic copies of the signed packaged executable.
No permission requests, real enumeration, input capture, or launch of user apps.
Explicitly run after package.sh in a hosted macOS GUI job; does NOT dispatch CI.
"""
import csv
import json
import os
import pathlib
import platform
import statistics
import subprocess
import sys
import tempfile
import time

PHASES = ("startup", "visible", "active", "closed", "reopen", "idle", "done")
CASES = ("small-icons", "small-previews", "large-icons", "large-previews")

def check(*args):
    subprocess.run(args, check=True, stdin=subprocess.DEVNULL)

def summary(samples):
    return {phase: {
        "samples": len(rows),
        "cpu_pct_median": statistics.median(row[2] for row in rows),
        "cpu_pct_max_sampled": max(row[2] for row in rows),
        "rss_kib_median": statistics.median(row[3] for row in rows),
        "rss_kib_peak_sampled": max(row[3] for row in rows),
    } for phase in ("cold",)+PHASES if (rows := [row for row in samples if row[1] == phase])}

def profile(binary, case, folder):
    folder.mkdir(parents=True)
    env = dict(os.environ, ATLAS_QA_FIXTURE="1")
    samples = []
    with (folder / "process.log").open("w") as log:
        launch = time.monotonic()
        child = subprocess.Popen([str(binary), "--qa-dir", str(folder),
            "--qa-profile-case", case, "-AppleLanguages", "(en)"],
            env=env, stdout=log, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL)
        try:
            while child.poll() is None:
                elapsed = time.monotonic() - launch
                if elapsed > 75:
                    raise RuntimeError(f"{case}: profile timeout")
                phase = next((p for p in reversed(PHASES) if (folder / (p+".ms")).is_file()), "cold")
                ps = subprocess.run(["/bin/ps", "-p", str(child.pid), "-o", "%cpu=", "-o", "rss="],
                                    text=True, capture_output=True)
                fields = ps.stdout.split()
                if ps.returncode == 0 and len(fields) == 2:
                    samples.append((round(elapsed, 3), phase, float(fields[0]), int(fields[1])))
                time.sleep(0.5)
            if child.returncode != 0:
                raise RuntimeError(f"{case}: fixture exit {child.returncode}")
        finally:
            # Only a child started by this script, in the disposable copied bundle.
            if child.poll() is None:
                child.terminate()
                try:
                    child.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    child.kill()
                    child.wait()
    marks = {phase: float((folder / (phase+".ms")).read_text()) for phase in PHASES}
    if list(marks.values()) != sorted(marks.values()):
        raise RuntimeError(f"{case}: phases out of order")
    if marks["done"]-marks["idle"] < 19000:
        raise RuntimeError(f"{case}: incomplete idle phase")
    stats = summary(samples)
    if stats.get("active", {}).get("samples", 0) < 10 or stats.get("idle", {}).get("samples", 0) < 20:
        raise RuntimeError(f"{case}: insufficient samples")
    with (folder / "samples.csv").open("w", newline="") as file:
        writer = csv.writer(file)
        writer.writerow(["elapsed_since_spawn_s", "phase", "ps_cpu_pct", "rss_kib"])
        writer.writerows(samples)
    result = {"case":case, "elapsed_ms_from_fixture_main":marks,
              "first_selectable_render_ms_from_main":marks["visible"],
              "phase_statistics":stats,
              "rss_kib_peak_sampled_all_phases":max(row[3] for row in samples)}
    (folder/"summary.json").write_text(json.dumps(result, indent=2)+"\n")
    print(json.dumps(result, indent=2), flush=True)

def main():
    if (platform.system(), platform.machine()) != ("Darwin", "arm64") or (
        os.getenv("GITHUB_ACTIONS") != "true" or os.getenv("RUNNER_ENVIRONMENT") != "github-hosted"):
        sys.exit("Requires GitHub-hosted arm64 macOS GUI; never use owner's Mac")
    root = pathlib.Path(__file__).resolve().parent.parent
    original = root / "dist/AtlasPane.app"
    output = root / "dist/synthetic-performance"
    if output.exists():
        sys.exit("Output exists; preserve previous measurements or use a new checkout")
    output.mkdir()
    check("/usr/bin/codesign", "--verify", "--deep", "--strict", str(original))
    with tempfile.TemporaryDirectory(prefix="atlaspane-profile-") as tmp:
        for case in CASES:
            app = pathlib.Path(tmp) / case / "AtlasPane.app"
            app.parent.mkdir()
            check("/usr/bin/ditto", str(original), str(app))
            # Per-variant bundle identity; fixture itself prevents real permissions/storage.
            check("/usr/libexec/PlistBuddy", "-c",
                  f"Set :CFBundleIdentifier com.zel0th.AtlasPane.QAPerformance.{case}",
                  str(app/"Contents/Info.plist"))
            check("/usr/bin/codesign", "--force", "--sign", "-", "--timestamp=none", str(app))
            check("/usr/bin/codesign", "--verify", "--deep", "--strict", str(app))
            profile(app/"Contents/MacOS/AtlasPane", case, output/case)

if __name__ == "__main__":
    main()
