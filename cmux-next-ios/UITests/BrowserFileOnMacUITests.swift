import XCTest

/// A browser tab for an HTML file on the Mac that the phone can't show yet, through the real
/// placement rule and the production tab page (`BrowserPlacementDemoRoot` `file-*` kinds): each
/// reason gets its own card, which names the Mac once, offers the action that helps, and never
/// says the file is gone when the Mac only refused to read it (Aziz's proof.html card, 2026-12-19).
/// `cmux-next-ios-sim.sh test ui=BrowserFileOnMacUITests`; its frames are the PR's light/dark proof.
final class BrowserFileOnMacUITests: XCTestCase {
    override func setUp() { continueAfterFailure = true }

    static let macName = "Aziz's MacBook Pro (NIGHTLY)"

    /// kind, the title it shows, the capsule's button (nil: none), and whether Mirror from Mac shows.
    static let cases: [(kind: String, title: String, primary: String?, mirror: Bool)] = [
        ("file-loading", "Opening proof.html", nil, true),
        ("file-missing", "File not found", "browser.native.mirror", true),
        ("file-unreadable", "cmux can't open this file", "browser.native.mirror", true),
        ("file-offline", "Mac is offline", nil, false),
        ("file-outdated", "Update cmux on the Mac", "browser.native.mirror", true),
        ("file-stalled", "The Mac stopped responding", "browser.native.mirror", true),
        ("file-nottext", "Can't show this file here", "browser.native.mirror", true),
        ("file-other", "Couldn't open this file", "browser.native.mirror", true),
        ("file-mirrorfailed", "cmux can't open this file", "browser.native.mirror", true),
    ]

    @MainActor
    func testEachReasonHasItsOwnCard() {
        for look in ["dark", "light"] {
            for c in Self.cases {
                let app = XCUIApplication()
                app.launchArguments += ["-cmux-mobile-browser-placement", c.kind, "-cmuxMobile.settings.browserOpenDefault", "phone",
                                        "-cmux-mobile-gallery-appearance", look]
                app.launch()
                let id = c.kind == "file-loading" ? "browser.native.loading" : "browser.native.problem"
                let card = app.descendants(matching: .any)[id]
                if c.kind == "file-offline" {
                    // "Mac is offline" waits the shared quiet bound (QuietStatusGate, 10 s): "Opening…" first.
                    let opening = app.descendants(matching: .any)["browser.native.loading"]
                    XCTAssertTrue(opening.waitForExistence(timeout: 25), "\(look): Opening… before the bound\n\(app.debugDescription)")
                    pause(1)
                    attach(app, "\(look)-file-offline-before-bound")
                }
                XCTAssertTrue(card.waitForExistence(timeout: 25), "\(look) \(c.kind): the card\n\(app.debugDescription)")
                let title = app.staticTexts["browser.native.problem.title"].firstMatch
                XCTAssertTrue(title.waitForExistence(timeout: 5), "\(look) \(c.kind): its title")
                XCTAssertEqual(title.label, c.title, "\(look) \(c.kind): the title says this reason")
                XCTAssertFalse(app.buttons["browser.native.retry"].firstMatch.exists, "\(look) \(c.kind): no Try Again; the card retries by itself")
                let message = app.staticTexts["browser.native.problem.message"].firstMatch.label
                let named = message.components(separatedBy: Self.macName).count - 1
                XCTAssertLessThanOrEqual(named, 1, "\(look) \(c.kind): the Mac named once at most: \(message)")
                XCTAssertFalse(message.contains("mirrored page can show"), "\(look) \(c.kind): no old contradiction: \(message)")
                if c.kind == "file-unreadable" {
                    XCTAssertFalse(message.contains("anymore"), "a file the Mac can't read is not called gone: \(message)")
                }
                if let primary = c.primary {
                    XCTAssertTrue(app.buttons[primary].firstMatch.exists, "\(look) \(c.kind): the \(primary) button")
                }
                XCTAssertEqual(app.buttons["browser.native.mirror"].firstMatch.exists, c.mirror,
                               "\(look) \(c.kind): Mirror from Mac offered only when it can work")
                if c.kind == "file-mirrorfailed" {
                    XCTAssertTrue(app.staticTexts["browser.native.mirrorFailed"].firstMatch.waitForExistence(timeout: 12),
                                  "the failed mirror says so\n\(app.debugDescription)")
                }
                pause(1)
                attach(app, "\(look)-\(c.kind)")
                if c.kind == "file-missing" {
                    // Its own retries (2 s, then 4 s) keep the card up: still there, never a blank page.
                    pause(7)
                    XCTAssertTrue(card.exists && title.label == c.title, "\(look): the card stays through its retries")
                }
                app.terminate()
            }
        }
    }

    @MainActor private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor private func pause(_ seconds: TimeInterval) {
        let wait = XCTestExpectation(description: "settle")
        wait.isInverted = true
        _ = XCTWaiter.wait(for: [wait], timeout: seconds)
    }
}
