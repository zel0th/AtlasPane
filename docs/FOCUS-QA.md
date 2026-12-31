# Disposable same-application focus diagnostic

This diagnostic is deliberately separate from product behavior and has no production-code changes beyond a compile-flag-only entrypoint. It is not a global-hotkey/panel-interaction test. It builds an isolated debug binary with `ATLAS_FOCUS_QA`, two disposable bundles, and runs on a hosted Apple Silicon macOS runner. No AX trust prompts, user data, app/window inventory, global shortcut registration, or permission-setting changes are allowed.

Driver verifies AX trust without prompting. It launches a target fixture containing distinct A/B windows of the same process, confirms A's actual AX focused window identity and fixture foreground PID, then brings the driver to front. The driver invokes the existing WindowEngine.activate on B and checks actual foreground PID and AXFocusedWindow CFEqual to B. If B is confirmed, the driver closes only fixture B, verifies A remains live/focused, returns itself to front and invokes the stale B entry. It reports whether the engine claimed success while A was focused, as distinct from inability to verify the result. Every setup and observation is bounded. The target has a fallback exit watchdog; no owner windows/processes are used.

Run `bash scripts/focus-qa.sh` after the normal package step; the exact candidate must be compiled first. Inspect `dist/focus-report/report.json`; a process exit of 0 only means a report was written, not pass. `pass_target_focus_and_stale_refusal` is the only full pass result. `inconclusive_*` is not proof of correct behavior. `reproduced_*` requires exact fixture evidence in the report. The initial focused-window identity and foreground process must both be true. Never grant permissions automatically or weaken the checks to get a pass.

Even a pass here does not verify the actual switcher UI, keyboard release or performance. These require additional exact disposable fixture interaction and measurements.

## Regression recorded on macOS 27 arm64

The exact 8fb23cd7 hosted run 52797518177 confirmed the distinct live window B was focused, then closed B while A remained live. The second activation returned true and focused A instead (`reproduced_stale_window_false_success`). The candidate now verifies that the exact AX window is still present in the current process's live window list before any foreground action, rechecks after unminimizing or unhiding, and requires a window-specific operation as well as application activation. Repeat the same disposable fixture after rebuilding; only `pass_target_focus_and_stale_refusal` validates this specific regression. Other real UI paths, hidden/minimized applications, and screen compositing still require independent coverage.

## Global switcher diagnostic

The optional hosted-only switch probe compiles the production controller with
a fixture-only entry point. It uses two real AX-identified disposable target
windows, registers only the two switcher Carbon shortcuts, confirms A is
foreground, checks the posted modifier positive control, opens the actual
switcher panel with global Option-Tab, verifies the panel is key and B is
selected before releasing Option, then checks the actual focused AX identity
is B. Its model does not enumerate other windows or capture the desktop; the
fixture supplies the two entries explicitly. No permission request or system
settings modification. A missing input preflight/registration/positive
control is inconclusive, never proof. A pass only verifies one forward switch
with the two-entry synthetic catalog; it does not establish arbitrary
multirow navigation or async enumeration in the live panel. The separate
engine and buffered-step tests cover those components, not their end-to-end
combination.

## Direct native placement and saved-layout gate

After successful exact focus of disposable B, the same fixture separately
reports `layoutOutcome`. Preconditions require two distinct live fixture
windows inside one work area, foreground B, settable frame and enough room.
It validates actual AX readbacks against independently computed half-screen
rectangles (two-point rounding tolerance), left then right, restore of the
original frame, and consumption of the undo entry. It saves that original
window's layout, moves B again, requires ambiguous duplicate identity to be
skipped, then applies the saved layout and checks the original actual frame.
Fixture A must remain unchanged after every operation. This does not exercise
menu clicks, edge-drag gestures, multiple displays, or real user applications.
The previously independent stale-focus gate retains its own outcome; only
`pass_left_right_restore_save_apply_exact_B` confirms this layout probe.
No production behavior change, actual owner data, permission changes, or
additional periodic background work.
