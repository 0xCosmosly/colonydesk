# ColonyDesk

ColonyDesk is a native macOS app that runs colonist.io in its own window and adds Mac menus, hotkeys, turn alerts, and a companion panel.

<img src="docs/screenshot-active-game.png" alt="ColonyDesk in an active colonist.io game with the companion panel open and scratchpad notes" width="760">

## What it does

ColonyDesk adds several native desktop features to colonist.io:

- **Dedicated game window:** Keeps colonist.io in one persistent session with back, forward, reload, and home toolbar buttons.
- **Native menus:** View, Game, Window, and Help menus follow standard macOS placement, with checkmarks for active toggles.
- **Liquid Glass toolbar:** On macOS 26+, toolbar controls group into native glass clusters for session/audio and window layout.
- **Companion panel (`⌘⇧S`):** Sliding overlay sidebar with a session timer, scratchpad, volume, opacity, warm tint, zoom, hotkey recorder, and shortcut reference. It slides over the page instead of shrinking the game area.
- **Floating and corner modes:** Always on Top (`⌘⇧P`), Corner PiP (`⌘⇧F`) with Small / Medium / Large presets, and native Full Screen (`⌃⌘F`).
- **Reset window size (`⌥⌘0`):** Returns the window to 1200×820, centered on the current screen, and leaves PiP or Full Screen first.
- **Global show/hide hotkey (`⌘⇧C`):** Bring ColonyDesk forward from any app; record a different shortcut in the panel.
- **Turn alerts:** Watches Colonist's "Action Needed!" title while unfocused and sends one native notification per turn.
- **Menu bar extra:** Mirrors the main controls, shows a bell badge on new alerts, and uses native checkmarks.
- **Sign out and clear site data:** Confirms first, then clears cookies, sessions, and cache, and reloads colonist.io.
- **Voice chat off by default:** Disables WebRTC at page start so macOS does not show its Local Network prompt. Turn on **Enable Voice Chat** in the Companion Panel to allow voice chat and its optional Local Network and microphone prompts.
- **Audio controls:** Master mute (`⌘⇧M`) and per-app volume cover all page audio and Web Audio, including ad iframes. Off-screen or hidden ads are muted and paused after window resizes.
- **Link handling:** Google, Apple, Discord, and Facebook sign-in stays in an in-app popup; other external links open in your browser.

## Who it's for

- Players who want colonist.io in its own Mac window, not another browser tab.
- Players who like quick show/hide, picture-in-picture, turn alerts, and a local scratchpad while playing.

## Install

Download `ColonyDesk.zip` from the [Releases](https://github.com/0xCosmosly/colonydesk/releases) page, unzip it, and drag `ColonyDesk.app` into `/Applications`.

The app is ad-hoc signed. On first launch, macOS may ask you to allow it under **System Settings → Privacy & Security → Open Anyway**.

Or build from source:

```bash
./build_app.sh
open build/ColonyDesk.app
```

This release is the standard with-ads app. It does not block Colonist's ads.

## How to use

- **Show or hide the window:** Press `⌘⇧C` from any app. Change it in **Companion Panel → Shortcuts**.
- **Open the companion panel:** Press `⌘⇧S`, or use the sidebar button in the toolbar. It slides over the page without resizing the play area.
- **Window controls:** Use the **View** menu or status item menu for zoom, Corner PiP, Reset Window Size, Always on Top, Companion Panel, and Full Screen.
- **Session controls:** Use the **Game** menu for Reload, Home, Mute Audio, Open in Default Browser, and Sign Out / Clear Site Data.
- **Turn alerts:** Leave the app unfocused to test them. Allow notifications on first launch if macOS asks.
- **Reset window:** Press `⌥⌘0`, or pick **View → Reset Window to Default Size**. It also leaves PiP or Full Screen.

## Requirements

- macOS 14 or later (Liquid Glass toolbar grouping uses macOS 26 APIs)
- A colonist.io account is optional; guest play works
- Building from source needs Xcode Command Line Tools with Swift 5.10 or later

## FAQ

**Is ColonyDesk made by Colonist?**
No. It is an unofficial wrapper around colonist.io.

**Does it record games or read game data?**
No. It does not inspect WebSocket traffic, internal APIs, or private game data.

**Does it block ads?**
No. The published app is the standard with-ads build and leaves Colonist's ads alone.

**Why doesn't it ask for Local Network access by default?**
It disables WebRTC peer connections before page scripts run, so macOS never sees local network traffic. Voice chat is optional and off by default. To use it, turn on **Companion Panel → Enable Voice Chat**. ColonyDesk then reloads the page and may show the macOS Local Network prompt and a separate microphone prompt.

**Does mute cover ads and off-screen audio?**
Yes. Mute and volume apply to every frame in the wrapped window, including ad iframes. Ads that are off-screen or hidden after resizing are muted and paused. This only changes local playback; it does not block or intercept ad requests.

**Does it keep me signed in?**
Yes. It uses a persistent WebKit session. **Sign Out / Clear Site Data** removes cookies, sessions, and cache after you confirm.

## For AI agents

- **What it is:** ColonyDesk is a native SwiftUI + AppKit macOS wrapper around a WKWebView for colonist.io. It uses Swift Package Manager.
- **Build:** Run `./build_app.sh` (standard with-ads build). There is no automated test suite. Run any UI or GUI checks only on the configured test server, never on the main computer.
- **Entry points:** `Sources/ColonyDesk/ColonyDeskApp.swift` (app, menus, status item), `AppState.swift` (window and session state), `WebViewContainer.swift` (WKWebView, alerts, Local Network guard, audio hook), `ContentView.swift` (toolbar and overlay companion panel), `SidebarView.swift` (companion panel), `StatusBarController.swift` (menu bar extra).
- **Do not touch:** Keep the companion panel as an overlay so opening it never resizes the web view. Keep audio mute/volume applied to all frames, including ad iframes, and keep off-screen or hidden ad frames muted and paused. Keep WebRTC disabled by default; only skip the Local Network prompt guard when the user opts into Enable Voice Chat. Do not add WebSocket interception, internal API calls, or game-data recording. Keep the standard with-ads build as the default. Never commit `build/`, `build-private/`, or `.build/`.

## License

MIT. See [LICENSE](LICENSE).
