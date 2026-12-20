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
    /// The window size ColonyDesk uses on a fresh install (and when resetting the window).
    static let defaultWindowSize = NSSize(width: 1200, height: 820)
    private static let defaultWindowMargin: CGFloat = 8
    private static let windowFrameAutosaveName = "ColonyDeskMainWindow"

    private enum Keys {
        static let zoomLevel = "zoomLevel"
        static let alwaysOnTop = "alwaysOnTop"
        static let windowOpacity = "windowOpacity"
        static let warmTint = "warmTint"
        static let isMuted = "isMuted"
        static let volume = "volume"
        static let preventAppNap = "preventAppNap"
        static let turnAlertsEnabled = "turnAlertsEnabled"
        static let voiceChatEnabled = "voiceChatEnabled"
        static let scratchpad = "scratchpad"
        static let showSidebar = "showSidebar"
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
            UserDefaults.standard.set(alwaysOnTop, forKey: Keys.alwaysOnTop)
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
            onAudioChanged?(isMuted, volume)
        }
    }
    @Published var volume: Double {
        didSet {
            UserDefaults.standard.set(volume, forKey: Keys.volume)
            onAudioChanged?(isMuted, volume)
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
    @Published var showSidebar: Bool {
        didSet { UserDefaults.standard.set(showSidebar, forKey: Keys.showSidebar) }
    }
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
    var onOpenMainWindow: (() -> Void)?
    var onReload: (() -> Void)?
    var onGoBack: (() -> Void)?
    var onGoForward: (() -> Void)?
    var onGoHome: (() -> Void)?
    var onAudioChanged: ((Bool, Double) -> Void)?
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
        self.mainWindow = window
        window.setFrameAutosaveName(Self.windowFrameAutosaveName)
        window.titlebarAppearsTransparent = false
        window.isReleasedWhenClosed = false
        applyWindowProperties()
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
            if showSidebar { showSidebar = false }
            alwaysOnTop = true
            isCompactPiP = true
            applyCompactPiPFrame(animated: true)
        } else {
            exitCompactPiP(restoringPreviousFrame: true)
        }
    }

    /// Leaves Corner PiP mode. When `restoringPreviousFrame` is false the caller is
    /// about to apply a different frame (e.g. the default window size).
    private func exitCompactPiP(restoringPreviousFrame: Bool) {
        guard isCompactPiP else { return }
        isCompactPiP = false
        if let prevTop = savedAlwaysOnTopBeforePiP {
            alwaysOnTop = prevTop
        }
        if let prevSidebar = savedShowSidebarBeforePiP {
            showSidebar = prevSidebar
        }
        if restoringPreviousFrame,
           let prevFrame = savedNormalFrame,
           let window = resolvedMainWindow() {
            window.setFrame(prevFrame, display: true, animate: true)
        }
        savedNormalFrame = nil
        savedAlwaysOnTopBeforePiP = nil
        savedShowSidebarBeforePiP = nil
    }

    /// Returns the window to ColonyDesk's default size (1200×820), centered on the
    /// screen it is currently on and clamped to that screen's visible area. Also
    /// leaves Corner PiP and Full Screen first so the frame change sticks.
    func resetWindowToDefaultSize() {
        guard let window = resolvedMainWindow() else { return }
        showWindow()

        if isCompactPiP {
            exitCompactPiP(restoringPreviousFrame: false)
        }

        if window.styleMask.contains(.fullScreen) {
            resetAfterFullScreenExit = true
            if fullScreenExitObserver == nil {
                fullScreenExitObserver = NotificationCenter.default.addObserver(
                    forName: NSWindow.didExitFullScreenNotification,
                    object: window,
                    queue: .main
                ) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        guard let self, self.resetAfterFullScreenExit,
                              let win = self.resolvedMainWindow() else { return }
                        self.resetAfterFullScreenExit = false
                        if let observer = self.fullScreenExitObserver {
                            NotificationCenter.default.removeObserver(observer)
                            self.fullScreenExitObserver = nil
                        }
                        self.applyDefaultWindowFrame(to: win, animated: true)
                    }
                }
            }
            window.toggleFullScreen(nil)
            return
        }

        applyDefaultWindowFrame(to: window, animated: true)
    }

    private func applyDefaultWindowFrame(to window: NSWindow, animated: Bool) {
        let screen = window.screen ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let margin = Self.defaultWindowMargin
        let maxWidth = max(visible.width - margin * 2, 480)
        let maxHeight = max(visible.height - margin * 2, 340)
        let size = NSSize(
            width: min(Self.defaultWindowSize.width, maxWidth),
            height: min(Self.defaultWindowSize.height, maxHeight)
        )
        let frame = NSRect(
            x: round(visible.midX - size.width / 2),
            y: round(visible.midY - size.height / 2),
            width: size.width,
            height: size.height
        )
        // A zoomed (green-button / title-bar double-click) window ignores a
        // regular resize until it is un-zoomed.
        if window.isZoomed {
            window.zoom(nil)
        }
        window.setFrame(frame, display: true, animate: animated)
        window.saveFrame(usingName: Self.windowFrameAutosaveName)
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
        NSWorkspace.shared.open(currentURL)
    }
}
