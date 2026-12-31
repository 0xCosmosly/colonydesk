# Changelog

## 1.0.1 — 2026-12-30

### Added

- Unit tests (`ColonyDeskTests`) covering URL policy checks, crash-reload backoff, audio hook parent validation, hotkey shortcut display and serialization, and window layout sizing.

### Changed

- Volume, Opacity, Warm Tint, and Zoom percentage labels in the Companion Panel now round to the nearest whole number instead of truncating.
- In-app, auth, external link, and navigation scheme checks are now centralized in a shared `ColonyDeskURLPolicy` helper.

### Fixed

- External links, popups, and **Open in Default Browser** now only open `http` and `https` URLs, and navigation blocks disallowed schemes such as `file://` or custom app schemes.
- Audio control messages from child frames now verify they come from the parent frame, and turn-monitor messages are restricted to the main frame.
- Repeated WebContent process crashes now pause automatic reloads after 3 crashes within 60 seconds; manual reload and completed page loads reset the counter.
- Re-registering the global show/hide hotkey now keeps the previous working shortcut if the new shortcut cannot be registered.

## 1.0.0 — 2026-12-20

### Added

- Native macOS WKWebView wrapper for colonist.io with a persistent WebKit session.
- Standard macOS menu bar: View, Game, and Window menus with checkmarks and standard shortcut placement.
- Liquid Glass toolbar with grouped cluster controls on macOS 26+.
- Companion panel with session timer, scratchpad, volume, opacity, warm tint, zoom, hotkey recorder, and shortcut reference.
- Corner PiP mode with Small / Medium / Large presets, Always on Top, native Full Screen, and Reset Window to Default Size.
- **Reset Window to Default Size** (`⌥⌘0`) now uses half the monitor's width — widened when needed to keep Colonist's side navigation bar — in a 5:3 shape, centered on screen, leaving room for the Companion Panel when the display allows it. The separate Optimize Window for Screen action was merged into it.
- **Mute Embedded Audio** toggle in the Companion Panel, on by default, keeping embedded frames silent while main-page audio stays on.
- Global show/hide hotkey with a recorder for custom shortcuts.
- Turn alerts with native notifications, Dock badge, and menu bar bell badge.
- Menu bar extra whose menu mirrors the main controls.
- Sign Out / Clear Site Data with a confirmation dialog.
- Local Network prompt guard on by default for all builds by removing WebRTC peer connections at page start.
- Optional **Enable Voice Chat** toggle in the Companion Panel (off by default) with a warning that voice chat uses WebRTC and may show the macOS Local Network and separate microphone prompts. Enabling reloads the page, and the app includes microphone usage text and the audio-input entitlement.

### Changed

- Reorganized the menu bar to follow standard macOS placement; Reset Window to Default Size lives under View.
- Stateful menu items now use native checkmarks; full-screen controls disable while a floating mode is active.
- Sidebar labels raised to 11 pt, timer uses 26 pt rounded bold digits, and sidebar accent stays system blue.
- Companion panel now physically grows the window horizontally beside the page, so the game area keeps its size instead of shrinking or being covered. On full screen, Corner PiP, or a screen too narrow for window plus panel, it falls back to sliding over the page.
- README opens directly with what ColonyDesk is, leads `What it does` with its native desktop features, and shows the companion sidebar beside an active with-ads game with scratchpad notes. Voice chat, Local Network, and audio docs updated.

### Fixed

- Audio mute and volume now propagate to every frame in the wrapped window, including embedded frames. Embedded frames start muted.
- Saved window size, position, and whether the Companion Panel is docked or slides over the page now restore reliably after relaunch.
- Quitting while Corner PiP is active now reopens the normal saved window size and Companion Panel state instead of the small PiP frame.
- Full-screen help text now names the floating mode that is blocking it.
