import XCTest
import Carbon
@testable import ColonyDesk

final class ColonyDeskTests: XCTestCase {
    // MARK: - URL Policy

    func testIsInAppURL() {
        XCTAssertTrue(ColonyDeskURLPolicy.isInAppURL(URL(string: "https://colonist.io/")!))
        XCTAssertTrue(ColonyDeskURLPolicy.isInAppURL(URL(string: "https://play.colonist.io/room")!))
        XCTAssertTrue(ColonyDeskURLPolicy.isInAppURL(URL(string: "https://challenges.cloudflare.com/turnstile")!))
        XCTAssertTrue(ColonyDeskURLPolicy.isInAppURL(URL(string: "about:blank")!))

        XCTAssertFalse(ColonyDeskURLPolicy.isInAppURL(URL(string: "https://evilcolonist.io/")!))
        XCTAssertFalse(ColonyDeskURLPolicy.isInAppURL(URL(string: "https://example.com/")!))
        XCTAssertFalse(ColonyDeskURLPolicy.isInAppURL(URL(string: "file:///etc/passwd")!))
        XCTAssertFalse(ColonyDeskURLPolicy.isInAppURL(URL(string: "ssh://colonist.io/")!))
    }

    func testIsAuthURLRequiresHTTPSOrHTTP() {
        XCTAssertTrue(ColonyDeskURLPolicy.isAuthURL(URL(string: "https://accounts.google.com/o/oauth2")!))
        XCTAssertTrue(ColonyDeskURLPolicy.isAuthURL(URL(string: "https://discord.com/login")!))
        XCTAssertTrue(ColonyDeskURLPolicy.isAuthURL(URL(string: "https://sub.firebaseapp.com/")!))

        XCTAssertFalse(ColonyDeskURLPolicy.isAuthURL(URL(string: "https://evilgoogle.com/")!))
        XCTAssertFalse(ColonyDeskURLPolicy.isAuthURL(URL(string: "ssh://google.com/shell")!))
        XCTAssertFalse(ColonyDeskURLPolicy.isAuthURL(URL(string: "file://accounts.google.com/etc/passwd")!))
        XCTAssertFalse(ColonyDeskURLPolicy.isAuthURL(URL(string: "ftp://discord.com/file")!))
    }

    func testIsExternalWebURL() {
        XCTAssertTrue(ColonyDeskURLPolicy.isExternalWebURL(URL(string: "https://example.com")!))
        XCTAssertTrue(ColonyDeskURLPolicy.isExternalWebURL(URL(string: "http://example.com/path")!))
        XCTAssertTrue(ColonyDeskURLPolicy.isExternalWebURL(URL(string: "HTTPS://EXAMPLE.COM")!))

        XCTAssertFalse(ColonyDeskURLPolicy.isExternalWebURL(URL(string: "file:///etc/passwd")!))
        XCTAssertFalse(ColonyDeskURLPolicy.isExternalWebURL(URL(string: "ssh://host")!))
        XCTAssertFalse(ColonyDeskURLPolicy.isExternalWebURL(URL(string: "mailto:user@example.com")!))
        XCTAssertFalse(ColonyDeskURLPolicy.isExternalWebURL(URL(string: "about:blank")!))
        XCTAssertFalse(ColonyDeskURLPolicy.isExternalWebURL(URL(string: "javascript:alert(1)")!))
    }

    func testIsAllowedNavigationScheme() {
        XCTAssertTrue(ColonyDeskURLPolicy.isAllowedNavigationScheme(URL(string: "https://example.com")!))
        XCTAssertTrue(ColonyDeskURLPolicy.isAllowedNavigationScheme(URL(string: "http://example.com")!))
        XCTAssertTrue(ColonyDeskURLPolicy.isAllowedNavigationScheme(URL(string: "about:blank")!))

        XCTAssertFalse(ColonyDeskURLPolicy.isAllowedNavigationScheme(URL(string: "file:///etc/passwd")!))
        XCTAssertFalse(ColonyDeskURLPolicy.isAllowedNavigationScheme(URL(string: "ssh://host")!))
        XCTAssertFalse(ColonyDeskURLPolicy.isAllowedNavigationScheme(URL(string: "customapp://action")!))
    }

    // MARK: - Reload Backoff

    func testReloadBackoffPausesAfterThresholdAndRecovers() {
        var backoff = ReloadBackoff(maxTerminations: 3, window: 60)
        let t0 = Date(timeIntervalSince1970: 1_000)

        XCTAssertTrue(backoff.shouldReload(at: t0))
        XCTAssertTrue(backoff.shouldReload(at: t0.addingTimeInterval(10)))
        XCTAssertTrue(backoff.shouldReload(at: t0.addingTimeInterval(20)))
        XCTAssertFalse(backoff.shouldReload(at: t0.addingTimeInterval(30)))

        // Still inside the 60s window for the first crash
        XCTAssertFalse(backoff.shouldReload(at: t0.addingTimeInterval(59)))

        // After the first crash ages out (>= 60s), reloads resume
        XCTAssertTrue(backoff.shouldReload(at: t0.addingTimeInterval(61)))
        // Immediately after, 3 crashes are again inside the window
        XCTAssertFalse(backoff.shouldReload(at: t0.addingTimeInterval(62)))
    }

    func testReloadBackoffResetClearsHistory() {
        var backoff = ReloadBackoff(maxTerminations: 3, window: 60)
        let t0 = Date(timeIntervalSince1970: 2_000)

        XCTAssertTrue(backoff.shouldReload(at: t0))
        XCTAssertTrue(backoff.shouldReload(at: t0.addingTimeInterval(1)))
        XCTAssertTrue(backoff.shouldReload(at: t0.addingTimeInterval(2)))
        XCTAssertFalse(backoff.shouldReload(at: t0.addingTimeInterval(3)))

        backoff.reset()
        XCTAssertTrue(backoff.shouldReload(at: t0.addingTimeInterval(4)))
    }

    // MARK: - Audio Hook Safety

    func testAudioHookValidatesParentSource() {
        let js = WebViewContainer.audioHookScriptSource(muted: true, volume: 0.5, muteEmbedded: true)
        XCTAssertTrue(js.contains("if (isTopFrame || event.source !== window.parent) return;"))
    }

    // MARK: - HotKeyShortcut

    func testHotKeyShortcutDisplayAndCodable() throws {
        XCTAssertEqual(HotKeyShortcut.default.displayString, "⇧⌘C")

        let allMods = HotKeyShortcut(
            keyCode: UInt32(kVK_ANSI_K),
            modifiers: UInt32(controlKey | optionKey | shiftKey | cmdKey),
            keyLabel: "K"
        )
        XCTAssertEqual(allMods.displayString, "⌃⌥⇧⌘K")

        let data = try JSONEncoder().encode(allMods)
        let decoded = try JSONDecoder().decode(HotKeyShortcut.self, from: data)
        XCTAssertEqual(decoded, allMods)
    }

    // MARK: - WindowLayoutOptimizer

    func testWindowLayoutOptimizerBoundsAndZeroGuard() {
        let normal = WindowLayoutOptimizer.defaultFrameSize(
            monitorWidth: 2560,
            monitorHeight: 1440,
            maxWindowWidth: 2544,
            maxWindowHeight: 1380
        )
        XCTAssertEqual(normal.width, 1280)
        XCTAssertEqual(normal.height, 768)

        let zero = WindowLayoutOptimizer.defaultFrameSize(
            monitorWidth: 0,
            monitorHeight: -100,
            maxWindowWidth: 0,
            maxWindowHeight: 0
        )
        XCTAssertGreaterThan(zero.width, 0)
        XCTAssertGreaterThan(zero.height, 0)
        XCTAssertFalse(zero.width.isNaN)
        XCTAssertFalse(zero.height.isNaN)
    }
}
