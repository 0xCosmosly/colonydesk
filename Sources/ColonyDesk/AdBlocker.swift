import Foundation
import WebKit

/// Ad blocking that is compiled into, and enabled only for, the separate
/// "ColonyDesk Private" build. `build_app.sh --private` sets the
/// `ColonyDeskPrivateBuild` Info.plist flag; the normal build never enables this.
enum AdBlocker {
    static let privateBuildInfoKey = "ColonyDeskPrivateBuild"

    static var isEnabled: Bool {
        Bundle.main.object(forInfoDictionaryKey: privateBuildInfoKey) as? Bool == true
    }

    private static let ruleListIdentifier = "ColonyDeskPrivateAds-v2"

    /// Injected at document start before Colonist's scripts run. Colonist marks
    /// itself as ad-blocked when `window.adsAreGreat` is missing, so satisfy that
    /// check, and defuse the third-party ad-block detector callback that would
    /// otherwise pop a non-dismissible warning.
    static let startupScriptSource = #"""
    (function() {
        window.adsAreGreat = true;
        window.isAdBlockActive = false;
        try {
            var queue = Array.isArray(window.adblockDetector) ? window.adblockDetector : [];
            queue.push = function() { return queue.length; };
            window.adblockDetector = queue;
        } catch (_) {}
        window.adbDetector = window.adbDetector || { init: function() {}, alert: function() {} };

        // Private build only: Colonist lays out the in-game canvas as if the two
        // 165 px side-ad columns were visible. The wrapper hides those ads, so
        // run Colonist's own resize layout through its ad-free page-width path
        // (the same path used while fullscreen) whenever a game is on screen.
        // This makes the canvas and HUD extend out and fill the window instead
        // of leaving blank side columns. The fullscreen getter is only overridden
        // during layout, so the page otherwise sees normal fullscreen state.
        var isTopFrame = false;
        try { isTopFrame = window.top === window; } catch (_) { isTopFrame = false; }
        if (!isTopFrame) return;

        var nativeFullscreenGetter = null;
        try {
            var fullscreenDescriptor = Object.getOwnPropertyDescriptor(Document.prototype, "fullscreenElement");
            if (fullscreenDescriptor && fullscreenDescriptor.get) {
                nativeFullscreenGetter = fullscreenDescriptor.get;
            }
        } catch (_) {}

        var fullBleed = false;
        var fullBleedOverrideInstalled = false;
        try {
            Object.defineProperty(document, "fullscreenElement", {
                configurable: true,
                get: function() {
                    if (fullBleed) return document.documentElement;
                    return nativeFullscreenGetter ? nativeFullscreenGetter.call(document) : null;
                }
            });
            fullBleedOverrideInstalled = true;
        } catch (_) {}
        if (!fullBleedOverrideInstalled) return;

        // Registered before any page script, so it switches layout mode before
        // Colonist's own window resize handler runs.
        window.addEventListener("resize", function() {
            if (!document.getElementById("ui-game")) return;
            fullBleed = true;
            setTimeout(function() { fullBleed = false; }, 0);
        });

        var refittedGame = null;
        function refitGameIfNeeded() {
            var game = document.getElementById("ui-game");
            if (!game) {
                refittedGame = null;
                return;
            }
            if (refittedGame === game) return;
            refittedGame = game;
            fullBleed = true;
            try {
                window.dispatchEvent(new Event("resize"));
            } finally {
                fullBleed = false;
            }
        }

        var refitScheduled = false;
        function scheduleRefitIfNeeded() {
            if (refitScheduled) return;
            var game = document.getElementById("ui-game");
            if (!game || game === refittedGame) return;
            refitScheduled = true;
            setTimeout(function() {
                refitScheduled = false;
                refitGameIfNeeded();
            }, 0);
        }

        if (document.documentElement) {
            new MutationObserver(scheduleRefitIfNeeded).observe(document.documentElement, {
                childList: true,
                subtree: true
            });
        }
    })();
    """#

    /// WebKit content blocker rules. Network rules block Colonist's VLI
    /// banner/video ads, its ad-block analytics beacon, and common ad exchanges;
    /// cosmetic rules collapse Colonist's ad slots so no blank columns or
    /// overlays remain.
    static let contentRuleListJSON = #"""
    [
      {
        "trigger": {
          "url-filter": "vlitag\\.com",
          "url-filter-is-case-sensitive": false
        },
        "action": {
          "type": "block"
        }
      },
      {
        "trigger": {
          "url-filter": "pubpowerplatform\\.io",
          "url-filter-is-case-sensitive": false
        },
        "action": {
          "type": "block"
        }
      },
      {
        "trigger": {
          "url-filter": "pocpoc\\.io",
          "url-filter-is-case-sensitive": false
        },
        "action": {
          "type": "block"
        }
      },
      {
        "trigger": {
          "url-filter": "vli-platform/adb-analytics",
          "url-filter-is-case-sensitive": false
        },
        "action": {
          "type": "block"
        }
      },
      {
        "trigger": {
          "url-filter": "doubleclick\\.net",
          "url-filter-is-case-sensitive": false
        },
        "action": {
          "type": "block"
        }
      },
      {
        "trigger": {
          "url-filter": "googlesyndication\\.com",
          "url-filter-is-case-sensitive": false
        },
        "action": {
          "type": "block"
        }
      },
      {
        "trigger": {
          "url-filter": "googletagservices\\.com",
          "url-filter-is-case-sensitive": false
        },
        "action": {
          "type": "block"
        }
      },
      {
        "trigger": {
          "url-filter": "googleadservices\\.com",
          "url-filter-is-case-sensitive": false
        },
        "action": {
          "type": "block"
        }
      },
      {
        "trigger": {
          "url-filter": "fundingchoicesmessages\\.google\\.com",
          "url-filter-is-case-sensitive": false
        },
        "action": {
          "type": "block"
        }
      },
      {
        "trigger": {
          "url-filter": "adservice\\.google\\.",
          "url-filter-is-case-sensitive": false
        },
        "action": {
          "type": "block"
        }
      },
      {
        "trigger": {
          "url-filter": "afs\\.googleusercontent\\.com",
          "url-filter-is-case-sensitive": false
        },
        "action": {
          "type": "block"
        }
      },
      {
        "trigger": {
          "url-filter": "imasdk\\.googleapis\\.com",
          "url-filter-is-case-sensitive": false
        },
        "action": {
          "type": "block"
        }
      },
      {
        "trigger": {
          "url-filter": "amazon-adsystem\\.com",
          "url-filter-is-case-sensitive": false
        },
        "action": {
          "type": "block"
        }
      },
      {
        "trigger": {
          "url-filter": "adnxs\\.com",
          "url-filter-is-case-sensitive": false
        },
        "action": {
          "type": "block"
        }
      },
      {
        "trigger": {
          "url-filter": "pubmatic\\.com",
          "url-filter-is-case-sensitive": false
        },
        "action": {
          "type": "block"
        }
      },
      {
        "trigger": {
          "url-filter": "rubiconproject\\.com",
          "url-filter-is-case-sensitive": false
        },
        "action": {
          "type": "block"
        }
      },
      {
        "trigger": {
          "url-filter": "openx\\.net",
          "url-filter-is-case-sensitive": false
        },
        "action": {
          "type": "block"
        }
      },
      {
        "trigger": {
          "url-filter": "openxcdn\\.net",
          "url-filter-is-case-sensitive": false
        },
        "action": {
          "type": "block"
        }
      },
      {
        "trigger": {
          "url-filter": "criteo\\.com",
          "url-filter-is-case-sensitive": false
        },
        "action": {
          "type": "block"
        }
      },
      {
        "trigger": {
          "url-filter": "creativecdn\\.com",
          "url-filter-is-case-sensitive": false
        },
        "action": {
          "type": "block"
        }
      },
      {
        "trigger": {
          "url-filter": "taboola\\.com",
          "url-filter-is-case-sensitive": false
        },
        "action": {
          "type": "block"
        }
      },
      {
        "trigger": {
          "url-filter": "outbrain\\.com",
          "url-filter-is-case-sensitive": false
        },
        "action": {
          "type": "block"
        }
      },
      {
        "trigger": {
          "url-filter": "adsafeprotected\\.com",
          "url-filter-is-case-sensitive": false
        },
        "action": {
          "type": "block"
        }
      },
      {
        "trigger": {
          "url-filter": "moatads\\.com",
          "url-filter-is-case-sensitive": false
        },
        "action": {
          "type": "block"
        }
      },
      {
        "trigger": {
          "url-filter": "quantserve\\.com",
          "url-filter-is-case-sensitive": false
        },
        "action": {
          "type": "block"
        }
      },
      {
        "trigger": {
          "url-filter": "quantcount\\.com",
          "url-filter-is-case-sensitive": false
        },
        "action": {
          "type": "block"
        }
      },
      {
        "trigger": {
          "url-filter": "scorecardresearch\\.com",
          "url-filter-is-case-sensitive": false
        },
        "action": {
          "type": "block"
        }
      },
      {
        "trigger": {
          "url-filter": "clarity\\.ms",
          "url-filter-is-case-sensitive": false
        },
        "action": {
          "type": "block"
        }
      },
      {
        "trigger": {
          "url-filter": "crwdcntrl\\.net",
          "url-filter-is-case-sensitive": false
        },
        "action": {
          "type": "block"
        }
      },
      {
        "trigger": {
          "url-filter": "id5-sync\\.com",
          "url-filter-is-case-sensitive": false
        },
        "action": {
          "type": "block"
        }
      },
      {
        "trigger": {
          "url-filter": "im-apps\\.net",
          "url-filter-is-case-sensitive": false
        },
        "action": {
          "type": "block"
        }
      },
      {
        "trigger": {
          "url-filter": ".*"
        },
        "action": {
          "type": "css-display-none",
          "selector": "#web-layout-ad-space"
        }
      },
      {
        "trigger": {
          "url-filter": ".*"
        },
        "action": {
          "type": "css-display-none",
          "selector": "#scene_homepage_ad_container"
        }
      },
      {
        "trigger": {
          "url-filter": ".*"
        },
        "action": {
          "type": "css-display-none",
          "selector": ".web-layout-ad-private"
        }
      },
      {
        "trigger": {
          "url-filter": ".*"
        },
        "action": {
          "type": "css-display-none",
          "selector": "#main_page_ad_right_top"
        }
      },
      {
        "trigger": {
          "url-filter": ".*"
        },
        "action": {
          "type": "css-display-none",
          "selector": "#main_page_ad_right_middle"
        }
      },
      {
        "trigger": {
          "url-filter": ".*"
        },
        "action": {
          "type": "css-display-none",
          "selector": "#main_page_ad_right_bottom"
        }
      },
      {
        "trigger": {
          "url-filter": ".*"
        },
        "action": {
          "type": "css-display-none",
          "selector": "#in_game_ad_left"
        }
      },
      {
        "trigger": {
          "url-filter": ".*"
        },
        "action": {
          "type": "css-display-none",
          "selector": "#in_game_ad_right"
        }
      },
      {
        "trigger": {
          "url-filter": ".*"
        },
        "action": {
          "type": "css-display-none",
          "selector": "#in_game_ad_bottom"
        }
      },
      {
        "trigger": {
          "url-filter": ".*"
        },
        "action": {
          "type": "css-display-none",
          "selector": "#in_game_ad_left_slot"
        }
      },
      {
        "trigger": {
          "url-filter": ".*"
        },
        "action": {
          "type": "css-display-none",
          "selector": "#in_game_ad_right_slot"
        }
      },
      {
        "trigger": {
          "url-filter": ".*"
        },
        "action": {
          "type": "css-display-none",
          "selector": "#in_game_ad_bottom_slot"
        }
      },
      {
        "trigger": {
          "url-filter": ".*"
        },
        "action": {
          "type": "css-display-none",
          "selector": "#preroll"
        }
      },
      {
        "trigger": {
          "url-filter": ".*"
        },
        "action": {
          "type": "css-display-none",
          "selector": ".adsbyvli"
        }
      },
      {
        "trigger": {
          "url-filter": ".*"
        },
        "action": {
          "type": "css-display-none",
          "selector": "[data-ad-slot]"
        }
      },
      {
        "trigger": {
          "url-filter": ".*"
        },
        "action": {
          "type": "css-display-none",
          "selector": "ins.adsbygoogle"
        }
      },
      {
        "trigger": {
          "url-filter": ".*"
        },
        "action": {
          "type": "css-display-none",
          "selector": ".adsbygoogle"
        }
      },
      {
        "trigger": {
          "url-filter": ".*"
        },
        "action": {
          "type": "css-display-none",
          "selector": "iframe[id^=\"google_ads_iframe\"]"
        }
      },
      {
        "trigger": {
          "url-filter": ".*"
        },
        "action": {
          "type": "css-display-none",
          "selector": "iframe[name^=\"google_ads_iframe\"]"
        }
      },
      {
        "trigger": {
          "url-filter": ".*"
        },
        "action": {
          "type": "css-display-none",
          "selector": "iframe[src*=\"doubleclick.net\"]"
        }
      },
      {
        "trigger": {
          "url-filter": ".*"
        },
        "action": {
          "type": "css-display-none",
          "selector": "iframe[src*=\"googlesyndication.com\"]"
        }
      },
      {
        "trigger": {
          "url-filter": ".*"
        },
        "action": {
          "type": "css-display-none",
          "selector": "iframe[src*=\"vlitag.com\"]"
        }
      },
      {
        "trigger": {
          "url-filter": ".*"
        },
        "action": {
          "type": "css-display-none",
          "selector": "[id^=\"div-gpt-ad\"]"
        }
      }
    ]
    """#

    /// Adds the early anti-adblock-neutralizing script to the main frame and any
    /// subframes (OAuth popups reuse this configuration).
    static func addStartupScript(to controller: WKUserContentController) {
        guard isEnabled else { return }
        let script = WKUserScript(
            source: startupScriptSource,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        controller.addUserScript(script)
    }

    /// Compiles (or updates) the content rule list and hands it back on the main
    /// queue. The caller adds it to the web view's user content controller.
    static func compileRules(completion: @escaping (WKContentRuleList?) -> Void) {
        guard isEnabled else {
            DispatchQueue.main.async { completion(nil) }
            return
        }
        guard let store = WKContentRuleListStore.default() else {
            NSLog("ColonyDeskPrivate: ad-block rule store unavailable")
            DispatchQueue.main.async { completion(nil) }
            return
        }
        store.compileContentRuleList(
            forIdentifier: ruleListIdentifier,
            encodedContentRuleList: contentRuleListJSON
        ) { list, error in
            if let error {
                NSLog("ColonyDeskPrivate: ad-block rule compile failed: %@", error.localizedDescription)
            }
            DispatchQueue.main.async { completion(list) }
        }
    }
}
