# Interface redesign — staged development

The app remains one native Swift/AppKit/SwiftUI executable. The design has three separate entry points, not a single management dashboard. No proprietary assets, user screenshots, account data, private APIs, or security bypasses are included.

## First staged implementation (unverified)
- Borderless floating switcher with window title above preview, keyboard/mouse selection, adaptive compact panel, icons and title modes. Existing capture consent and bounded request queue remain.
- Separate application launcher defaults to the usable display area, preserving system Dock and menu bar behavior. 7 by 5 configurable grid, folder composites, search, folder navigation, hidden-app search, scrolling/paging, hide names, context actions and drag reordering/assignment. Window mode available.
- System status-item quick placement submenu uses the existing guarded window engine. Layout editor and existing settings remain available.
- Real synthetic screenshot harness now renders the separate surfaces, with fake folder groupings and no screen recording or workspace data. Pure grid, grouping and page-count tests added.

## Remaining implementation / test gates
- Verify native compilation, genuine screenshots in both languages and light/dark, keyboard release and multirow selection with real disposable windows, actual activation target, no panel-focus leaks, low CPU/memory, screenshot content/geometry. Make the switcher use its own searchable mode and configurable sizes, filters, sorting/grouping, screen selection and shortcut recorder. Verify permission-off behavior.
- Finish unified native settings sidebar, fuller placement menu with shortcut labels, real Snap preview/custom zones/panel and settings for gaps, maximize, display, layout and adjacent adjustments. Implement safe public-API behaviors for stash/pin/throw/stacked where feasible; do not pretend unsupported operations work.
- Finish launcher source folders, width/screen preferences, free arrangement, wallpaper/glass and blur, Dock visibility choices without rewriting system preferences, safe hotkeys/hot corners, page resume, validated organizer export/import, safe legacy layout import where public support exists. Verify actual blank-area dismissal and gesture feasibility. No use of private APIs or changing global user settings.
- Cap cached icons at a measured cost; verify high-resolution Retina rendering and test launcher with hundreds of synthetic apps. Avoid background polling and repeated scans.
- Do not release until exact candidate native tests, disposable interactive checks and review pass. Feature parity is not claimed.

## Second staged candidate (unverified)
- One native preferences window, section navigation for all three modules; layouts and custom window positions are inside it. The status menu contains direct quick placement commands, save-current-layout (opens the layout settings), settings and quit. Switching and launching use registered hotkeys, without extra menu entries.
- Launcher per-view grid width, cursor/main screen selection, optional system F4 registration with registration conflict reporting, system wallpaper downsampled once on open (maximum 2560 pixels; falls back to native glass), blur, additional user-selected application source folders (bounded), hidden-app list, JSON layout export/import with backup and validation.
- Fixture wallpaper is generated abstract geometry/colors only; no real user wallpaper/screenshots. Import validation regression added.
- The earlier remaining-gates list stays active, except completed staged features listed here. Native compile and tests remain required.

## Native validation and third staged refinement
- Exact prior QA build 591165eac94f012e88b898062099e9fc0f457c90 passed 18 deterministic tests and all eight synthetic native PNG renders on macOS 27 arm64. That is not live Accessibility/keyboard/focus validation.
- Keep-open switcher now offers a search field and bounded extra header space; independent minimized/hidden/full-screen filters and recent/application ordering. Add login-item control using the public ServiceManagement API, only on explicit user toggle, with actual status and approval guidance. Improve wallpaper label contrast, use genuine system app icons for the known Apple-only synthetic sample where available. Two pure regression tests added; new source not yet compiled.
- Preserve the native status menu as only all 18 direct placements, save-layout, settings and quit; precise generated window fraction glyphs. The synthetic harness verifies its actual native NSMenu item set and icon presence without registering global shortcuts or changing desktop settings, and renders additional search/filter/launcher-settings screens in both languages.


## Buffered selection during asynchronous window enumeration

Do not present an old window catalog retained from settings as the current
switcher catalog. Buffer forward/reverse steps while the fresh query is in
flight, before filtering or sorting, then apply them once to the new list.
Return and Option release during enumeration both defer the same single
selection commit. Stale clicks cannot activate an old generation. Two
deterministic tests cover accumulated steps, wraparound and integer bounds;
native global event and compositor verification still remain separate gates.


## Launcher return position

The unified behavior settings now provide always return to first page,
return after five minutes, or remember the current position for this app
session. The setting is persisted, while page/folder/scroll position is
kept only in-memory; no timer or background work. Search and folder changes
reset their list position. Paged mode uses a model page index and scrolling
mode uses a stable item anchor. Live scrolling restoration still needs
disposable interaction validation; deterministic timeout and new settings
render only confirm those narrower aspects.

## Native idle measurement

The hosted-only profile launches an isolated copy of the exact packaged
app as a normal status accessory, with first-run UI skipped and capture/drag
disabled. Registered shortcuts remain enabled. After a ten-second warm-up
the profiler takes 13 native rusage samples over at least sixty seconds,
checks process identity and absence of a visible owned panel each time,
and separately reports CPU time (fraction of one core), physical footprint
and RSS, and the wakeup counters. Sampled memory peak is not a kernel
high-water mark. This is only an idle observation on a hosted runner, not
an active launcher/switcher performance test or the owner's Mac.

### Launcher native regression gate and settings round trip
The return policy is written to and read from the same isolated defaults key;
a new deterministic round-trip test covers each value and invalid data fallback.
Production adds accessible identifiers/labels to navigation and item controls.
The hosted-only launcher probe uses 220 synthetic apps, 80 in one folder. It
opens an actual folder, goes to the second page via the real AX button, recreates
the hosting surface via settings, verifies visible second-page tile, and checks
always-first reset. It then scrolls via an exact owned AX scroll area, confirms
a changed anchor below the first row and real visible tile, recreates the
surface and checks the anchor and visible tile again. No user apps launched, no
global event posting, no permission requests or user data. The helper is an
external process with exact bundle identity, foreground and AX preflight. AX
failure is inconclusive; an accepted interaction with wrong state is a failure.
Only the explicit report outcome proves the interactive checks, not job exit.


The first actual AX helper reached only two nodes in the borderless hosted
panel; the folder action was inconclusive and was never attempted. The next
fixture uses actual rendered SwiftUI geometry collected via a compile-flag-only
nonpublishing preference, validates visible tile/scroll-area centers and exact
frontmost WindowServer owner/window number, then sends one targeted click or
scroll only to the fixture PID. A local monitor proves delivery to the real
owned panel; a wrong state after delivered input is a failure, missing delivery
is inconclusive. No predetermined click coordinates, TCC changes, global pointer
posting, application launch, owner's data, or production geometry tracking.
The original AX traversal remains available as a separate limited diagnostic;
this pointer probe does not claim that screen-reader traversal is verified.

### Folder presentation and bounded local UI gate
Folders now use a centered rounded native material card sized for visible rows,
with the folder name and back action above, retaining the configured columns,
page/scroll behavior, wallpaper, and icon sizing. Blank space outside closes
the folder rather than the whole launcher; Escape does the same. Root search
and settings remain unchanged. Both languages have a new actual native fixture
render of a 10-item folder. The previous targeted CG pointer probe stopped
before input because the WindowServer frontmost-point guard failed. Rather
than relaxing that system guard, the next diagnostic dispatches mouse events
only inside its own actual key panel via AppKit, derived from real measured
visible view geometry. It requires local-monitor delivery and state changes;
this does not establish global WindowServer pointer behavior. A scroll event
without the correct local window association is reported inconclusive.

Folder cards use material-adaptive foreground labels (not the wallpaper label color); when the actual grid content fits, scrolling and its indicator are disabled. Larger folders retain vertical scrolling. The global-switch QA records component predicates separately without loosening its original success gate.

Launcher projection optimization: one visible-panel result keyed by query/folder/visibility; catalog and organizer mutations invalidate it, panel close clears it. No background tasks or indefinite search cache. Native test compares exact ordered/grouped items across changes and reports narrow repeated-read wall time, not whole-app memory/CPU.

Launcher display preferences now expose work-area versus include-Dock-area (menu bar remains reserved, never changes global Dock preferences), and custom versus alphabetical order with favorites first. Switching sort modes preserves the custom order; alphabetic mode skips building custom rank and prevents drag-to-reorder from altering saved order. Native tests and actual settings renders remain required.

Optional free placement in the main launcher, in custom order only: move app or folder by dragging to an empty cell, or swap occupied cells. Linear positions persist in the organizer JSON (legacy files remain valid); search and opened folders keep dense behavior. Folder assignment remains in app context menu in free mode. Invalid/duplicate imported positions are rejected; grid is bounded to 2400 cells and visible-only cache released on close. No claim of native drag delivery until verified; new synthetic fixture shows actual sparse grid.
