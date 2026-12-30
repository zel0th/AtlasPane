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

# SDK-defined ABI and units, not hard-coded offsets or private entitlements.
# Built only in a temporary directory; never included in the application.
FOOTPRINT_HELPER = r"""
#include <libproc.h>
#include <sys/resource.h>
#include <stdint.h>
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
int main(int argc, char **argv) {
    if (argc != 2) return 2;
    char *end;
    long pid = strtol(argv[1], &end, 10);
    if (pid <= 0 || *end != '\0' || pid > INT32_MAX) return 2;
    struct rusage_info_v4 usage = {0};
    if (proc_pid_rusage((int)pid, RUSAGE_INFO_V4, (rusage_info_t *)&usage) != 0) return 1;
    printf("%" PRIu64 " %" PRIu64 "\n", usage.ri_phys_footprint, usage.ri_lifetime_max_phys_footprint);
    return 0;
}
"""

def build_footprint_helper(folder):
    source, binary = folder/"footprint.c", folder/"footprint"
    source.write_text(FOOTPRINT_HELPER)
    try:
        check("/usr/bin/xcrun", "clang", "-std=gnu11", "-Wall", "-Wextra", str(source), "-o", str(binary))
        return binary
    except (OSError, subprocess.CalledProcessError) as error:
        print(f"Physical footprint unavailable: helper not supported ({error})", file=sys.stderr)
        return None

def footprints(helper, pid):
    if helper is None:
        return None, None
    try:
        result = subprocess.run([str(helper), str(pid)], text=True, capture_output=True, timeout=2)
        if result.returncode == 0:
            current, peak = map(int, result.stdout.split())
            return (current if current > 0 else None, peak if peak > 0 else None)
    except (ValueError, OSError, subprocess.TimeoutExpired):
        pass
    return None, None

def ps_time_seconds(value):
    # Darwin ps time is cumulative CPU user+system, printed as MM:SS.cc
    # or [days-]HH:MM:SS.cc. This avoids assuming Mach ticks are nanoseconds.
    try:
        days = 0
        if "-" in value:
            prefix, value = value.split("-", 1)
            days = int(prefix)
        parts = value.split(":")
        if len(parts) not in (2, 3):
            return None
        total = sum(float(part)*(60**i) for i, part in enumerate(reversed(parts)))
        return days*86400 + total if days >= 0 and total >= 0 else None
    except ValueError:
        return None

def phase_stats(rows):
    wall = rows[-1][0]-rows[0][0]
    cpu = [row for row in rows if row[4] is not None]
    current = [row[5] for row in rows if row[5] is not None]
    cpu_wall = cpu[-1][0]-cpu[0][0] if len(cpu)>1 else 0
    cpu_delta = cpu[-1][4]-cpu[0][4] if len(cpu)>1 else None
    valid_cpu = cpu_wall>0 and cpu_delta is not None and cpu_delta>=0
    if rows[0][1] == "idle" and cpu_wall < 60:
        valid_cpu = False
    return {
        "samples": len(rows),
        "wall_seconds_measured": wall,
        "ps_cpu_pct_median": statistics.median(row[2] for row in rows),
        "ps_cpu_pct_max_sampled": max(row[2] for row in rows),
        "cpu_delta_status": "measured" if valid_cpu else "unavailable",
        "cpu_delta_wall_seconds": cpu_wall if valid_cpu else None,
        "cpu_time_seconds_delta": cpu_delta if valid_cpu else None,
        "one_core_cpu_pct": 100*cpu_delta/cpu_wall if valid_cpu else None,
        "rss_kib_median": statistics.median(row[3] for row in rows),
        "rss_kib_peak_sampled": max(row[3] for row in rows),
        "phys_footprint_status": "measured" if current else "unavailable",
        "phys_footprint_samples": len(current),
        "phys_footprint_bytes_median": statistics.median(current) if current else None,
        "phys_footprint_bytes_peak_sampled": max(current) if current else None,
    }

def summary(samples):
    return {phase: phase_stats(rows) for phase in ("cold",)+PHASES
            if (rows := [row for row in samples if row[1] == phase])}

def profile(binary, case, folder, helper):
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
                if elapsed > 120:
                    raise RuntimeError(f"{case}: profile timeout")
                phase = next((p for p in reversed(PHASES) if (folder / (p+".ms")).is_file()), "cold")
                ps = subprocess.run(["/bin/ps", "-p", str(child.pid), "-o", "%cpu=", "-o", "rss=", "-o", "time="],
                                    text=True, capture_output=True)
                fields = ps.stdout.split()
                if ps.returncode == 0 and len(fields) >= 2:
                    cumulative = ps_time_seconds(fields[2]) if len(fields) == 3 else None
                    current, lifetime = footprints(helper, child.pid) if child.poll() is None else (None, None)
                    samples.append((round(elapsed, 3), phase, float(fields[0]), int(fields[1]),
                                    cumulative, current, lifetime))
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
    if marks["done"]-marks["idle"] < 60000:
        raise RuntimeError(f"{case}: incomplete idle phase")
    stats = summary(samples)
    if stats.get("active", {}).get("samples", 0) < 10 or stats.get("idle", {}).get("wall_seconds_measured", 0) < 60:
        raise RuntimeError(f"{case}: insufficient samples")
    with (folder / "samples.csv").open("w", newline="") as file:
        writer = csv.writer(file)
        writer.writerow(["elapsed_since_spawn_s", "phase", "ps_cpu_pct", "rss_kib",
                         "ps_cumulative_cpu_seconds", "phys_footprint_bytes", "lifetime_peak_phys_footprint_bytes"])
        writer.writerows(samples)
    lifetime = [row[6] for row in samples if row[6] is not None]
    result = {"case":case, "elapsed_ms_from_fixture_main":marks,
              "lifetime_peak_phys_footprint_status":"measured" if lifetime else "unavailable",
              "lifetime_peak_phys_footprint_bytes":max(lifetime) if lifetime else None,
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
        helper = build_footprint_helper(pathlib.Path(tmp))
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
            profile(app/"Contents/MacOS/AtlasPane", case, output/case, helper)

if __name__ == "__main__":
    main()
