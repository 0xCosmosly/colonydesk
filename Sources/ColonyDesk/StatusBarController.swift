import AppKit
import Combine
import SwiftUI

/// AppKit-backed menu bar extra. Using NSStatusItem directly is reliable across
/// macOS releases and lets the icon switch between the idle hexagon and the
/// unread-alert bell while keeping menu checkmarks in sync with AppState.
@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
    private let appState: AppState
    private let statusItem: NSStatusItem
    private var cancellables: Set<AnyCancellable> = []

    init(appState: AppState) {
        self.appState = appState
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        if let button = statusItem.button {
            button.imagePosition = .imageOnly
            button.toolTip = "ColonyDesk"
        }

        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu

        updateIcon()

        appState.$hasUnreadAlert
            .combineLatest(appState.$unreadAlertCount)
            .sink { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    self?.updateIcon()
                }
            }
            .store(in: &cancellables)
    }

    private func updateIcon() {
        let symbol = appState.hasUnreadAlert ? "bell.badge.fill" : "hexagon.fill"
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "ColonyDesk")?
            .withSymbolConfiguration(config)
        image?.isTemplate = true
        statusItem.button?.image = image
        if appState.hasUnreadAlert {
            let count = appState.unreadAlertCount
            statusItem.button?.toolTip = "ColonyDesk — \(count) new alert\(count == 1 ? "" : "s")"
        } else {
            statusItem.button?.toolTip = "ColonyDesk"
        }
    }

    // MARK: - NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let showTitle: String
        if appState.hasUnreadAlert {
            let count = appState.unreadAlertCount
            showTitle = "Show Window — \(count) New Alert\(count == 1 ? "" : "s") (\(appState.hotKey.displayString))"
        } else {
            showTitle = "Show / Hide Window (\(appState.hotKey.displayString))"
        }
        // Order mirrors the menu bar: window/display controls (View), audio (Game),
        // session timer, then page/account actions.
        menu.addItem(makeItem(showTitle, action: #selector(toggleWindow)))
        menu.addItem(.separator())

        menu.addItem(makeItem(appState.isCompactPiP ? "Restore Window Size" : "Corner PiP Mode", action: #selector(togglePiP)))

        let sizeMenu = NSMenu()
        sizeMenu.autoenablesItems = false
        for preset in PiPSizePreset.allCases {
            let sizeItem = makeItem(preset.title, action: #selector(selectPiPSize(_:)), checked: appState.pipSizePreset == preset)
            sizeItem.representedObject = preset.rawValue
            sizeMenu.addItem(sizeItem)
        }
        let sizeParent = NSMenuItem(title: "Corner PiP Size", action: nil, keyEquivalent: "")
        sizeParent.submenu = sizeMenu
        menu.addItem(sizeParent)

        menu.addItem(makeItem("Reset Window to Default Size", action: #selector(resetWindowToDefaultSize)))
        menu.addItem(makeItem("Always on Top", action: #selector(toggleAlwaysOnTop), checked: appState.alwaysOnTop))
        let fullScreenItem = makeItem("Toggle Full Screen", action: #selector(toggleFullScreen))
        fullScreenItem.isEnabled = appState.canToggleFullScreen
        menu.addItem(fullScreenItem)
        menu.addItem(makeItem("Companion Panel", action: #selector(toggleSidebar), checked: appState.showSidebar))
        menu.addItem(makeItem("Keep Active (No App Nap)", action: #selector(togglePreventAppNap), checked: appState.preventAppNap))

        menu.addItem(.separator())

        menu.addItem(makeItem("Mute Audio", action: #selector(toggleMute), checked: appState.isMuted))

        menu.addItem(.separator())

        let timerTitle = appState.isTimerRunning
            ? "Pause Timer (\(appState.formattedTimer))"
            : "Start Timer (\(appState.formattedTimer))"
        menu.addItem(makeItem(timerTitle, action: #selector(toggleTimer)))
        if appState.elapsedSeconds > 0 {
            menu.addItem(makeItem("Reset Timer", action: #selector(resetTimer)))
        }

        menu.addItem(.separator())

        menu.addItem(makeItem("Reload Page", action: #selector(reloadPage)))
        menu.addItem(makeItem("Open in Default Browser", action: #selector(openInDefaultBrowser)))
        menu.addItem(makeItem("Sign Out / Clear Site Data…", action: #selector(clearSiteData)))

        menu.addItem(.separator())

        let quitItem = makeItem("Quit ColonyDesk", action: #selector(quitApp))
        quitItem.keyEquivalent = "q"
        quitItem.keyEquivalentModifierMask = [.command]
        menu.addItem(quitItem)
    }

    private func makeItem(_ title: String, action: Selector, checked: Bool = false) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.state = checked ? .on : .off
        item.isEnabled = true
        return item
    }

    // MARK: - Actions

    @objc private func toggleWindow() {
        appState.toggleWindowVisibility()
    }

    @objc private func toggleMute() {
        appState.isMuted.toggle()
    }

    @objc private func toggleAlwaysOnTop() {
        appState.alwaysOnTop.toggle()
    }

    @objc private func togglePiP() {
        appState.toggleCompactPiP()
    }

    @objc private func selectPiPSize(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let preset = PiPSizePreset(rawValue: raw) else { return }
        appState.pipSizePreset = preset
    }

    @objc private func resetWindowToDefaultSize() {
        appState.resetWindowToDefaultSize()
    }

    @objc private func toggleFullScreen() {
        appState.toggleFullScreen()
    }

    @objc private func toggleSidebar() {
        withAnimation(.easeInOut(duration: 0.18)) {
            appState.showSidebar.toggle()
        }
    }

    @objc private func togglePreventAppNap() {
        appState.preventAppNap.toggle()
    }

    @objc private func toggleTimer() {
        appState.toggleTimer()
    }

    @objc private func resetTimer() {
        appState.resetTimer()
    }

    @objc private func reloadPage() {
        appState.onReload?()
    }

    @objc private func openInDefaultBrowser() {
        appState.openInDefaultBrowser()
    }

    @objc private func clearSiteData() {
        appState.onClearSiteData?()
    }

    @objc private func quitApp() {
        NSApplication.shared.terminate(nil)
    }
}
