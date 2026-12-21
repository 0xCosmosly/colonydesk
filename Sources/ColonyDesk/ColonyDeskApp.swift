import AppKit
import SwiftUI
import UserNotifications

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    weak var appState: AppState?
    var statusBarController: StatusBarController?
    var onReady: (() -> Void)?
    private var menuObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        if Bundle.main.bundleURL.pathExtension == "app" {
            UNUserNotificationCenter.current().delegate = self
        }
        NSApp.activate(ignoringOtherApps: true)
        // SwiftUI adds the system Enter/Exit Full Screen item to the View menu
        // lazily (it is not in NSApp.mainMenu until the menu is populated), so
        // watch for it and align its shortcut with ColonyDesk's ⌃⌘F.
        menuObserver = NotificationCenter.default.addObserver(
            forName: NSMenu.didAddItemNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let menu = notification.object as? NSMenu else { return }
            Task { @MainActor [weak self] in
                self?.configureFullScreenItems(in: menu)
            }
        }
        configureFullScreenMenuShortcut()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.configureFullScreenMenuShortcut()
        }
        onReady?()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        configureFullScreenMenuShortcut()
    }

    private func isFullScreenMenuItem(_ item: NSMenuItem) -> Bool {
        let selectorName = item.action.map { NSStringFromSelector($0) } ?? ""
        return selectorName.localizedCaseInsensitiveContains("fullscreen")
            || selectorName.localizedCaseInsensitiveContains("fullScreen")
            || item.title == "Enter Full Screen"
            || item.title == "Exit Full Screen"
    }

    private func configureFullScreenItems(in menu: NSMenu) {
        for item in menu.items {
            if isFullScreenMenuItem(item),
               item.keyEquivalent != "f" || item.keyEquivalentModifierMask != [.control, .command] {
                item.keyEquivalent = "f"
                item.keyEquivalentModifierMask = [.control, .command]
            }
            if let submenu = item.submenu {
                configureFullScreenItems(in: submenu)
            }
        }
    }

    private func configureFullScreenMenuShortcut() {
        guard let mainMenu = NSApp.mainMenu else { return }
        configureFullScreenItems(in: mainMenu)
    }

    func applicationWillTerminate(_ notification: Notification) {
        appState?.restoreNormalWindowStateBeforeTermination()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let appState {
            appState.showWindow()
        } else if !flag {
            for window in sender.windows where window.canBecomeMain && window.identifier?.rawValue != "ColonyDeskPopupWindow" {
                window.makeKeyAndOrderFront(nil)
            }
        }
        return true
    }

    /// Keeping the app alive after its only window is hidden or closed is what lets the
    /// global hotkey (and menu bar item) bring ColonyDesk back without relaunching it.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}

@main
struct ColonyDeskApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.openWindow) private var openWindow
    @StateObject private var appState = AppState()
    @State private var hotKeyManager: HotKeyManager?

    var body: some Scene {
        Window("ColonyDesk", id: "main") {
            ContentView(appState: appState)
                .onAppear {
                    appDelegate.appState = appState
                    appState.onOpenMainWindow = {
                        openWindow(id: "main")
                    }
                    appState.requestNotificationPermission()
                    if appDelegate.statusBarController == nil {
                        appDelegate.statusBarController = StatusBarController(appState: appState)
                    }
                    if hotKeyManager == nil {
                        let manager = HotKeyManager {
                            appState.toggleWindowVisibility()
                        }
                        appState.onHotKeyChanged = { [weak manager] shortcut in
                            let ok = manager?.register(shortcut) ?? false
                            appState.hotKeyRegistrationFailed = !ok
                        }
                        let ok = manager.register(appState.hotKey)
                        appState.hotKeyRegistrationFailed = !ok
                        hotKeyManager = manager
                    }
                }
        }
        .defaultSize(width: AppState.defaultWindowSize.width, height: AppState.defaultWindowSize.height)
        .commands {
            // Window menu: the global Show / Hide toggle. Its shortcut is user-recordable,
            // so it is shown in the title rather than bound to a fixed key equivalent.
            CommandGroup(after: .windowSize) {
                Button("Show / Hide Window (\(appState.hotKey.displayString))") {
                    appState.toggleWindowVisibility()
                }
            }

            // View menu: zoom, window layout, and panel visibility. Full Screen is
            // provided by the system's own Enter/Exit Full Screen item in this menu.
            CommandGroup(after: .toolbar) {
                Button("Zoom In") {
                    appState.zoomIn()
                }
                .keyboardShortcut("+", modifiers: [.command])

                Button("Zoom Out") {
                    appState.zoomOut()
                }
                .keyboardShortcut("-", modifiers: [.command])

                Button("Actual Size") {
                    appState.resetZoom()
                }
                .keyboardShortcut("0", modifiers: [.command])

                Divider()

                Button(appState.isCompactPiP ? "Restore Window Size" : "Corner PiP Mode") {
                    appState.toggleCompactPiP()
                }
                .keyboardShortcut("f", modifiers: [.command, .shift])

                Button("Reset Window to Default Size") {
                    appState.resetWindowToDefaultSize()
                }
                .keyboardShortcut("0", modifiers: [.command, .option])

                Toggle("Always on Top", isOn: $appState.alwaysOnTop)
                    .keyboardShortcut("p", modifiers: [.command, .shift])

                Toggle("Companion Panel", isOn: Binding(
                    get: { appState.showSidebar },
                    set: { newValue in
                        appState.setSidebarVisible(newValue)
                    }
                ))
                .keyboardShortcut("s", modifiers: [.command, .shift])
            }

            // Game menu: page navigation, audio, and session/account actions.
            CommandMenu("Game") {
                Button("Reload") {
                    appState.onReload?()
                }
                .keyboardShortcut("r", modifiers: [.command])

                Button("Home") {
                    appState.onGoHome?()
                }
                .keyboardShortcut("h", modifiers: [.command, .shift])

                Divider()

                Toggle("Mute Audio", isOn: $appState.isMuted)
                    .keyboardShortcut("m", modifiers: [.command, .shift])

                Divider()

                Button("Open in Default Browser") {
                    appState.openInDefaultBrowser()
                }

                Button("Sign Out / Clear Site Data…") {
                    appState.onClearSiteData?()
                }
            }
        }

    }
}
