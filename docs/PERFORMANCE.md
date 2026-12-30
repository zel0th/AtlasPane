# Native synthetic performance verification

Use the already-built release package, in an isolated GitHub-hosted Apple Silicon
macOS GUI job, **only** when explicitly scheduled after the native correctness
checks. Do not execute this harness on a user's Mac. No workflow trigger is added.

```bash
bash scripts/package.sh
RUNNER_ENVIRONMENT=github-hosted python3 scripts/synthetic_performance.py
```

The script first verifies the signed packaged app and then copies it into a
temporary directory per variant, changes only the disposable bundle identifier
and signs the copy. The original ZIP/app and its signing remain unchanged.
The copy invokes the packaged executable with the synthetic fixture flag and
a validated profile case. The four separate processes contain 4 or 96 invented
window rows and either icon placeholders or at most 16 synthetic preview images.
There is no Accessibility permission request, workstation enumeration, actual
screen capture, keyboard monitor, workspace observer, opening real apps, or
normal-user settings write in the fixture.

Each process proceeds through startup, visible (first selected fixture row and
synchronous AppKit layout/display), 20 visible exercises at 0.5 s cadence
(query, selection, tabs), close with transient state/cache clear, reopen, close
again and 65 s idle (requires at least 60 s sampled wall span). The Python harness samples its own child PID only, using
`ps` once per 0.5 s, and collects phase markers using monotonic uptime, elapsed
subprocess wall time, CPU percentage samples, cumulative process CPU time from macOS ps, and RSS KiB. A temporary C helper compiled against the host SDK calls proc_pid_rusage(RUSAGE_INFO_V4) only for the disposable child process and reports current physical footprint and lifetime high-water footprint in bytes. No app code invokes this API.
It validates process exit, ordered phase completion, and minimum active samples and at least 60 seconds of actual sampled idle span per variant. It stops only its own child if a timeout occurs. There are no
real thumbnails, real titles, desktop images, or app lists in measurement output; subprocess diagnostics may contain the disposable child process's identifier.

Outputs in `dist/synthetic-performance/<case>/`: raw sample CSV, phase marks,
summary JSON, subprocess log. A missing, failed, or incomplete run does not produce a successful benchmark. The dedicated workflow builds a diagnostic-only binary from its exact successor source; it neither downloads nor replaces the previously verified 0.1.0 release candidate ZIP and uploads measurement artifacts only (including source SHA, environment and diagnostic ZIP hash). Preserve source SHA, OS, architecture, Xcode
and package hash alongside results; repeat each variant on equivalent runners
before asserting a statistically reliable improvement. The first selectable
row timing is from executable main to layout/display, not a physical hotkey
event or a compositor-pixel timestamp. The first `ps` sample might be after
cold initialization; it is not an exact peak measurement. CPU percentages are sampled estimates; per-phase cumulative CPU-time delta divided by measured wall seconds × 100 expresses percentage of one logical core (and may exceed 100%). For idle, less than 60 seconds of CPU-counter coverage is explicitly unavailable, not extrapolated. RSS includes shared pages and is never labeled footprint. SDK helper failure or unavailable counters are explicitly marked unavailable; phase sampled physical peak and lifetime high-water mark are distinct, not interchangeable. Samples immediately after a phase
transition may include preceding activity. A separate slow fixture and
physical native input/capture benchmark are still required.

## Follow-on native permission-aware benchmark (manual in disposable session)

Use a fresh isolated macOS GUI login with dedicated original test apps only:
2 processes × 2 windows and 4 × 24 windows, repeated identical title/bounds,
minimized/hidden cases and one temporarily unresponsive fixture. Give only
the requested Accessibility and screen-recording approvals by normal OS UI
and only in that test session; do not change TCC or request these permissions
in CI. Use real keyboard Option–Tab and close/reopen gestures. Record elapsed
hotkey → shown → selected row → rendered → first/all valid thumbnails,
counts/timeouts/truncation, and current-process CPU/RSS (no title/PID/frame
values nor actual screenshot images in artifacts). Compare 3 warm-ups and 20
timed trials per size and optional preview mode. Target p95 <150 ms small
and <500 ms large in responsive fixture only, subject to baseline. Run with
thumbnail opt-in disabled/enabled, close during a capture, reopen rapidly,
same-identity and reused-ID negatives. Assert the native request/capture
bound and no stale attribution. Idle test is at least 60 s. This is not
provided by the synthetic harness, and it must not be reported as passed
until performed.

## Optional AX batching experiment, not yet implemented

Apple documents positional output from
[AXUIElementCopyMultipleAttributeValues](https://developer.apple.com/documentation/applicationservices/1462051-axuielementcopymultipleattribute):
request role, subrole, title, position, size, minimized and fullscreen
together, with options 0 (not stopOnError), preserving input order and count.
CFNull and AXValue containing an AX error represent missing attributes. Type
check each output independently; reject missing role, preserve existing
missing subrole/title/bools behavior, and attach no thumbnail without valid
geometry. Only use individual-query fallback for genuinely unsupported
batch calls, within the original deadline; never retry unresponsive
clients blindly. Retain all existing owner, launch date, screen permission,
AX-to-CG uniqueness and fresh SC/CG matching guards. Benchmark the individual
and batch versions against identical fixture sets, including invalid values,
deadline and fallback behavior, before reporting any improvement.
