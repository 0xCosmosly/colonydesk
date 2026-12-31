import AppKit
import Carbon
import Combine
import Foundation
import UserNotifications

enum PiPSizePreset: String, CaseIterable, Identifiable {
    case small
    case medium
    case large

    var id: String { rawValue }

    var title: String {
        switch self {
        case .small: return "Small"
        case .medium: return "Medium"
        case .large: return "Large"
        }
    }

    /// Content size of the floating corner window (including the title bar).
    var size: NSSize {
        switch self {
        case .small: return NSSize(width: 560, height: 400)
        case .medium: return NSSize(width: 720, height: 500)
        case .large: return NSSize(width: 960, height: 640)
        }
    }
}

@MainActor
final class AppState: ObservableObject {
    static let homeURL = URL(string: "https://colonist.io/")!
    /// Fallback scene size before the window attaches. Once attached, the actual
    /// default is computed from the display: monitor aspect ratio at half size.
    static let defaultWindowSize = NSSize(width: 1200, height: 820)
    /// Width of the companion panel. Opening it grows the window by this amount.
    static let sidebarWidth: CGFloat = 280
    private static let defaultWindowMargin: CGFloat = 8
    private static let windowFrameAutosaveName = "ColonyDeskMainWindow"

    private enum Keys {
        static let zoomLevel = "zoomLevel"
        static let alwaysOnTop = "alwaysOnTop"
        static let windowOpacity = "windowOpacity"
        static let warmTint = "warmTint"
        static let isMuted = "isMuted"
        static let volume = "volume"
        static let muteEmbeddedAudio = "muteEmbeddedAudio"
        static let preventAppNap = "preventAppNap"
        static let turnAlertsEnabled = "turnAlertsEnabled"
        static let voiceChatEnabled = "voiceChatEnabled"
        static let scratchpad = "scratchpad"
        static let showSidebar = "showSidebar"
        static let sidebarUsesWindowSpace = "sidebarUsesWindowSpace"
        static let sidebarOverlaysWindow = "sidebarOverlaysWindow"
        static let hotKeyShortcut = "hotKeyShortcut"
        static let pipSizePreset = "pipSizePreset"
    }

    // Navigation & page state
    @Published var currentURL: URL = AppState.homeURL
    @Published var pageTitle: String = "ColonyDesk"
    @Published var isLoading: Bool = false
    @Published var canGoBack: Bool = false
    @Published var canGoForward: Bool = false

    // Window & companion preferences
    @Published var zoomLevel: Double {
        didSet { UserDefaults.standard.set(zoomLevel, forKey: Keys.zoomLevel) }
    }
    @Published var alwaysOnTop: Bool {
        didSet {
            // Corner PiP forces Always on Top on temporarily; keep the user's
            // normal preference in defaults while PiP is active.
            if !isCompactPiP {
                UserDefaults.standard.set(alwaysOnTop, forKey: Keys.alwaysOnTop)
            }
            applyWindowProperties()
        }
    }
    @Published var windowOpacity: Double {
        didSet {
            UserDefaults.standard.set(windowOpacity, forKey: Keys.windowOpacity)
            applyWindowProperties()
        }
    }
    @Published var warmTint: Double {
        didSet { UserDefaults.standard.set(warmTint, forKey: Keys.warmTint) }
    }
    @Published var isMuted: Bool {
        didSet {
            UserDefaults.standard.set(isMuted, forKey: Keys.isMuted)
            onAudioChanged?(isMuted, volume, muteEmbeddedAudio)
        }
    }
    @Published var volume: Double {
        didSet {
            UserDefaults.standard.set(volume, forKey: Keys.volume)
            onAudioChanged?(isMuted, volume, muteEmbeddedAudio)
        }
    }
    /// Keeps embedded frames silent by default while main-page game audio stays on.
    @Published var muteEmbeddedAudio: Bool {
        didSet {
            UserDefaults.standard.set(muteEmbeddedAudio, forKey: Keys.muteEmbeddedAudio)
            onAudioChanged?(isMuted, volume, muteEmbeddedAudio)
        }
    }
    @Published var unreadAlertCount: Int = 0
    @Published var hasUnreadAlert: Bool = false
    @Published var isCompactPiP: Bool = false
    @Published var pipSizePreset: PiPSizePreset {
        didSet {
            UserDefaults.standard.set(pipSizePreset.rawValue, forKey: Keys.pipSizePreset)
            if isCompactPiP {
                applyCompactPiPFrame(animated: true)
            }
        }
    }
    private var savedNormalFrame: NSRect?
    private var savedAlwaysOnTopBeforePiP: Bool?
    private var savedShowSidebarBeforePiP: Bool?
    @Published var hotKey: HotKeyShortcut {
        didSet {
            guard hotKey != oldValue else { return }
            persistHotKey()
            onHotKeyChanged?(hotKey)
        }
    }
    @Published var hotKeyRegistrationFailed: Bool = false
    @Published var isRecordingHotKey: Bool = false
    @Published var preventAppNap: Bool {
        didSet {
            UserDefaults.standard.set(preventAppNap, forKey: Keys.preventAppNap)
            updateActivityAssertion()
        }
    }
    @Published var turnAlertsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(turnAlertsEnabled, forKey: Keys.turnAlertsEnabled)
            if turnAlertsEnabled { requestNotificationPermission() }
        }
    }
    @Published private(set) var showSidebar: Bool {
        didSet {
            // Corner PiP hides the panel and restores it on exit; don't replace
            // the user's saved state with the temporary PiP layout.
            if !isCompactPiP {
                UserDefaults.standard.set(showSidebar, forKey: Keys.showSidebar)
            }
        }
    }
    /// True only when the current screen has no room to grow the window by the
    /// sidebar width; the panel then falls back to sliding over the page so the
    /// play area keeps its size.
    @Published private(set) var sidebarOverlaysWindow: Bool = false {
        didSet {
            guard oldValue != sidebarOverlaysWindow else { return }
            if !isCompactPiP {
                UserDefaults.standard.set(sidebarOverlaysWindow, forKey: Keys.sidebarOverlaysWindow)
            }
        }
    }
    private var savedSidebarOverlaysWindowBeforePiP: Bool?
    private var frameBeforeSidebarOpen: NSRect?
    private var frameAfterSidebarOpen: NSRect?
    @Published var voiceChatEnabled: Bool {
        didSet { UserDefaults.standard.set(voiceChatEnabled, forKey: Keys.voiceChatEnabled) }
    }
    @Published var scratchpad: String {
        didSet { UserDefaults.standard.set(scratchpad, forKey: Keys.scratchpad) }
    }

    // Session timer
    @Published var elapsedSeconds: Int = 0
    @Published var isTimerRunning: Bool = false
    private var timer: Timer?

    // Window & WebView hooks
    weak var mainWindow: NSWindow?
    private weak var attachedWindow: NSWindow?
    var onOpenMainWindow: (() -> Void)?
    var onReload: (() -> Void)?
    var onGoBack: (() -> Void)?
    var onGoForward: (() -> Void)?
    var onGoHome: (() -> Void)?
    var onAudioChanged: ((Bool, Double, Bool) -> Void)?
    var onClearSiteData: (() -> Void)?
    var onHotKeyChanged: ((HotKeyShortcut) -> Void)?
    /// Asked to re-check the page's current "action needed" state when the app loses focus.
    var onAppResignedActive: (() -> Void)?

    private var activityToken: NSObjectProtocol?
    private var activeObserver: NSObjectProtocol?
    private var resignObserver: NSObjectProtocol?
    private var hotKeyMonitor: Any?
    private var actionResetWorkItem: DispatchWorkItem?
    private var fullScreenExitObserver: NSObjectProtocol?
    private var resetAfterFullScreenExit = false
    /// Cleared when a "Action Needed!" episode ends so the next turn can alert again.
    private var hasAlertedForCurrentActionEpisode = false
    /// Colonist blinks between "Action Needed!" and the normal title, so we
    /// suppress duplicate notifications inside this short cooldown.
    private var lastTurnAlertDate: Date?

    init() {
        let d = UserDefaults.standard
        let savedZoom = d.object(forKey: Keys.zoomLevel) as? Double ?? 1.0
        let savedOpacity = d.object(forKey: Keys.windowOpacity) as? Double ?? 1.0
        let savedWarmTint = d.object(forKey: Keys.warmTint) as? Double ?? 0.0
        let savedVolume = d.object(forKey: Keys.volume) as? Double ?? 1.0

        self.zoomLevel = min(max(savedZoom, 0.5), 2.0)
        self.alwaysOnTop = d.bool(forKey: Keys.alwaysOnTop)
        self.windowOpacity = min(max(savedOpacity, 0.5), 1.0)
        self.warmTint = min(max(savedWarmTint, 0.0), 0.35)
        self.isMuted = d.bool(forKey: Keys.isMuted)
        self.volume = min(max(savedVolume, 0.0), 1.0)
        self.muteEmbeddedAudio = d.object(forKey: Keys.muteEmbeddedAudio) as? Bool ?? true
        self.preventAppNap = d.object(forKey: Keys.preventAppNap) as? Bool ?? true
        self.turnAlertsEnabled = d.object(forKey: Keys.turnAlertsEnabled) as? Bool ?? true
        self.voiceChatEnabled = d.bool(forKey: Keys.voiceChatEnabled)
        self.showSidebar = d.bool(forKey: Keys.showSidebar)
        self.scratchpad = d.string(forKey: Keys.scratchpad) ?? ""

        if let data = d.data(forKey: Keys.hotKeyShortcut),
           let saved = try? JSONDecoder().decode(HotKeyShortcut.self, from: data),
           saved.modifiers != 0 {
            self.hotKey = saved
        } else {
            self.hotKey = .default
        }

        let savedPreset = d.string(forKey: Keys.pipSizePreset).flatMap(PiPSizePreset.init(rawValue:)) ?? .medium
        self.pipSizePreset = savedPreset

        updateActivityAssertion()

        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.clearUnreadAlert()
                self?.endActionEpisode()
            }
        }
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.onAppResignedActive?()
            }
        }
    }

    deinit {
        timer?.invalidate()
        if let observer = activeObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = resignObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = fullScreenExitObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let monitor = hotKeyMonitor {
            NSEvent.removeMonitor(monitor)
        }
        if let token = activityToken {
            ProcessInfo.processInfo.endActivity(token)
        }
    }

    func attachWindow(_ window: NSWindow) {
        guard window.identifier?.rawValue != "ColonyDeskPopupWindow",
              !(window is NSPanel) else { return }
        guard attachedWindow !== window else { return }
        attachedWindow = window
        self.mainWindow = window
        window.setFrameAutosaveName(Self.windowFrameAutosaveName)
        window.titlebarAppearsTransparent = false
        window.isReleasedWhenClosed = false
        applyWindowProperties()

        // SwiftUI restores the scene frame around the time the view moves into
        // the window. Apply the app's saved frame (or computed default) on the
        // next run-loop turn so it wins over SwiftUI's initial placement.
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window, window === self.mainWindow else { return }
            self.applyInitialWindowState(to: window)
        }
    }

    private func applyInitialWindowState(to window: NSWindow) {
        let savedWidth = Self.savedWindowFrameWidth()
        let restoredSavedFrame = window.setFrameUsingName(Self.windowFrameAutosaveName)
        sidebarOverlaysWindow = showSidebar && UserDefaults.standard.bool(forKey: Keys.sidebarOverlaysWindow)

        if !restoredSavedFrame {
            // Fresh install (or no saved frame yet): open at the same default
            // screen-fit size that Reset Window to Default Size uses.
            applyDefaultWindowFrame(to: window, animated: false)
            return
        }

        // Older builds saved a frame where the sidebar slid over the page. Grow
        // that saved frame once so the web view keeps its saved play width.
        if showSidebar, !UserDefaults.standard.bool(forKey: Keys.sidebarUsesWindowSpace) {
            if let screen = window.screen ?? NSScreen.main,
               let expanded = expandedFrameForSidebar(from: window.frame, on: screen) {
                frameBeforeSidebarOpen = window.frame
                frameAfterSidebarOpen = expanded
                sidebarOverlaysWindow = false
                window.setFrame(expanded, display: true, animate: false)
                window.saveFrame(usingName: Self.windowFrameAutosaveName)
                UserDefaults.standard.set(true, forKey: Keys.sidebarUsesWindowSpace)
            } else {
                sidebarOverlaysWindow = true
            }
            return
        }

        guard showSidebar else { return }

        if sidebarOverlaysWindow {
            // The saved window was too narrow for the panel on the old screen.
            // If this screen has room now, dock the panel beside the page.
            if let screen = window.screen ?? NSScreen.main,
               let expanded = expandedFrameForSidebar(from: window.frame, on: screen) {
                sidebarOverlaysWindow = false
                window.setFrame(expanded, display: true, animate: false)
                window.saveFrame(usingName: Self.windowFrameAutosaveName)
            }
        } else if let savedWidth, let screen = window.screen ?? NSScreen.main,
                  savedWidth > screen.visibleFrame.width + 0.5 {
            // The screen got narrower since the docked frame was saved; slide the
            // panel over the page instead of squeezing the play area.
            sidebarOverlaysWindow = true
        }
    }

    private static func savedWindowFrameWidth() -> CGFloat? {
        guard let raw = UserDefaults.standard.string(
            forKey: "NSWindow Frame \(windowFrameAutosaveName)"
        ) else { return nil }
        let parts = raw.split(separator: " ")
        guard parts.count >= 4, let width = Double(parts[2]) else { return nil }
        return CGFloat(width)
    }

    // MARK: - Companion panel window expansion

    func setSidebarVisible(_ visible: Bool) {
        guard visible != showSidebar else { return }
        if visible {
            openSidebar()
        } else {
            closeSidebar()
        }
    }

    func toggleSidebar() {
        setSidebarVisible(!showSidebar)
    }

    /// Returns a frame that keeps the current web-view area and adds the sidebar
    /// width, staying on the current screen. Prefers growing right, then left,
    /// then shifting horizontally if that makes room.
    private func expandedFrameForSidebar(from frame: NSRect, on screen: NSScreen) -> NSRect? {
        let visible = screen.visibleFrame
        let needed = Self.sidebarWidth
        let totalWidth = frame.width + needed
        guard totalWidth <= visible.width + 0.5 else { return nil }

        let grewRight = NSRect(x: frame.minX, y: frame.minY, width: totalWidth, height: frame.height)
        if grewRight.maxX <= visible.maxX + 0.5 {
            return grewRight
        }

        let grewLeft = NSRect(x: frame.maxX - totalWidth, y: frame.minY, width: totalWidth, height: frame.height)
        if grewLeft.minX >= visible.minX - 0.5 {
            return grewLeft
        }

        let shiftedX = min(max(frame.minX, visible.minX), visible.maxX - totalWidth)
        return NSRect(x: shiftedX, y: frame.minY, width: totalWidth, height: frame.height)
    }

    private func openSidebar() {
        let window = resolvedMainWindow()
        if let window,
           !isCompactPiP,
           !window.styleMask.contains(.fullScreen),
           let screen = window.screen ?? NSScreen.main,
           let expanded = expandedFrameForSidebar(from: window.frame, on: screen) {
            frameBeforeSidebarOpen = window.frame
            frameAfterSidebarOpen = expanded
            sidebarOverlaysWindow = false
            showSidebar = true
            UserDefaults.standard.set(true, forKey: Keys.sidebarUsesWindowSpace)
            window.setFrame(expanded, display: true, animate: false)
            window.saveFrame(usingName: Self.windowFrameAutosaveName)
        } else {
            // Full screen, Corner PiP, or a screen too narrow for window + panel:
            // keep the play area size and slide the panel over the page.
            frameBeforeSidebarOpen = nil
            frameAfterSidebarOpen = nil
            sidebarOverlaysWindow = true
            showSidebar = true
        }
    }

    private func closeSidebar() {
        let window = resolvedMainWindow()
        let wasOverlay = sidebarOverlaysWindow
        let before = frameBeforeSidebarOpen
        let after = frameAfterSidebarOpen
        sidebarOverlaysWindow = false
        showSidebar = false
        frameBeforeSidebarOpen = nil
        frameAfterSidebarOpen = nil

        guard let window, !wasOverlay, !isCompactPiP, !window.styleMask.contains(.fullScreen) else { return }
        let current = window.frame
        let target: NSRect
        if let before, let after,
           abs(current.width - after.width) < 0.5,
           abs(current.height - after.height) < 0.5,
           abs(current.minX - after.minX) < 0.5,
           abs(current.minY - after.minY) < 0.5 {
            // Unchanged since opening: restore the exact frame before opening.
            target = before
        } else {
            // The user resized or moved the window while the panel was open:
            // remove the sidebar strip from the trailing edge so the web view
            // keeps its current position and width.
            let strip = after.map { $0.width - (before?.width ?? ($0.width - Self.sidebarWidth)) } ?? Self.sidebarWidth
            target = NSRect(
                x: current.minX,
                y: current.minY,
                width: max(current.width - strip, 480),
                height: current.height
            )
        }
        window.setFrame(target, display: true, animate: false)
        window.saveFrame(usingName: Self.windowFrameAutosaveName)
    }

    func applyWindowProperties() {
        guard let window = mainWindow else { return }
        window.level = alwaysOnTop ? .floating : .normal
        window.alphaValue = CGFloat(windowOpacity)
    }

    func toggleWindowVisibility() {
        // Don't accidentally hide the main window while a sign-in popup is open
        let hasPopup = NSApp.windows.contains { $0.identifier?.rawValue == "ColonyDeskPopupWindow" && $0.isVisible }
        if hasPopup {
            showWindow()
            return
        }
        guard let window = resolvedMainWindow() else {
            showWindow()
            return
        }
        if window.isVisible && NSApp.isActive && !window.isMiniaturized {
            window.orderOut(nil)
        } else {
            showWindow()
        }
    }

    private func resolvedMainWindow() -> NSWindow? {
        if let w = mainWindow, w.identifier?.rawValue != "ColonyDeskPopupWindow" {
            return w
        }
        let fallback = NSApp.windows.first {
            $0.identifier?.rawValue != "ColonyDeskPopupWindow"
                && $0.canBecomeMain
                && !($0 is NSPanel)
        }
        if let fallback {
            self.mainWindow = fallback
        }
        return fallback
    }

    func showWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if let window = resolvedMainWindow() {
            if window.isMiniaturized {
                window.deminiaturize(nil)
            }
            window.makeKeyAndOrderFront(nil)
        } else {
            onOpenMainWindow?()
        }
    }

    func updateActivityAssertion() {
        if preventAppNap {
            if activityToken == nil {
                activityToken = ProcessInfo.processInfo.beginActivity(
                    options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
                    reason: "Keep active web game session responsive without App Nap throttling"
                )
            }
        } else if let token = activityToken {
            ProcessInfo.processInfo.endActivity(token)
            activityToken = nil
        }
    }

    // MARK: - Turn / action alerts

    /// Colonist blinks its tab title to "Action Needed!" when the player should act.
    private static func isActionNeededTitle(_ title: String) -> Bool {
        let lower = title.lowercased()
        return lower.contains("action needed") || lower.contains("your turn")
    }

    func handleTitleChange(_ newTitle: String) {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let changed = trimmed != pageTitle
        pageTitle = trimmed

        guard changed else { return }
        if NSApp.isActive {
            endActionEpisode()
            return
        }
        guard turnAlertsEnabled else { return }

        if Self.isActionNeededTitle(trimmed) {
            // Colonist blinks the tab title ("Action Needed!" / "Players waiting!")
            // in online games while the page is hidden. Feed it into the same
            // debounced alert path as the DOM turn monitor below.
            let body = trimmed.lowercased().contains("action needed")
                ? "Action needed in your game."
                : trimmed
            alertForActionNeeded(body: body)
        } else if hasAlertedForCurrentActionEpisode {
            // Only end the episode after the title has stayed non-action for a
            // few seconds; a two-second blink must not re-trigger notifications.
            scheduleEpisodeEnd(after: 6.0)
        }
    }

    /// Called by the injected page monitor whenever the on-page prompt says it is
    /// the local player's move ("Your Turn", "Place Settlement", "Answer Trade", …).
    /// Colonist only blinks the tab title for hidden multiplayer tabs, so this is
    /// what makes alerts work in bot games and while the PiP window is visible.
    func handleTurnMonitorSignal(actionNeeded: Bool, reason: String) {
        if !actionNeeded {
            if hasAlertedForCurrentActionEpisode {
                scheduleEpisodeEnd(after: 2.0)
            }
            return
        }
        guard turnAlertsEnabled else { return }
        if NSApp.isActive {
            // The player is looking at the game right now; remember that this action
            // is already handled so switching away again can still alert once.
            endActionEpisode()
            return
        }
        let lower = reason.lowercased()
        let body: String
        if lower.contains("your turn") || lower.contains("roll dice") || lower.contains("special build") {
            body = "Your turn in your game."
        } else {
            body = "\(reason) — action needed in your game."
        }
        alertForActionNeeded(body: body)
    }

    private func alertForActionNeeded(body: String) {
        guard turnAlertsEnabled, !NSApp.isActive else { return }

        // The prompt may stay actionable for minutes; cancel any pending episode end.
        actionResetWorkItem?.cancel()
        actionResetWorkItem = nil

        guard !hasAlertedForCurrentActionEpisode else { return }
        // Colonist's title blink alternates between titles; suppress rapid duplicates.
        if let last = lastTurnAlertDate, Date().timeIntervalSince(last) < 12 { return }

        hasAlertedForCurrentActionEpisode = true
        lastTurnAlertDate = Date()
        triggerAlert(title: "Your Turn — Colonist", body: body)
    }

    private func scheduleEpisodeEnd(after delay: TimeInterval) {
        guard actionResetWorkItem == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.endActionEpisode()
            }
        }
        actionResetWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func triggerAlert(title: String, body: String) {
        unreadAlertCount += 1
        hasUnreadAlert = true
        NSApp.dockTile.badgeLabel = unreadAlertCount > 9 ? "9+" : "\(unreadAlertCount)"
        NSApp.dockTile.display()
        sendLocalNotification(title: title, body: body)
        NSApp.requestUserAttention(.informationalRequest)
    }

    private func endActionEpisode() {
        actionResetWorkItem?.cancel()
        actionResetWorkItem = nil
        hasAlertedForCurrentActionEpisode = false
    }

    func clearUnreadAlert() {
        unreadAlertCount = 0
        hasUnreadAlert = false
        NSApp.dockTile.badgeLabel = nil
        NSApp.dockTile.display()
    }

    // MARK: - Fullscreen & Corner PiP

    /// macOS won't take a floating window (Always on Top or Corner PiP) into full
    /// screen, so those controls are disabled there — except to leave full screen.
    var canToggleFullScreen: Bool {
        guard let window = resolvedMainWindow() else { return false }
        return window.styleMask.contains(.fullScreen) || (!alwaysOnTop && !isCompactPiP)
    }

    /// Tooltip that names the floating mode currently blocking Full Screen.
    var fullScreenControlHelp: String {
        if isCompactPiP { return "Turn off Corner PiP Mode to use Full Screen" }
        if alwaysOnTop { return "Turn off Always on Top to use Full Screen" }
        return "Toggle Full Screen (⌃⌘F)"
    }

    func toggleFullScreen() {
        guard canToggleFullScreen, let window = resolvedMainWindow() else { return }
        window.toggleFullScreen(nil)
    }

    func toggleCompactPiP() {
        guard let window = resolvedMainWindow() else { return }
        if !isCompactPiP {
            savedNormalFrame = window.frame
            savedAlwaysOnTopBeforePiP = alwaysOnTop
            savedShowSidebarBeforePiP = showSidebar
            savedSidebarOverlaysWindowBeforePiP = sidebarOverlaysWindow
            // Set the flag before changing the temporary PiP state so defaults
            // keep the user's normal always-on-top and panel settings.
            isCompactPiP = true
            if showSidebar {
                showSidebar = false
                sidebarOverlaysWindow = false
            }
            alwaysOnTop = true
            // Stop AppKit from saving the small PiP geometry as the main window
            // frame; the normal frame stays in defaults and is restored on exit
            // or before the app quits.
            window.setFrameAutosaveName("")
            applyCompactPiPFrame(animated: true)
        } else {
            exitCompactPiP(restoringPreviousFrame: true)
        }
    }

    /// Leaves Corner PiP mode. When `restoringPreviousFrame` is false the caller is
    /// about to apply a different frame (e.g. the default window size).
    private func exitCompactPiP(restoringPreviousFrame: Bool, animated: Bool = true) {
        guard isCompactPiP else { return }
        let window = resolvedMainWindow()
        isCompactPiP = false
        if let prevTop = savedAlwaysOnTopBeforePiP {
            alwaysOnTop = prevTop
        }
        if restoringPreviousFrame,
           let prevFrame = savedNormalFrame,
           let window {
            window.setFrame(prevFrame, display: true, animate: animated)
        }
        if let prevSidebar = savedShowSidebarBeforePiP {
            // The saved normal frame already included the sidebar's extra width
            // when it was open, so restore visibility without resizing again.
            showSidebar = prevSidebar
            sidebarOverlaysWindow = prevSidebar && (savedSidebarOverlaysWindowBeforePiP ?? false)
        }
        if let window {
            window.setFrameAutosaveName(Self.windowFrameAutosaveName)
            if restoringPreviousFrame, savedNormalFrame != nil {
                window.saveFrame(usingName: Self.windowFrameAutosaveName)
            }
        }
        savedNormalFrame = nil
        savedAlwaysOnTopBeforePiP = nil
        savedShowSidebarBeforePiP = nil
        savedSidebarOverlaysWindowBeforePiP = nil
    }

    /// If the app is quitting while Corner PiP is active, put the normal window
    /// frame and panel state back first so the next launch opens the normal
    /// window instead of the small PiP frame.
    func restoreNormalWindowStateBeforeTermination() {
        guard isCompactPiP else { return }
        exitCompactPiP(restoringPreviousFrame: true, animated: false)
    }

    /// Fits and centers the window at ColonyDesk's default size: half the current
    /// monitor's width and height, keeping the monitor's aspect ratio. Uses the
    /// screen's usable area with a small margin and leaves room for the Companion
    /// Panel when the display allows it. Also leaves Corner PiP and Full Screen
    /// first so the frame change sticks.
    func resetWindowToDefaultSize() {
        guard let window = resolvedMainWindow() else { return }
        showWindow()

        if isCompactPiP {
            exitCompactPiP(restoringPreviousFrame: false)
        }

        if window.styleMask.contains(.fullScreen) {
            resetAfterFullScreenExit = true
            installFullScreenExitObserverIfNeeded(for: window)
            window.toggleFullScreen(nil)
            return
        }

        applyDefaultWindowFrame(to: window, animated: true)
    }

    private func installFullScreenExitObserverIfNeeded(for window: NSWindow) {
        guard fullScreenExitObserver == nil else { return }
        fullScreenExitObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didExitFullScreenNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let win = self.resolvedMainWindow() else { return }
                let shouldReset = self.resetAfterFullScreenExit
                self.resetAfterFullScreenExit = false
                if let observer = self.fullScreenExitObserver {
                    NotificationCenter.default.removeObserver(observer)
                    self.fullScreenExitObserver = nil
                }
                if shouldReset {
                    self.applyDefaultWindowFrame(to: win, animated: true)
                }
            }
        }
    }

    private func applyDefaultWindowFrame(to window: NSWindow, animated: Bool) {
        let screen = window.screen ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let monitorFrame = screen?.frame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let margin = Self.defaultWindowMargin
        let maxTotalWidth = max(visible.width - margin * 2, 480)
        let maxTotalHeight = max(visible.height - margin * 2, 340)
        let plannedFrame = WindowLayoutOptimizer.defaultFrameSize(
            monitorWidth: monitorFrame.width,
            monitorHeight: monitorFrame.height,
            maxWindowWidth: maxTotalWidth,
            maxWindowHeight: maxTotalHeight
        )

        // If the panel is open and the planned window still fits beside it, give
        // it real window space instead of keeping it as an overlay.
        let fitsWithSidebar = plannedFrame.width + Self.sidebarWidth <= maxTotalWidth
        let useSidebarSpace = showSidebar && fitsWithSidebar
        sidebarOverlaysWindow = showSidebar && !fitsWithSidebar
        let totalWidth = min(plannedFrame.width + (useSidebarSpace ? Self.sidebarWidth : 0), maxTotalWidth)
        let totalHeight = min(plannedFrame.height, maxTotalHeight)
        let frame = NSRect(
            x: round(visible.midX - totalWidth / 2),
            y: round(visible.midY - totalHeight / 2),
            width: totalWidth,
            height: totalHeight
        )
        frameBeforeSidebarOpen = nil
        frameAfterSidebarOpen = nil
        // A zoomed (green-button / title-bar double-click) window ignores a
        // regular resize until it is un-zoomed.
        if window.isZoomed {
            window.zoom(nil)
        }
        window.setFrame(frame, display: true, animate: animated)
        window.saveFrame(usingName: Self.windowFrameAutosaveName)
        UserDefaults.standard.set(true, forKey: Keys.sidebarUsesWindowSpace)
    }

    private func applyCompactPiPFrame(animated: Bool) {
        guard isCompactPiP, let window = resolvedMainWindow() else { return }
        let screen = window.screen ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let margin: CGFloat = 20
        let maxWidth = max(visible.width - margin * 2, 320)
        let maxHeight = max(visible.height - margin * 2, 240)
        let desired = pipSizePreset.size
        let size = NSSize(width: min(desired.width, maxWidth), height: min(desired.height, maxHeight))
        let pipFrame = NSRect(
            x: visible.maxX - size.width - margin,
            y: visible.maxY - size.height - margin,
            width: size.width,
            height: size.height
        )
        window.setFrame(pipFrame, display: true, animate: animated)
    }

    // MARK: - Configurable global hotkey

    private func persistHotKey() {
        if let data = try? JSONEncoder().encode(hotKey) {
            UserDefaults.standard.set(data, forKey: Keys.hotKeyShortcut)
        }
    }

    func toggleHotKeyRecording() {
        if isRecordingHotKey {
            stopHotKeyRecording()
        } else {
            startHotKeyRecording()
        }
    }

    private func startHotKeyRecording() {
        stopHotKeyRecording()
        isRecordingHotKey = true
        hotKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self else { return event }
            // Escape (without a primary modifier) cancels recording.
            let primaryFlags = event.modifierFlags.intersection([.command, .option, .control])
            if event.keyCode == UInt16(kVK_Escape), primaryFlags.isEmpty {
                self.stopHotKeyRecording()
                return nil
            }
            if let shortcut = HotKeyShortcut.from(event: event) {
                self.stopHotKeyRecording()
                self.hotKeyRegistrationFailed = false
                self.hotKey = shortcut
            } else {
                NSSound.beep()
            }
            return nil
        }
    }

    func stopHotKeyRecording() {
        if let monitor = hotKeyMonitor {
            NSEvent.removeMonitor(monitor)
            hotKeyMonitor = nil
        }
        isRecordingHotKey = false
    }

    func requestNotificationPermission() {
        // Guard against running outside a proper .app bundle
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    private func sendLocalNotification(title: String, body: String) {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: "colonydesk-title-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    // MARK: - Zoom helpers
    func zoomIn() { zoomLevel = min(round((zoomLevel + 0.1) * 10) / 10, 2.0) }
    func zoomOut() { zoomLevel = max(round((zoomLevel - 0.1) * 10) / 10, 0.5) }
    func resetZoom() { zoomLevel = 1.0 }

    // MARK: - Session timer
    var formattedTimer: String {
        let h = elapsedSeconds / 3600
        let m = (elapsedSeconds % 3600) / 60
        let s = elapsedSeconds % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    func toggleTimer() {
        if isTimerRunning {
            timer?.invalidate()
            timer = nil
            isTimerRunning = false
        } else {
            isTimerRunning = true
            timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.elapsedSeconds += 1
                }
            }
        }
    }

    func resetTimer() {
        timer?.invalidate()
        timer = nil
        isTimerRunning = false
        elapsedSeconds = 0
    }

    func openInDefaultBrowser() {
        guard ColonyDeskURLPolicy.isExternalWebURL(currentURL) else { return }
        NSWorkspace.shared.open(currentURL)
    }
}
