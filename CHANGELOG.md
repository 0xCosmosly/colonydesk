# Changelog

## 1.0.0 — 2026-12-19

### Added

- Native macOS WKWebView wrapper for colonist.io with a persistent WebKit session.
- Standard macOS menu bar: View, Game, and Window menus with checkmarks and standard shortcut placement.
- Liquid Glass toolbar with grouped cluster controls on macOS 26+.
- Companion panel with session timer, scratchpad, volume, opacity, warm tint, zoom, hotkey recorder, and shortcut reference.
- Corner PiP mode with Small / Medium / Large presets, Always on Top, native Full Screen, and Reset Window to Default Size.
- Global show/hide hotkey with a recorder for custom shortcuts.
- Turn alerts with native notifications, Dock badge, and menu bar bell badge.
- Menu bar extra whose menu mirrors the main controls.
- Sign Out / Clear Site Data with a confirmation dialog.
- Local Network prompt guard for all builds by removing WebRTC peer connections at page start.

### Changed

- Reorganized the menu bar to follow standard macOS placement; Reset Window to Default Size lives under View.
- Stateful menu items now use native checkmarks; full-screen controls disable while a floating mode is active.
- Sidebar labels raised to 11 pt, timer uses 26 pt rounded bold digits, and sidebar accent stays system blue.

### Fixed

- Full-screen help text now names the floating mode that is blocking it.
