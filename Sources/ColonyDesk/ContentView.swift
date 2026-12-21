import AppKit
import SwiftUI

struct WindowAccessor: NSViewRepresentable {
    let onWindowReady: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = WindowNotifyingView()
        view.onWindowReady = onWindowReady
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let view = nsView as? WindowNotifyingView else { return }
        view.onWindowReady = onWindowReady
        if let window = view.window {
            DispatchQueue.main.async {
                onWindowReady(window)
            }
        }
    }
}

/// Calls back as soon as the view is actually in a window, including when macOS
/// restores the window after launch (where the old one-shot async check could
/// run before the view had a window and never fire again).
private final class WindowNotifyingView: NSView {
    var onWindowReady: ((NSWindow) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window === window else { return }
            self.onWindowReady?(window)
        }
    }
}

struct ContentView: View {
    @ObservedObject var appState: AppState

    var body: some View {
        HStack(spacing: 0) {
            webStage
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Normal mode: the window grows by the panel width, so the web view
            // keeps the same play area beside the panel.
            if appState.showSidebar && !appState.sidebarOverlaysWindow {
                sidebarPanel
                    .frame(width: AppState.sidebarWidth)
            }
        }
        .overlay(alignment: .trailing) {
            // Fallback for full screen, Corner PiP, or a screen too narrow to
            // grow the window: slide over the page without resizing the web view.
            if appState.showSidebar && appState.sidebarOverlaysWindow {
                sidebarPanel
                    .frame(width: AppState.sidebarWidth)
                    .shadow(color: .black.opacity(0.18), radius: 10, x: -4, y: 0)
                    .zIndex(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .background(
            WindowAccessor { window in
                appState.attachWindow(window)
            }
        )
        .navigationTitle(appState.pageTitle)
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button {
                    appState.onGoBack?()
                } label: {
                    Image(systemName: "chevron.left")
                }
                .disabled(!appState.canGoBack)
                .help("Back")

                Button {
                    appState.onGoForward?()
                } label: {
                    Image(systemName: "chevron.right")
                }
                .disabled(!appState.canGoForward)
                .help("Forward")

                Button {
                    appState.onReload?()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help("Reload (⌘R)")

                Button {
                    appState.onGoHome?()
                } label: {
                    Image(systemName: "house")
                }
                .help("Home (colonist.io)")
            }

            // Session/audio controls form their own Liquid Glass group on macOS 26+.
            ToolbarItemGroup(placement: .primaryAction) {
                if appState.isTimerRunning || appState.elapsedSeconds > 0 {
                    Button {
                        appState.toggleTimer()
                    } label: {
                        Label(
                            appState.formattedTimer,
                            systemImage: appState.isTimerRunning ? "timer" : "pause.circle"
                        )
                        .monospacedDigit()
                    }
                    .help(appState.isTimerRunning ? "Pause session timer" : "Resume session timer")
                }

                Button {
                    appState.isMuted.toggle()
                } label: {
                    Image(systemName: appState.isMuted ? "speaker.slash.fill" : "speaker.wave.2")
                }
                .help(appState.isMuted ? "Unmute Audio (⌘⇧M)" : "Mute Audio (⌘⇧M)")
                .accessibilityLabel(appState.isMuted ? "Unmute Audio" : "Mute Audio")
            }

            if #available(macOS 26.0, *) {
                ToolbarSpacer(.fixed)
            }

            // Window layout and panel controls form a second Liquid Glass group.
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    appState.toggleCompactPiP()
                } label: {
                    Image(systemName: appState.isCompactPiP ? "pip.exit" : "pip.enter")
                }
                .help(appState.isCompactPiP ? "Restore Window Size (⌘⇧F)" : "Corner PiP Mode (⌘⇧F)")
                .accessibilityLabel(appState.isCompactPiP ? "Restore Window Size" : "Corner PiP Mode")

                Button {
                    appState.toggleFullScreen()
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                }
                .help(appState.fullScreenControlHelp)
                .accessibilityLabel("Toggle Full Screen")
                .disabled(!appState.canToggleFullScreen)

                Button {
                    appState.resetWindowToDefaultSize()
                } label: {
                    Image(systemName: "arrow.down.right.and.arrow.up.left")
                }
                .help("Reset Window to Default Size (⌥⌘0)")
                .accessibilityLabel("Reset Window to Default Size")

                Button {
                    appState.alwaysOnTop.toggle()
                } label: {
                    Image(systemName: appState.alwaysOnTop ? "pin.fill" : "pin")
                }
                .help(appState.alwaysOnTop ? "Unpin Window (⌘⇧P)" : "Keep Always on Top (⌘⇧P)")
                .accessibilityLabel(appState.alwaysOnTop ? "Unpin Window" : "Keep Always on Top")

                Button {
                    appState.toggleSidebar()
                } label: {
                    Image(systemName: "sidebar.right")
                }
                .help("Toggle Companion Panel (⌘⇧S)")
                .accessibilityLabel("Toggle Companion Panel")
            }
        }
        .frame(
            minWidth: 480 + (appState.showSidebar && !appState.sidebarOverlaysWindow ? AppState.sidebarWidth : 0),
            minHeight: 340
        )
    }

    private var webStage: some View {
        ZStack {
            WebViewContainer(appState: appState)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if appState.warmTint > 0.001 {
                Color.orange
                    .opacity(appState.warmTint)
                    .allowsHitTesting(false)
                    .blendMode(.multiply)
            }

            if appState.isLoading {
                VStack {
                    ProgressView()
                        .controlSize(.small)
                        .padding(8)
                        .background(.ultraThinMaterial, in: Circle())
                    Spacer()
                }
                .padding(.top, 12)
                .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var sidebarPanel: some View {
        SidebarView(appState: appState)
            .overlay(alignment: .leading) {
                Rectangle()
                    .fill(Color(nsColor: .separatorColor))
                    .frame(width: 1)
            }
    }
}