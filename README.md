# AtlasPane • 0.1.5 candidate

**Нативный менеджер рабочего пространства macOS для Apple Silicon:** переключатель окон, размещение окон и запуск приложений в единой панели / A native macOS workspace utility combining a window switcher, window placement and app launcher.

Independent implementation (Swift, SwiftUI, AppKit, public system frameworks). No code or artwork copied from AltTab, Rectangle Pro or LaunchOS. MIT source candidate; not affiliated with those products.

> Source candidate only. No claim of native build, performance or feature parity before the staged native QA run. Preview deployment target macOS 14+, actual target test macOS 27 Apple Silicon.

## Основные функции / Main features

- **Окна / Windows:** Option–Tab toggles the window panel and cycles when pressed again; Shift reverses direction. By default, releasing the selected modifier (Option or Command) activates the selection, or turn off hold-to-switch to search at leisure. Search window/app title, compact list or thumbnails, scrollable cards with shared thumbnail size (70–150%, saved automatically), minimized/hidden badges when exposed by Accessibility, app filters. Context menu for focus, minimize, full screen, hide and confirmed close.
- **Раскладка / Arrange:** halves, quarters, thirds, two-thirds, center, maximize, custom normalized coordinates, gaps, move to another monitor, restore initial size/position. Named workspace snapshots match **unique existing** windows by app bundle identifier/title and actual display ID; ambiguous or absent windows skipped. Optional experimental titlebar drag snapping at screen edges, off by default.
- **Лаунчер / Apps:** discover standard and user-added application folders on demand; search, folders, favorites, aliases, configurable grid. Drag an app onto the center of another app to create a folder; matching local App Store categories suggest a localized name. Drag an app onto a folder to join it, or to a tile edge to change order. Rename folders using the title/pencil or the folder context menu. Inside a folder, drag an app to the labelled main-menu destination, or use its Move to main menu context action. The final member replaces the emptied folder without shifting other saved cells. Dragging adopts Custom ordering automatically; alphabetical and usage views preserve the saved custom layout. Usage counts successful opens from AtlasPane only, locally. Choose folders first or mixed; free cells remain available in mixed custom mode. The Show hidden action opens a dedicated fullscreen grid with search, Show again, and Back/Escape, without changing your normal window-mode setting. Open/reveal in Finder; nothing uninstalled or deleted.
- **Разрешения / Permissions:** launcher/search works without window control. On macOS 27.3 and later, Apple moved ordinary non-assistive AX clients to System & App Protection Override ([official guide](https://support.apple.com/en-us/149699)). In Privacy & Security, open that pane, click the info (ⓘ) button beside AtlasPane, and choose only the apps you want to control. Choose At Any Time for those selected apps if automatic enumeration is desired; Ask First isn't a silent authorization, so AtlasPane skips unconfirmed targets rather than prompting during a scan. If AtlasPane isn't listed, add the current installed app. On earlier systems, Request starts the native Accessibility prompt once per process and Settings opens the matching pane separately. On newer systems, AtlasPane opens the Settings app-selection route or, on an explicitly named button in the window switcher, requests only the current target application. It never requests all-app control or prompts during enumeration. The status distinguishes all applications, selected applications, unconfirmed and unverified scope; every modern target is checked without prompting before AX access, and the system may reject individual actions. Global consuming Command-Tab and experimental global drag monitoring are available only where their actual access permits; choose Option-Tab and use layout shortcuts for selected-app access. Screen Recording remains independent and optional; ScreenCaptureKit captures identified authorized windows only while enabled. No stored permission grant, background polling, private APIs, helper, sudo, disabled SIP, TCC writes or bypass. If access disappears after an ad hoc-signed update, quit AtlasPane and verify the exact current installed app in System Settings before granting again. An Apple-issued stable signing identity is the proper long-term way to preserve identity across updates ([Apple TN3127](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements/)); it does not grant access or guarantee system choices. No network or analytics.
- **Производительность / Performance:** no polling timer, no continuous screen capture, no window screenshots persisted. AX query on demand on a serial worker, bounded catalogue and per-message timeout plus elapsed cutoff. At most 16 small one-shot thumbnails, sequential, cleared on dismiss. Application catalogue on demand with invalidation on launch, 192-entry concrete HiDPI icon cache (48 MiB cost limit, eviction hint) cleared on dismiss; lazy grids, cheap non-published restoration anchors and wallpaper decoded/blurred once off-main per opening. Fullscreen launcher covers only the selected display's menu-bar strip, keeps Dock reservation in work-area mode, and releases its raised panel on loss of focus or dismissal; no system presentation settings are changed. Mouse event monitor only if experimental snapping is explicitly enabled; flag/key event monitor only while panel visible. Carbon global registered shortcuts; only explicit Cmd–Tab or standard F4 interception uses a permission-gated public keyboard event tap; unrelated keys pass through without decoding, storing or logging. Preferences is a normal window kept behind transient surfaces until explicitly closed. Measure actual CPU/PM footprint before release; no invented performance number.
- Russian and English available by preferred system language. Menu bar accessory app, UI panel supports light/dark.

| Action | Shortcut |
|---|---|
| Window switcher | Option–Tab (default), Ctrl–Option–Tab, or opt-in Cmd–Tab; Shift for reverse cycle |
| Launcher | Ctrl–Option–Space; opt-in standard F4 (Fn+F4 on media-function keyboards) |
| Placement panel | Ctrl–Option–L |
| Left/right/top/bottom half | Ctrl–Option–arrows |
| Maximize | Ctrl–Option–Return |
| Restore first size | Ctrl–Option–Delete |
| Shrink around current center | Ctrl–Option–Minus |
| Enlarge around current center | Ctrl–Option–Equal |
| Previous/next display | Cmd–Ctrl–Option–left/right |
| Within switcher | arrows, Enter, Esc; ⌘⇧− / ⌘⇧+ resize all thumbnails |

The two centered resize commands preserve the window's current center and aspect ratio rather than recentering on the display. They respect the usable screen bounds and application size limits. Standard F4 is distinct from the Spotlight/media key. A permission-aware consuming tap uses a Carbon fallback when unavailable. Global shortcuts may conflict with existing utilities; registration failures are shown in Settings. Optional Cmd–Tab uses a session event tap only while opted in and authorized. Protected input or macOS restrictions may still deliver the native switcher; if registration fails, the app reports it and permits choosing another shortcut. Use menu-bar actions without registering shortcuts.

## Honest coverage vs reference products

Official feature sources reviewed on 2026-12-30:
- [AltTab features](https://alt-tab.app/features), [official FAQ](https://alt-tab.app/faq).
- [Rectangle Pro features](https://rectangleapp.com/pro/), [snap areas](https://rectangleapp.com/pro/docs/snap-areas/), [layouts](https://rectangleapp.com/pro/docs/layouts/).
- [LaunchOS features](https://launchosapp.com/), [release notes](https://launchosapp.com/release.en).

| Area | AtlasPane source implementation | Still pending / intentionally not copied |
|---|---|---|
| AltTab | Individual AX windows; minimized/hidden when available; title/app search; thumbnails or compact list; keyboard cycling, release activation/keep-open setting; window controls; exact app exclusions | Explicit Space membership and all hidden/fullscreen window enumeration not guaranteed by public APIs. No full-size floating live look-ahead, no streaming thumbnail images, no nine independently filtered key profiles, no arbitrary key recorder, no gesture/CLI or 21-language parity |
| Rectangle Pro | 15 geometric presets plus display navigation/restore, gap, custom dimensions, focused-window arrows, optional edge/titlebar drag snap, saved layouts, native placement panel | No advanced mouse throw overlay, arbitrary custom snap targets/sequenced shortcut cycling, edge stash, persistent todo dock, connected-display automatic layout application, sync; exact AX size depends on receiving app |
| LaunchOS | App discovery, grid/vertical scroll, search, folders/group chips, favorites, nickname, hide/show, drag reordering, reveal and launch, columns, global shortcut | Not a pixel-for-pixel Launchpad replica; no native Launchpad DB import, pinch/hot-corner/Spotlight media-key hooks, drag to Dock, destructive uninstall, custom app roots, Dock context menu, multi-select, pagination or physical 120Hz guarantee |

Public AX window identity is not a public CG window ID. Capture only unique PID/bounds matches, optionally resolved by exact title; revalidate process start, CG ID, owner, current onscreen geometry and title against ScreenCaptureKit plus a fresh CG entry before and after capture. Refreshes retain one in-flight native request and a single latest pending list; on-screen windows without a reliable match show the app icon. No screenshots of minimized/offscreen windows fabricated. Saved layouts don't open missing apps or move ambiguously named windows. Apps imposing minimum size or fullscreen constraints may decline placement; report failure rather than claim success. Native display geometry and cross-Space behavior require actual hardware testing.

## Build & QA

Run on Apple Silicon macOS only:
```sh
swift test
bash scripts/package.sh
```

The manifest uses Swift language mode 5 and macOS 14 deployment target, with ScreenCaptureKit screenshots (macOS 14+). Native workflow runs only on an explicit staging push to `codex/staged-0.1.5` or manual `workflow_dispatch`, on the exact candidate commit. The verified archive is uploaded only after the strict unit, package, synthetic surface, actual switcher, launcher and native mode-profile gates succeed; diagnostics are separate. Release archive is ad hoc signed (not notarized); maintainer must inspect actual CI and package before public release.

The synthetic GUI fixture creates sixteen actual AppKit/SwiftUI view screenshots per language (EN/RU) containing invented records only; it checks synthetic permission status transitions and exclusive request/settings routing, never queries real windows or requests access. It is explicitly enabled only in the hosted action. Native QA must inspect actual image content, not merely file existence.

### Required verification prior to release
- `swift test` deterministic geometry/negative display origin, wrap, invalid normalized placement, snap edges and organizer/search; inspect failures.
- MacOS 27 ARM64 actual compile; verify runtime launch and `codesign --verify --deep --strict`; compare archive SHA256 manifest.
- Inspect actual EN/RU view images visually; no claim from static fixtures.
- On a **disposable unlocked Mac session with explicit permissions**, use two disposable test windows: Option–Tab cycles and focuses selected exact window; check release vs keep-open and denied permissions. Verify search and compact list; capture fresh screenshot only while enabled; no cache after close; minimize/restore and window actions. Validate AX position/size readback with a real second display; layout capture and unique-title apply; test negative display coordinates, restore, minimized/fullscreen rejection, no transition with no match. Check opt-in drag snapping with actual title-bar move and non-title drag negative case. Confirm launcher open/reorder/group/hide/relaunch persistence from disposable apps. **Not covered by synthetic render or unit tests.**
- Measure cold and warm open time, idle CPU and physical footprint over ≥60 seconds, switcher active, 16 thumbnail capture, app catalogue with 200+ fixtures; compare baseline/current, record actual machine and OS, variance and process sample ownership; no claim until measured.
