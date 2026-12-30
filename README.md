# AtlasPane • 0.1.0 candidate

**Нативный менеджер рабочего пространства macOS для Apple Silicon:** переключатель окон, размещение окон и запуск приложений в единой панели / A native macOS workspace utility combining a window switcher, window placement and app launcher.

Independent implementation (Swift, SwiftUI, AppKit, public system frameworks). No code or artwork copied from AltTab, Rectangle Pro or LaunchOS. MIT source candidate; not affiliated with those products.

> Native preview candidate: [hosted macOS 27 ARM64 QA](https://github.com/zel0th/AtlasPane/actions/runs/52731550087/attempts/2) passed all 14 deterministic tests, package verification and eight synthetic native view renders. Real global shortcuts, cross-display AX actions, capture permissions and app-level performance remain unverified. No binary release yet. Deployment target macOS 14+ is not a compatibility guarantee.

## Скриншоты / Screenshots

Native SwiftUI/AppKit views rendered on hosted macOS 27 ARM64, using synthetic example records only. Window previews and launcher icons are illustrative fixtures, not captured from a real desktop. Verified against the [native QA run](https://github.com/zel0th/AtlasPane/actions/runs/52731550087/attempts/2).

| Окна / Windows | Раскладка / Arrange |
|---|---|
| ![Окна](docs/screenshots/ru/windows.png) | ![Раскладка](docs/screenshots/ru/layout.png) |
| **Приложения / Apps** | **Настройки / Settings** |
| ![Приложения](docs/screenshots/ru/launcher.png) | ![Настройки](docs/screenshots/ru/settings.png) |

English: [Windows](docs/screenshots/en/windows.png) · [Arrange](docs/screenshots/en/layout.png) · [Apps](docs/screenshots/en/launcher.png) · [Settings](docs/screenshots/en/settings.png).

## Основные функции / Main features

- **Окна / Windows:** Option–Tab toggles the window panel and cycles when pressed again; Shift reverses direction. By default, releasing Option activates the selection, or turn off hold-to-switch to search at leisure. Search window/app title, compact list or thumbnails, scrollable cards, minimized/hidden badges when exposed by Accessibility, app filters. Context menu for focus, minimize, full screen, hide and confirmed close.
- **Раскладка / Arrange:** halves, quarters, thirds, two-thirds, center, maximize, custom normalized coordinates, gaps, move to another monitor, restore initial size/position. Named workspace snapshots match **unique existing** windows by app bundle identifier/title and actual display ID; ambiguous or absent windows skipped. Optional experimental titlebar drag snapping at screen edges, off by default.
- **Лаунчер / Apps:** on-demand scan of standard Applications directories, search, grid column control, favorites, groups via folder chips (assign via context menu or drop on an existing chip), local nicknames and hide/show, drag-to-reorder within known catalogue entries, open and reveal in Finder. Nothing uninstalled or deleted.
- **Разрешения / Permissions:** launching/searching apps without Accessibility; window manipulation requires user-approved Accessibility; thumbnail capture is opt-in and uses ScreenCaptureKit after user enables Screen Recording. No private APIs, helper, sudo, disabled SIP or bypasses. Basic launcher remains usable when access is denied. No network or analytics.
- **Производительность / Performance:** no polling timer, no continuous screen capture, no window screenshots persisted. AX query on demand on a serial worker, bounded catalogue and per-message timeout plus elapsed cutoff. At most 16 small one-shot thumbnails, sequential, cleared on dismiss. Application catalogue on demand with invalidation on launch, 96-entry icon cache cleared on dismiss; lazy grids. Mouse event monitor only if experimental snapping is explicitly enabled; flag/key event monitor only while panel visible. Carbon global registered shortcuts, no global keyboard logging. Measure actual CPU/PM footprint before release; no invented performance number.
- Russian and English available by preferred system language. Menu bar accessory app, UI panel supports light/dark.

| Action | Shortcut |
|---|---|
| Window switcher | Option–Tab (or Ctrl–Option–Tab), Shift for reverse cycle |
| Launcher | Ctrl–Option–Space |
| Placement panel | Ctrl–Option–L |
| Left/right/top/bottom half | Ctrl–Option–arrows |
| Maximize | Ctrl–Option–Return |
| Restore first size | Ctrl–Option–Delete |
| Previous/next display | Cmd–Ctrl–Option–left/right |
| Within switcher | arrows, Enter, Esc |

Global shortcuts may conflict with existing utilities; registration failures are shown in Settings. No promise of overriding reserved macOS shortcuts. Use menu-bar actions without registering shortcuts.

## Honest coverage vs reference products

Official feature sources reviewed on 2026-12-30:
- [AltTab features](https://alt-tab.app/features), [official FAQ](https://alt-tab.app/faq).
- [Rectangle Pro features](https://rectangleapp.com/pro/), [snap areas](https://rectangleapp.com/pro/docs/snap-areas/), [layouts](https://rectangleapp.com/pro/docs/layouts/).
- [LaunchOS features](https://launchosapp.com/), [release notes](https://launchosapp.com/release.en).

| Area | AtlasPane source implementation | Still pending / intentionally not copied |
|---|---|---|
| AltTab | Individual AX windows; minimized/hidden when available; title/app search; thumbnails or compact list; keyboard cycling, release activation/keep-open setting; window controls; exact app exclusions | Explicit Space membership and all hidden/fullscreen window enumeration not guaranteed by public APIs. No full-size floating live look-ahead, no streaming thumbnail images, no nine independently filtered key profiles, no arbitrary key recorder, no gesture/CLI or 21-language parity |
| Rectangle Pro | 15 geometric presets plus display navigation/restore, gap, custom dimensions, focused-window arrows, optional edge/titlebar drag snap, saved layouts, native placement panel | No advanced mouse throw overlay, arbitrary custom snap targets/sequenced shortcut cycling, edge stash, persistent todo dock, connected-display automatic layout application, sync; exact AX size depends on receiving app |
| LaunchOS | App discovery, grid/vertical scroll, search, folders/group chips, favorites, nickname, hide/show, drag reordering, reveal and launch, columns, global shortcut | Not a pixel-for-pixel Launchpad replica; no native Launchpad DB import, pinch/hot-corner/F4 hooks, drag to Dock, destructive uninstall, custom app roots, Dock context menu, multi-select, pagination or physical 120Hz guarantee |

Public AX window identity is not a public CG window ID. Capture only unique PID/bounds matches, optionally resolved by exact title; revalidate process start, CG ID, owner, current onscreen geometry and title against ScreenCaptureKit plus a fresh CG entry before and after capture. Refreshes retain one in-flight native request and a single latest pending list; on-screen windows without a reliable match show the app icon. No screenshots of minimized/offscreen windows fabricated. Saved layouts don't open missing apps or move ambiguously named windows. Apps imposing minimum size or fullscreen constraints may decline placement; report failure rather than claim success. Native display geometry and cross-Space behavior require actual hardware testing.

## Build & QA

Run on Apple Silicon macOS only:
```sh
swift test
bash scripts/package.sh
```

The manifest uses Swift language mode 5 and macOS 14 deployment target, with ScreenCaptureKit screenshots (macOS 14+). Native workflow runs by explicit dispatch or the isolated QA candidate branch, with the exact commit pinned; maintenance builds are serialized. Release archive is ad hoc signed (not notarized); maintainer must inspect actual CI and package before public release.

The synthetic GUI fixture creates eight actual AppKit/SwiftUI view screenshots (EN/RU, four tabs) containing invented records only; never queries real windows or requests access. It is explicitly enabled only in the hosted action. Native QA must inspect actual image content, not merely file existence.

### Required verification prior to release
- `swift test` deterministic geometry/negative display origin, wrap, invalid normalized placement, snap edges and organizer/search; inspect failures.
- MacOS 27 ARM64 actual compile; verify runtime launch and `codesign --verify --deep --strict`; compare archive SHA256 manifest.
- Inspect all eight actual view images visually; no claim from static fixtures.
- On a **disposable unlocked Mac session with explicit permissions**, use two disposable test windows: Option–Tab cycles and focuses selected exact window; check release vs keep-open and denied permissions. Verify search and compact list; capture fresh screenshot only while enabled; no cache after close; minimize/restore and window actions. Validate AX position/size readback with a real second display; layout capture and unique-title apply; test negative display coordinates, restore, minimized/fullscreen rejection, no transition with no match. Check opt-in drag snapping with actual title-bar move and non-title drag negative case. Confirm launcher open/reorder/group/hide/relaunch persistence from disposable apps. **Not covered by synthetic render or unit tests.**
- Measure cold and warm open time, idle CPU and physical footprint over ≥60 seconds, switcher active, 16 thumbnail capture, app catalogue with 200+ fixtures; compare baseline/current, record actual machine and OS, variance and process sample ownership; no claim until measured.
