import AppKit
import SwiftUI
import WebKit

struct WebViewContainer: NSViewRepresentable {
    @ObservedObject var appState: AppState

    func makeCoordinator() -> Coordinator {
        Coordinator(appState: appState)
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.preferences.javaScriptCanOpenWindowsAutomatically = true

        // Minimal audio hook so the native mute & volume slider control both
        // HTMLMediaElement and Web Audio API output cleanly.
        let muteScriptSource = """
        (function() {
            if (window.__colonyDeskAudioHooked) return;
            window.__colonyDeskAudioHooked = true;
            window.__colonyDeskMuted = false;
            window.__colonyDeskVolume = 1.0;

            const masterGains = [];
            const origConnect = AudioNode.prototype.connect;
            const origMediaPlay = HTMLMediaElement.prototype.play;

            function effectiveGain() {
                return window.__colonyDeskMuted ? 0 : window.__colonyDeskVolume;
            }

            function ensureMasterGain(ctx) {
                if (!ctx.__colonyDeskGain) {
                    const g = ctx.createGain();
                    g.gain.value = effectiveGain();
                    origConnect.call(g, ctx.destination);
                    ctx.__colonyDeskGain = g;
                    masterGains.push(g);
                }
                return ctx.__colonyDeskGain;
            }

            AudioNode.prototype.connect = function(dest, ...rest) {
                try {
                    if (dest && this.context && dest === this.context.destination && this !== this.context.__colonyDeskGain) {
                        return origConnect.call(this, ensureMasterGain(this.context), ...rest);
                    }
                } catch (_) {}
                return origConnect.call(this, dest, ...rest);
            };

            HTMLMediaElement.prototype.play = function() {
                this.muted = window.__colonyDeskMuted;
                this.volume = Math.max(0, Math.min(1, window.__colonyDeskVolume));
                return origMediaPlay.apply(this, arguments);
            };

            window.__colonyDeskSetAudio = function(muted, volume) {
                window.__colonyDeskMuted = !!muted;
                window.__colonyDeskVolume = Math.max(0, Math.min(1, Number(volume)));
                const gainVal = effectiveGain();
                for (const g of masterGains) {
                    try { g.gain.value = gainVal; } catch (_) {}
                }
                document.querySelectorAll('audio, video').forEach(el => {
                    try {
                        el.muted = window.__colonyDeskMuted;
                        el.volume = window.__colonyDeskVolume;
                    } catch (_) {}
                });
            };
        })();
        """

        let userScript = WKUserScript(
            source: muteScriptSource,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )

        // macOS 26+ shows the "find devices on local networks" privacy alert whenever
        // a page uses RTCPeerConnection (WebRTC mDNS candidates broadcast on the LAN).
        // WKWebView's own page traffic is exempt. WebRTC is disabled by default to keep
        // that prompt away; opting into voice chat in the Companion Panel skips this
        // guard and reloads the page so Colonist's voice chat can connect.
        let noLocalNetworkPromptScript = WKUserScript(
            source: Self.noLocalNetworkPromptScriptSource,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )

        // Turn monitor: reads Colonist's on-page action prompt and reports when the
        // local player is the one who must act. Colonist only blinks the browser tab
        // title for hidden multiplayer tabs (never in bot games), so the on-page
        // prompt is the reliable signal while the window is visible/unfocused.
        let turnScript = WKUserScript(
            source: Self.turnMonitorScriptSource,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        )
        config.userContentController.add(WeakScriptMessageHandler(context.coordinator), name: Self.turnMessageName)

        // Rebuild the document-start scripts when the voice chat preference changes,
        // then reload so the new WebRTC setting takes effect on the current page.
        context.coordinator.applyVoiceChatScripts = { voiceChatEnabled in
            let controller = config.userContentController
            controller.removeAllUserScripts()
            controller.addUserScript(userScript)
            if !voiceChatEnabled {
                controller.addUserScript(noLocalNetworkPromptScript)
            }
            controller.addUserScript(turnScript)
            // Private build only: neutralize Colonist's ad-block check/detector early.
            AdBlocker.addStartupScript(to: controller)
        }
        context.coordinator.applyVoiceChatScripts?(appState.voiceChatEnabled)
        context.coordinator.lastVoiceChatEnabled = appState.voiceChatEnabled

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.pageZoom = appState.zoomLevel
        webView.customUserAgent = Self.safariUserAgent()

        context.coordinator.attach(webView)

        let loadHome: () -> Void = {
            _ = webView.load(URLRequest(url: AppState.homeURL))
        }
        if AdBlocker.isEnabled {
            // Compile/attach the content blocker rules before the first load so
            // no ad requests slip through during startup.
            let controller = config.userContentController
            AdBlocker.compileRules { ruleList in
                if let ruleList {
                    controller.add(ruleList)
                }
                loadHome()
            }
        } else {
            loadHome()
        }

        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        if abs(webView.pageZoom - appState.zoomLevel) > 0.001 {
            webView.pageZoom = appState.zoomLevel
        }
        if context.coordinator.lastVoiceChatEnabled != appState.voiceChatEnabled {
            context.coordinator.lastVoiceChatEnabled = appState.voiceChatEnabled
            context.coordinator.applyVoiceChatScripts?(appState.voiceChatEnabled)
            webView.reload()
        }
    }

    /// Removes the WebRTC peer-connection constructors before any page script runs.
    /// On macOS 26+ any RTCPeerConnection triggers the Local Network privacy prompt
    /// because WebRTC broadcasts mDNS ICE candidates; disabling it prevents the
    /// prompt without affecting ColonyDesk's page traffic (WKWebView is exempt).
    static let noLocalNetworkPromptScriptSource = """
    (function() {
        try {
            Object.defineProperty(window, "RTCPeerConnection", { value: undefined, configurable: false, writable: false });
            Object.defineProperty(window, "webkitRTCPeerConnection", { value: undefined, configurable: false, writable: false });
        } catch (_) {
            try {
                window.RTCPeerConnection = undefined;
                window.webkitRTCPeerConnection = undefined;
            } catch (_) {}
        }
    })();
    """

    static let turnMessageName = "colonyDeskTurn"

    /// Runs once per main-frame load. The on-page prompt lives in
    /// `.messageContainer-*` inside the action bar. Local-player prompts are plain
    /// text ("Your Turn", "Place Settlement", "Answer Trade", …) while prompts for
    /// other players wrap the player name in a `<span>` ("Alice's Turn",
    /// "Alice is Placing Settlement") or say "Waiting for others…". A handful of
    /// non-action states are also plain text and are ignored explicitly.
    static let turnMonitorScriptSource = """
    (function() {
        if (window.__colonyDeskTurnMonitor) return;
        window.__colonyDeskTurnMonitor = true;

        var lastNeeded = null;
        var lastReason = "";
        var ignoreTexts = {
            "game end": true,
            "game setting up": true,
            "waiting for others...": true,
            "players answering trade": true,
            "other players discarding": true,
            "players selecting resource": true,
            "players selecting card": true,
            "other players selecting resources": true,
            "connected to game": true,
            "paused": true,
            "game paused": true
        };

        function readActionNeeded() {
            var scope = document.querySelector('[class*="actionButtonContainer-"]') || document;
            var el = scope.querySelector('[class*="messageContainer-"]');
            if (!el) return { needed: false, reason: "" };
            var text = (el.innerText || el.textContent || "").trim().replace(/\\s+/g, " ");
            if (!text) return { needed: false, reason: "" };
            if (el.children.length > 0) return { needed: false, reason: "" };
            if (ignoreTexts[text.toLowerCase()]) return { needed: false, reason: "" };
            return { needed: true, reason: text };
        }

        function evaluate() {
            var state = readActionNeeded();
            lastReason = state.reason;
            if (state.needed !== lastNeeded) {
                lastNeeded = state.needed;
                try {
                    window.webkit.messageHandlers.colonyDeskTurn.postMessage({ actionNeeded: lastNeeded, reason: lastReason });
                } catch (_) {}
            }
        }

        window.__colonyDeskTurnQuery = function() {
            return { actionNeeded: lastNeeded === true, reason: lastReason };
        };

        setInterval(evaluate, 400);
        evaluate();
    })();
    """

    private static func safariUserAgent() -> String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        // Safari freezes the OS token to 10_15_7 on macOS and includes Version/ + Safari/
        // so OAuth providers (e.g. Google Sign-In) treat it as standard Safari rather than
        // blocking it with disallowed_useragent.
        return "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(os.majorVersion).\(os.minorVersion) Safari/605.1.15"
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, NSWindowDelegate, WKScriptMessageHandler {
        let appState: AppState
        weak var webView: WKWebView?
        var applyVoiceChatScripts: ((Bool) -> Void)?
        var lastVoiceChatEnabled: Bool?
        private var popupWindows: [NSWindow] = []
        private var observations: [NSKeyValueObservation] = []

        private static let allowedInAppHostSuffixes = [
            "colonist.io",
            "challenges.cloudflare.com",
            "cloudflare.com"
        ]

        private static let authHostSuffixes = [
            "accounts.google.com",
            "google.com",
            "gstatic.com",
            "appleid.apple.com",
            "discord.com",
            "facebook.com",
            "firebaseapp.com"
        ]

        init(appState: AppState) {
            self.appState = appState
        }

        func attach(_ webView: WKWebView) {
            self.webView = webView

            appState.onReload = { [weak webView] in
                webView?.reload()
            }
            appState.onGoBack = { [weak webView] in
                if webView?.canGoBack == true { webView?.goBack() }
            }
            appState.onGoForward = { [weak webView] in
                if webView?.canGoForward == true { webView?.goForward() }
            }
            appState.onGoHome = { [weak webView] in
                webView?.load(URLRequest(url: AppState.homeURL))
            }
            appState.onAudioChanged = { [weak self] muted, volume in
                self?.applyAudio(muted: muted, volume: volume)
            }
            appState.onClearSiteData = { [weak self] in
                self?.clearSiteData()
            }
            appState.onAppResignedActive = { [weak self] in
                self?.refreshTurnStateFromPage()
            }

            observations = [
                webView.observe(\.title, options: [.new]) { [weak self] view, _ in
                    Task { @MainActor [weak self] in
                        if let title = view.title {
                            self?.appState.handleTitleChange(title)
                        }
                    }
                },
                webView.observe(\.url, options: [.new]) { [weak self] view, _ in
                    Task { @MainActor [weak self] in
                        if let url = view.url {
                            self?.appState.currentURL = url
                        }
                    }
                },
                webView.observe(\.isLoading, options: [.new]) { [weak self] view, _ in
                    Task { @MainActor [weak self] in
                        self?.appState.isLoading = view.isLoading
                    }
                },
                webView.observe(\.canGoBack, options: [.new]) { [weak self] view, _ in
                    Task { @MainActor [weak self] in
                        self?.appState.canGoBack = view.canGoBack
                    }
                },
                webView.observe(\.canGoForward, options: [.new]) { [weak self] view, _ in
                    Task { @MainActor [weak self] in
                        self?.appState.canGoForward = view.canGoForward
                    }
                }
            ]
        }

        private func applyAudio(muted: Bool, volume: Double) {
            let clamped = min(max(volume, 0.0), 1.0)
            let js = String(
                format: "window.__colonyDeskSetAudio && window.__colonyDeskSetAudio(%@, %.3f);",
                muted ? "true" : "false",
                clamped
            )
            webView?.evaluateJavaScript(js, completionHandler: nil)
        }

        private func clearSiteData() {
            let alert = NSAlert()
            alert.messageText = "Sign Out & Clear Site Data?"
            alert.informativeText = "This clears saved cookies, login sessions, and cache inside ColonyDesk (including Google sign-in), then reloads colonist.io."
            alert.alertStyle = .warning
            alert.addButton(withTitle: "Clear & Reload")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }

            let store = WKWebsiteDataStore.default()
            let types = WKWebsiteDataStore.allWebsiteDataTypes()
            store.fetchDataRecords(ofTypes: types) { [weak self] records in
                store.removeData(ofTypes: types, for: records) {
                    Task { @MainActor [weak self] in
                        self?.appState.clearUnreadAlert()
                        self?.webView?.load(URLRequest(url: AppState.homeURL))
                    }
                }
            }
        }

        private func isInAppURL(_ url: URL) -> Bool {
            guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
                return url.scheme?.lowercased() == "about"
            }
            guard let host = url.host?.lowercased() else { return false }
            return Self.allowedInAppHostSuffixes.contains { suffix in
                host == suffix || host.hasSuffix(".\(suffix)")
            }
        }

        private func isAuthURL(_ url: URL) -> Bool {
            guard let host = url.host?.lowercased() else { return false }
            return Self.authHostSuffixes.contains { suffix in
                host == suffix || host.hasSuffix(".\(suffix)")
            }
        }

        // MARK: - WKNavigationDelegate
        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.allow)
                return
            }

            // Always allow subframes (e.g., Cloudflare Turnstile / OAuth iframes)
            if let frame = navigationAction.targetFrame, !frame.isMainFrame {
                decisionHandler(.allow)
                return
            }

            // Same-site, Cloudflare, and OAuth flows stay inside the app so cookies
            // and window.opener postMessage complete back into ColonyDesk.
            if isInAppURL(url) || isAuthURL(url) {
                decisionHandler(.allow)
                return
            }

            // Any other external link clicked by the user opens in the default browser
            if navigationAction.navigationType == .linkActivated {
                NSWorkspace.shared.open(url)
                decisionHandler(.cancel)
                return
            }

            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            applyAudio(muted: appState.isMuted, volume: appState.volume)
            refreshTurnStateFromPage()
        }

        // MARK: - Turn monitor messages

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == WebViewContainer.turnMessageName,
                  let body = message.body as? [String: Any] else { return }
            let needed = body["actionNeeded"] as? Bool ?? false
            let reason = body["reason"] as? String ?? ""
            Task { @MainActor [weak self] in
                self?.appState.handleTurnMonitorSignal(actionNeeded: needed, reason: reason)
            }
        }

        /// Re-reads the page monitor's current state (used when the app loses focus and
        /// after page loads) so an action prompt that predates the focus change still alerts.
        func refreshTurnStateFromPage() {
            let js = "window.__colonyDeskTurnQuery ? JSON.stringify(window.__colonyDeskTurnQuery()) : ''"
            webView?.evaluateJavaScript(js) { [weak self] result, _ in
                guard let raw = result as? String,
                      let data = raw.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
                let needed = obj["actionNeeded"] as? Bool ?? false
                let reason = obj["reason"] as? String ?? ""
                Task { @MainActor [weak self] in
                    self?.appState.handleTurnMonitorSignal(actionNeeded: needed, reason: reason)
                }
            }
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            webView.reload()
        }

        // MARK: - WKUIDelegate (Popups & JS dialogs)
        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if let url = navigationAction.request.url,
               !isInAppURL(url),
               !isAuthURL(url),
               url.scheme?.lowercased() != "about" {
                NSWorkspace.shared.open(url)
                return nil
            }

            let popupWebView = WKWebView(frame: .zero, configuration: configuration)
            popupWebView.navigationDelegate = self
            popupWebView.uiDelegate = self
            popupWebView.customUserAgent = WebViewContainer.safariUserAgent()

            let width = windowFeatures.width?.doubleValue ?? 540
            let height = windowFeatures.height?.doubleValue ?? 680
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: max(width, 460), height: max(height, 560)),
                styleMask: [.titled, .closable, .resizable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            window.identifier = NSUserInterfaceItemIdentifier("ColonyDeskPopupWindow")
            window.contentView = popupWebView
            window.title = "Sign In — ColonyDesk"
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            window.makeKeyAndOrderFront(nil)
            popupWindows.append(window)

            return popupWebView
        }

        func webViewDidClose(_ webView: WKWebView) {
            if let win = popupWindows.first(where: { $0.contentView === webView }) {
                win.close()
            }
        }

        func windowWillClose(_ notification: Notification) {
            guard let win = notification.object as? NSWindow else { return }
            popupWindows.removeAll { $0 === win }
            // Ensure the main ColonyDesk window comes right back to focus after login popup closes
            DispatchQueue.main.async { [weak self] in
                self?.appState.showWindow()
            }
        }

        func webView(
            _ webView: WKWebView,
            runJavaScriptAlertPanelWithMessage message: String,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping () -> Void
        ) {
            let alert = NSAlert()
            alert.messageText = message
            alert.addButton(withTitle: "OK")
            alert.runModal()
            completionHandler()
        }

        func webView(
            _ webView: WKWebView,
            runJavaScriptConfirmPanelWithMessage message: String,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping (Bool) -> Void
        ) {
            let alert = NSAlert()
            alert.messageText = message
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Cancel")
            completionHandler(alert.runModal() == .alertFirstButtonReturn)
        }

        func webView(
            _ webView: WKWebView,
            runJavaScriptTextInputPanelWithPrompt prompt: String,
            defaultText: String?,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping (String?) -> Void
        ) {
            let alert = NSAlert()
            alert.messageText = prompt
            let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
            input.stringValue = defaultText ?? ""
            alert.accessoryView = input
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Cancel")
            if alert.runModal() == .alertFirstButtonReturn {
                completionHandler(input.stringValue)
            } else {
                completionHandler(nil)
            }
        }
    }
}

/// Breaks the retain cycle WKUserContentController would otherwise create with the Coordinator.
private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var target: WKScriptMessageHandler?

    init(_ target: WKScriptMessageHandler) {
        self.target = target
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}
