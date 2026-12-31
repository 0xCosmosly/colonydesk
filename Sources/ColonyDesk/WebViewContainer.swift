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

        // Rebuild the injected scripts so frames loaded after a setting changes start
        // with the current voice-chat and audio state. The audio hook also broadcasts
        // changes to already-loaded frames (including ad iframes).
        let rebuildUserScripts: (Bool, Bool, Double, Bool) -> Void = { voiceChatEnabled, muted, volume, muteEmbedded in
            let controller = config.userContentController
            controller.removeAllUserScripts()
            controller.addUserScript(WKUserScript(
                source: Self.audioHookScriptSource(muted: muted, volume: volume, muteEmbedded: muteEmbedded),
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false
            ))
            if !voiceChatEnabled {
                controller.addUserScript(noLocalNetworkPromptScript)
            }
            controller.addUserScript(turnScript)
            // Private build only: neutralize Colonist's ad-block check/detector early.
            AdBlocker.addStartupScript(to: controller)
        }
        context.coordinator.rebuildUserScripts = rebuildUserScripts
        rebuildUserScripts(appState.voiceChatEnabled, appState.isMuted, appState.volume, appState.muteEmbeddedAudio)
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
            context.coordinator.rebuildUserScripts?(appState.voiceChatEnabled, appState.isMuted, appState.volume, appState.muteEmbeddedAudio)
            webView.reload()
        }
    }

    /// Audio hook injected into every frame (main page + iframes). The native mute
    /// and volume controls apply through a master gain for Web Audio, `muted`/`volume`
    /// for HTML media, and postMessage fan-out so ad iframes are covered too. When
    /// embedded-audio mute is on (the default), every child frame starts muted, no
    /// matter its origin, and ad media in the main page is muted as well. Embedded
    /// frames are paused and silenced whenever their iframe is offscreen or hidden,
    /// including after a window resize.
    static func audioHookScriptSource(muted: Bool, volume: Double, muteEmbedded: Bool = true) -> String {
        let initialMuted = muted ? "true" : "false"
        let initialVolume = String(format: "%.3f", min(max(volume, 0.0), 1.0))
        let initialMuteEmbedded = muteEmbedded ? "true" : "false"
        return """
        (function() {
            if (window.__colonyDeskAudioHooked) return;
            window.__colonyDeskAudioHooked = true;

            var isTopFrame = false;
            try { isTopFrame = (window.top === window); } catch (_) { isTopFrame = false; }

            window.__colonyDeskMuted = \(initialMuted);
            window.__colonyDeskVolume = \(initialVolume);
            window.__colonyDeskMuteEmbedded = \(initialMuteEmbedded);
            window.__colonyDeskEmbeddedMuted = (!isTopFrame && \(initialMuteEmbedded));
            window.__colonyDeskFrameHidden = false;

            var masterGains = [];
            var trackedMedia = new Set();
            var origConnect = AudioNode.prototype.connect;
            var origMediaPlay = HTMLMediaElement.prototype.play;

            function clampVolume(v) {
                var n = Number(v);
                if (!isFinite(n)) return 1.0;
                return Math.max(0, Math.min(1, n));
            }

            function audioMuted() {
                return window.__colonyDeskMuted || window.__colonyDeskFrameHidden || window.__colonyDeskEmbeddedMuted;
            }

            function effectiveGain() {
                return audioMuted() ? 0 : clampVolume(window.__colonyDeskVolume);
            }

            function ensureMasterGain(ctx) {
                if (!ctx.__colonyDeskGain) {
                    var g = ctx.createGain();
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

            function frameShouldBeEmbeddedMuted(el) {
                // With embedded-audio mute on (the default), every child frame is
                // muted regardless of origin so ad iframes, sandboxed frames and
                // same-origin wrappers are all covered.
                if (window.__colonyDeskEmbeddedMuted) return true;
                if (!window.__colonyDeskMuteEmbedded) return false;
                return true;
            }

            function isAdMedia(el) {
                if (!el || !window.__colonyDeskMuteEmbedded) return false;
                try {
                    return !!(el.closest && el.closest(
                        "#in_game_ad_left, #in_game_ad_right, #in_game_ad_bottom, " +
                        ".adsbyvli, [id^='google_ads_iframe'], [id^='main_page_ad'], " +
                        ".web-layout-ad-space, [id*='_ad_'], [id$='_ad'], [id*='ad_slot'], " +
                        "[id*='ad-banner'], [class^='ad-'], [class*=' ad-'], [class*='_ad_'], " +
                        "[class*='ad_slot'], [class*='ad-banner'], [class*='advert'], " +
                        "[class*='homepage_ad'], [class*='homepage_colonist_ad'], " +
                        "[class*='scene_homepage_ad'], [data-ad]"
                    ));
                } catch (_) {
                    return false;
                }
            }

            function mediaShouldBeMuted(el) {
                return audioMuted() || (isTopFrame && isAdMedia(el));
            }

            function postStateTo(target, embeddedMuted) {
                if (!target) return;
                try {
                    target.postMessage({
                        __colonyDeskAudio: "state",
                        muted: window.__colonyDeskMuted,
                        volume: clampVolume(window.__colonyDeskVolume),
                        muteEmbedded: window.__colonyDeskMuteEmbedded,
                        embeddedMuted: !!embeddedMuted
                    }, "*");
                } catch (_) {}
            }

            function postStateToElement(el) {
                if (!el) return;
                try { postStateTo(el.contentWindow, frameShouldBeEmbeddedMuted(el)); } catch (_) {}
            }

            function broadcastState() {
                var frames = document.querySelectorAll("iframe, frame");
                for (var i = 0; i < frames.length; i++) {
                    postStateToElement(frames[i]);
                }
            }

            function childFrameVisible(el) {
                if (window.__colonyDeskFrameHidden) return false;
                if (!el.isConnected) return false;
                var cs = null;
                try { cs = window.getComputedStyle(el); } catch (_) {}
                if (cs) {
                    if (cs.display === "none" || cs.visibility === "hidden" || cs.visibility === "collapse") return false;
                    if (parseFloat(cs.opacity || "1") <= 0.01) return false;
                }
                var rect;
                try { rect = el.getBoundingClientRect(); } catch (_) { return false; }
                if (rect.width < 2 || rect.height < 2) return false;
                var p = el.parentElement;
                while (p && p !== document.documentElement) {
                    var pcs = null;
                    try { pcs = window.getComputedStyle(p); } catch (_) {}
                    if (pcs && (pcs.overflow !== "visible" || pcs.overflowX !== "visible" || pcs.overflowY !== "visible" || pcs.clipPath !== "none")) {
                        var pr = p.getBoundingClientRect();
                        var nLeft = Math.max(rect.left, pr.left);
                        var nTop = Math.max(rect.top, pr.top);
                        var nRight = Math.min(rect.right, pr.right);
                        var nBottom = Math.min(rect.bottom, pr.bottom);
                        if (nRight <= nLeft || nBottom <= nTop) return false;
                        rect = { left: nLeft, top: nTop, right: nRight, bottom: nBottom, width: nRight - nLeft, height: nBottom - nTop };
                    }
                    p = p.parentElement;
                }
                var visW = Math.max(0, Math.min(rect.right, window.innerWidth) - Math.max(rect.left, 0));
                var visH = Math.max(0, Math.min(rect.bottom, window.innerHeight) - Math.max(rect.top, 0));
                var area = Math.max(1, rect.width * rect.height);
                return (visW * visH) >= area * 0.25;
            }

            function sendFrameVisibility() {
                var frames = document.querySelectorAll("iframe, frame");
                for (var i = 0; i < frames.length; i++) {
                    var el = frames[i];
                    var hidden = !childFrameVisible(el);
                    try {
                        var fw = el.contentWindow;
                        if (fw) fw.postMessage({ __colonyDeskAudio: "visibility", hidden: hidden }, "*");
                    } catch (_) {}
                }
            }

            function applyOneMedia(el) {
                if (!el) return;
                try { trackedMedia.add(el); } catch (_) {}
                try {
                    el.muted = mediaShouldBeMuted(el);
                    el.volume = window.__colonyDeskFrameHidden ? 0 : clampVolume(window.__colonyDeskVolume);
                } catch (_) {}
                if (window.__colonyDeskFrameHidden && !el.paused) {
                    try { el.pause(); } catch (_) {}
                }
            }

            function applyMediaState() {
                document.querySelectorAll("audio, video").forEach(applyOneMedia);
                trackedMedia.forEach(applyOneMedia);
                var gainVal = effectiveGain();
                for (var i = 0; i < masterGains.length; i++) {
                    try { masterGains[i].gain.value = gainVal; } catch (_) {}
                }
            }

            HTMLMediaElement.prototype.play = function() {
                try { trackedMedia.add(this); } catch (_) {}
                applyOneMedia(this);
                if (window.__colonyDeskFrameHidden) {
                    try { this.pause(); } catch (_) {}
                    try { return Promise.resolve(); } catch (_) { return undefined; }
                }
                try {
                    this.muted = mediaShouldBeMuted(this);
                    this.volume = clampVolume(window.__colonyDeskVolume);
                } catch (_) {}
                return origMediaPlay.apply(this, arguments);
            };

            function setFrameHidden(hidden) {
                var next = !!hidden;
                if (window.__colonyDeskFrameHidden === next) return;
                window.__colonyDeskFrameHidden = next;
                applyMediaState();
                sendFrameVisibility();
            }

            window.__colonyDeskSetAudio = function(muted, volume, muteEmbedded) {
                window.__colonyDeskMuted = !!muted;
                window.__colonyDeskVolume = clampVolume(volume);
                if (arguments.length >= 3) {
                    window.__colonyDeskMuteEmbedded = !!muteEmbedded;
                }
                if (isTopFrame) {
                    window.__colonyDeskEmbeddedMuted = false;
                }
                applyMediaState();
                broadcastState();
                sendFrameVisibility();
            };

            window.addEventListener("message", function(event) {
                var data = event.data;
                if (!data || typeof data !== "object") return;
                if (data.__colonyDeskAudio === "state") {
                    if (isTopFrame || event.source !== window.parent) return;
                    window.__colonyDeskMuted = !!data.muted;
                    window.__colonyDeskVolume = clampVolume(data.volume);
                    if (typeof data.muteEmbedded === "boolean") {
                        window.__colonyDeskMuteEmbedded = data.muteEmbedded;
                    }
                    window.__colonyDeskEmbeddedMuted = !!data.embeddedMuted;
                    applyMediaState();
                    broadcastState();
                    sendFrameVisibility();
                } else if (data.__colonyDeskAudio === "visibility") {
                    if (isTopFrame || event.source !== window.parent) return;
                    setFrameHidden(!!data.hidden);
                } else if (data.__colonyDeskAudio === "hello") {
                    var matched = false;
                    try {
                        var frames = document.querySelectorAll("iframe, frame");
                        for (var i = 0; i < frames.length; i++) {
                            if (frames[i].contentWindow === event.source) {
                                postStateToElement(frames[i]);
                                event.source.postMessage({ __colonyDeskAudio: "visibility", hidden: !childFrameVisible(frames[i]) }, "*");
                                matched = true;
                                break;
                            }
                        }
                    } catch (_) {}
                    if (!matched) {
                        postStateTo(event.source, window.__colonyDeskEmbeddedMuted || window.__colonyDeskMuteEmbedded);
                    }
                }
            });

            if (!isTopFrame) {
                try { window.parent.postMessage({ __colonyDeskAudio: "hello" }, "*"); } catch (_) {}
            }

            document.addEventListener("load", function(event) {
                var el = event.target;
                if (el && (el.tagName === "IFRAME" || el.tagName === "FRAME")) sendFrameVisibility();
            }, true);

            window.addEventListener("resize", function() {
                sendFrameVisibility();
                applyMediaState();
            });

            setInterval(function() {
                sendFrameVisibility();
                applyMediaState();
            }, 500);

            sendFrameVisibility();
            applyMediaState();
        })();
        """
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
        var rebuildUserScripts: ((Bool, Bool, Double, Bool) -> Void)?
        var lastVoiceChatEnabled: Bool?
        private var popupWindows: [NSWindow] = []
        private var observations: [NSKeyValueObservation] = []
        private var reloadBackoff = ReloadBackoff()

        init(appState: AppState) {
            self.appState = appState
        }

        func attach(_ webView: WKWebView) {
            self.webView = webView

            appState.onReload = { [weak self, weak webView] in
                self?.reloadBackoff.reset()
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
            appState.onAudioChanged = { [weak self] muted, volume, muteEmbedded in
                self?.applyAudio(muted: muted, volume: volume, muteEmbedded: muteEmbedded)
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

        private func applyAudio(muted: Bool, volume: Double, muteEmbedded: Bool) {
            let clamped = min(max(volume, 0.0), 1.0)
            rebuildUserScripts?(appState.voiceChatEnabled, muted, clamped, muteEmbedded)
            let js = String(
                format: "window.__colonyDeskSetAudio && window.__colonyDeskSetAudio(%@, %.3f, %@);",
                muted ? "true" : "false",
                clamped,
                muteEmbedded ? "true" : "false"
            )
            webView?.evaluateJavaScript(js, completionHandler: nil)
            // Keep any in-app sign-in popup in sync with the same mute/volume state.
            for window in popupWindows {
                if let popup = window.contentView as? WKWebView {
                    popup.evaluateJavaScript(js, completionHandler: nil)
                }
            }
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
            ColonyDeskURLPolicy.isInAppURL(url)
        }

        private func isAuthURL(_ url: URL) -> Bool {
            ColonyDeskURLPolicy.isAuthURL(url)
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
                if ColonyDeskURLPolicy.isExternalWebURL(url) {
                    NSWorkspace.shared.open(url)
                }
                decisionHandler(.cancel)
                return
            }

            decisionHandler(ColonyDeskURLPolicy.isAllowedNavigationScheme(url) ? .allow : .cancel)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            reloadBackoff.reset()
            applyAudio(muted: appState.isMuted, volume: appState.volume, muteEmbedded: appState.muteEmbeddedAudio)
            refreshTurnStateFromPage()
        }

        // MARK: - Turn monitor messages

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame,
                  message.name == WebViewContainer.turnMessageName,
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
            guard reloadBackoff.shouldReload() else {
                NSLog("[ColonyDesk] WebContent terminated repeatedly; pausing auto-reload.")
                return
            }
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
                if ColonyDeskURLPolicy.isExternalWebURL(url) {
                    NSWorkspace.shared.open(url)
                }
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

/// URL validation helpers shared by navigation, popups, and "Open in Default Browser".
enum ColonyDeskURLPolicy {
    static let allowedInAppHostSuffixes = [
        "colonist.io",
        "challenges.cloudflare.com",
        "cloudflare.com"
    ]

    static let authHostSuffixes = [
        "accounts.google.com",
        "google.com",
        "gstatic.com",
        "appleid.apple.com",
        "discord.com",
        "facebook.com",
        "firebaseapp.com"
    ]

    static func isExternalWebURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }

    static func isAllowedNavigationScheme(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https" || scheme == "about"
    }

    static func isInAppURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            return url.scheme?.lowercased() == "about"
        }
        guard let host = url.host?.lowercased() else { return false }
        return allowedInAppHostSuffixes.contains { suffix in
            host == suffix || host.hasSuffix(".\(suffix)")
        }
    }

    static func isAuthURL(_ url: URL) -> Bool {
        guard isExternalWebURL(url), let host = url.host?.lowercased() else { return false }
        return authHostSuffixes.contains { suffix in
            host == suffix || host.hasSuffix(".\(suffix)")
        }
    }
}

/// Limits automatic reloads after repeated WebContent process crashes.
struct ReloadBackoff {
    let maxTerminations: Int
    let window: TimeInterval
    private var timestamps: [Date] = []

    init(maxTerminations: Int = 3, window: TimeInterval = 60) {
        self.maxTerminations = maxTerminations
        self.window = window
    }

    mutating func shouldReload(at now: Date = Date()) -> Bool {
        timestamps = timestamps.filter { now.timeIntervalSince($0) < window }
        guard timestamps.count < maxTerminations else { return false }
        timestamps.append(now)
        return true
    }

    mutating func reset() {
        timestamps.removeAll()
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
