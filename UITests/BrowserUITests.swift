import XCTest

/// Launches Rikugan with `-RikuganSuite <name>`: the app runs that in-app suite against a local
/// fixture server and shows `SELFTEST <suite> PASS|FAIL n/m — failures`. Detailed JSON reports
/// are written to the app's Documents/SelfTestReports (collected by CI via simctl).
///
/// These run in the iOS Simulator. A pass here is a simulator pass — not a device pass.
final class BrowserUITests: XCTestCase {
    /// XCUITest's own accessibility snapshots can time out while the app is busy (the suite runs on
    /// the main actor). That is a harness limitation, not a product assertion: it is logged and
    /// counted, and the test keeps waiting for the suite's real result.
    private var snapshotTimeouts = 0

    override func setUp() {
        continueAfterFailure = true
        snapshotTimeouts = 0
    }

    override func record(_ issue: XCTIssue) {
        if issue.compactDescription.contains("Failed to get matching snapshots") || issue.compactDescription.contains("Timed out while evaluating UI query") {
            snapshotTimeouts += 1
            print("SELFTEST HARNESS: ignored XCUITest snapshot timeout #\(snapshotTimeouts): \(issue.compactDescription)")
            return
        }
        super.record(issue)
    }

    private func runSuite(_ suite: String, timeout: TimeInterval, requirePass: Bool = true, extra: [String] = []) {
        let app = XCUIApplication()
        // Per-invocation nonce: CI passes it (TEST_RUNNER_RIKUGAN_RUN_ID) and later verifies the
        // app's JSON report carries it; locally a fresh one is generated.
        let runID = ProcessInfo.processInfo.environment["RIKUGAN_RUN_ID"].flatMap { $0.isEmpty ? nil : $0 } ?? "local-" + UUID().uuidString
        app.launchArguments = ["-RikuganSuite", suite, "-RikuganRunID", runID] + extra
        app.launch()
        let summary = app.staticTexts["selftest-summary"]
        let deadline = Date().addingTimeInterval(timeout)
        var found = false
        while !found && Date() < deadline {
            found = summary.waitForExistence(timeout: 10)
        }
        print("SELFTEST HARNESS: snapshot timeouts ignored while waiting: \(snapshotTimeouts)")
        guard found else {
            XCTFail("Suite \(suite) did not finish within \(Int(timeout)) s")
            return
        }
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "selftest-\(suite)"
        attachment.lifetime = .keepAlways
        add(attachment)
        let label = summary.label
        print("SELFTEST SUMMARY: \(label)")
        // The summary must belong to this invocation (never a stale result).
        XCTAssertTrue(label.contains("SELFTEST \(suite) ") && label.contains("run=\(runID)"), "summary is not from this run: \(label)")
        if requirePass {
            XCTAssertTrue(label.contains(" PASS "), label)
        }
    }

    func testSelfTestSuitePasses() throws { runSuite("core", timeout: 240) }
    func testPageWorldSuite() throws { runSuite("pageworld", timeout: 180) }
    func testSecuritySuite() throws { runSuite("security", timeout: 240) }
    func testFontSuite() throws { runSuite("fonts", timeout: 240) }
    func testDNRSuite() throws { runSuite("dnr", timeout: 180) }
    func testTabLifecycleSuite() throws { runSuite("lifecycle", timeout: 600) }
    func testBackgroundStressSuite() throws {
        let rounds = ProcessInfo.processInfo.environment["RIKUGAN_STRESS_ROUNDS"] ?? "20"
        runSuite("stress", timeout: 1500, extra: ["-RikuganStressRounds", rounds])
    }
    func testArchiveRoundTripSuite() throws { runSuite("archive", timeout: 240) }
    /// Real third-party extensions: produces a report; incompatibilities are data, not failures.
    func testRealExtensionCompatReport() throws { runSuite("compat", timeout: 900, requirePass: false) }

    /// Screenshots of the script list, script sync and conflict pages with sample data, for design
    /// review. Written to RIKUGAN_SHOT_DIR (CI uploads them) and attached to the result bundle.
    func testDesignScreenshots() throws {
        let directory = URL(fileURLWithPath: ProcessInfo.processInfo.environment["RIKUGAN_SHOT_DIR"] ?? NSTemporaryDirectory())
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        func shoot(_ screen: String, _ name: String, dark: Bool = false, wait: UInt32 = 4, then: ((XCUIApplication) -> Void)? = nil) {
            let app = XCUIApplication()
            app.launchArguments = ["-RikuganDesignPreview", screen] + (dark ? ["-RikuganDesignDark"] : [])
            app.launch()
            sleep(wait)
            then?(app)
            let shot = app.screenshot()
            try? shot.pngRepresentation.write(to: directory.appendingPathComponent(name + ".png"))
            let attachment = XCTAttachment(screenshot: shot)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
            app.terminate()
        }

        shoot("scripts", "1-scripts")
        shoot("scripts", "2-scripts-select") { app in
            let select = app.buttons["选择"]
            if select.waitForExistence(timeout: 5) { select.tap() }
            sleep(1)
            for index in [2, 4, 8] where index < app.cells.count { app.cells.element(boundBy: index).tap() }
            sleep(1)
        }
        shoot("scripts", "3-scripts-dark", dark: true)
        shoot("sync", "4-sync", wait: 10)
        shoot("sync", "5-sync-dark", dark: true, wait: 10)
        shoot("conflict", "6-conflict")
    }

    func testBasicBrowsingUI() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-RikuganInterface", "classic"]
        app.launch()
        XCTAssertTrue(app.buttons["pageMenu"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["tabsButton"].exists || app.buttons["newTabButton"].exists)
    }

    // MARK: Slanted interface

    private func shoot(_ app: XCUIApplication, _ name: String) {
        let directory = URL(fileURLWithPath: ProcessInfo.processInfo.environment["RIKUGAN_SHOT_DIR"] ?? NSTemporaryDirectory())
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let shot = app.screenshot()
        try? shot.pngRepresentation.write(to: directory.appendingPathComponent(name + ".png"))
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
    private func tap(_ app: XCUIApplication, _ id: String, _ timeout: TimeInterval = 15, line: UInt = #line) {
        let element = any(app, id)
        guard element.waitForExistence(timeout: timeout) else { return XCTFail("no element \(id)", line: line) }
        element.tap()
    }

    /// Walks through every screen of the slanted interface in one appearance.
    private func walkSlant(dark: Bool) {
        let app = XCUIApplication()
        let prefix = dark ? "slant-dark-" : "slant-"
        app.launchArguments = ["-RikuganInterface", "slant", "-RikuganPanelSample"] + (dark ? ["-RikuganDesignDark"] : [])
        app.launch()
        XCTAssertTrue(any(app, "slant.six").waitForExistence(timeout: 30))
        // An earlier test may have left a page open.
        if !any(app, "home.设置").waitForExistence(timeout: 3) { tap(app, "slant.six"); tap(app, "tray.newTab") }
        sleep(2); shoot(app, prefix + "1-home")

        tap(app, "addressBar")
        let field = app.textFields["omniboxField"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        // A freshly booted simulator can drop the first keystrokes while its keyboard starts.
        for _ in 0..<3 where field.value as? String != "example.com" {
            field.tap()
            if let typed = field.value as? String, "example.com".hasPrefix(typed) { field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: typed.count)) }
            field.typeText("example.com")
            sleep(1)
        }
        XCTAssertEqual(field.value as? String, "example.com")
        field.typeText("\n")
        sleep(6); shoot(app, prefix + "2-page")
        XCTAssertTrue(any(app, "shortcut.darkMode").exists)

        tap(app, "slant.six")
        XCTAssertTrue(any(app, "tray.blocking").waitForExistence(timeout: 10))
        sleep(1); shoot(app, prefix + "3-switches")
        // A switch really changes the site setting, and changes it back.
        let blocking = app.buttons["tray.blocking"], before = blocking.value as? String ?? ""
        blocking.tap(); sleep(2)
        XCTAssertNotEqual(blocking.value as? String ?? "", before)
        blocking.tap(); sleep(2)
        XCTAssertEqual(blocking.value as? String ?? "", before)

        // Script commands: two taps to reach, and the panel stays open to switch several in a row.
        tap(app, "detail.scripts")
        XCTAssertTrue(any(app, "command.自动翻页：关").waitForExistence(timeout: 10))
        sleep(1); shoot(app, prefix + "4-scripts")
        let place = any(app, "command.自动翻页：关").frame
        tap(app, "command.自动翻页：关")
        XCTAssertTrue(any(app, "command.自动翻页：开").waitForExistence(timeout: 10))
        XCTAssertEqual(any(app, "command.自动翻页：开").frame.minX, place.minX, accuracy: 2)
        tap(app, "command.跳到下一章")
        tap(app, "command.自动翻页：开")
        XCTAssertTrue(any(app, "command.自动翻页：关").waitForExistence(timeout: 10))
        // One script can be switched off without leaving, and back on.
        tap(app, "script.网页小工具")
        XCTAssertTrue(any(app, "command.自动翻页：关").waitForNonExistence(timeout: 10))
        tap(app, "script.网页小工具")
        XCTAssertTrue(any(app, "command.自动翻页：关").waitForExistence(timeout: 20))
        tap(app, "tray.back")
        for page in ["dark", "blocking", "extensions", "translate", "reader"] {
            tap(app, "detail." + page); sleep(1); shoot(app, prefix + "4-" + page); tap(app, "tray.back")
        }
        tap(app, "tray.refresh"); XCTAssertTrue(any(app, "refresh.10").waitForExistence(timeout: 10)); sleep(1); shoot(app, prefix + "4-refresh")
        tap(app, "tray.back")
        tap(app, "tray.more"); sleep(1); shoot(app, prefix + "4-more")
        tap(app, "tray.back"); sleep(1)

        // A long press opens the matching management page.
        any(app, "tray.scripts").press(forDuration: 0.9)
        XCTAssertTrue(any(app, "addons.扩展").waitForExistence(timeout: 10))
        sleep(1); shoot(app, prefix + "7-scripts")
        tap(app, "addons.扩展"); sleep(1); shoot(app, prefix + "8-extensions")
        tap(app, "addons.拦截"); sleep(1); shoot(app, prefix + "9-blocking")
        app.buttons["完成"].firstMatch.tap()
        tap(app, "slant.six")

        tap(app, "tray.find")
        XCTAssertTrue(any(app, "findField").waitForExistence(timeout: 10))
        sleep(1); shoot(app, prefix + "5-find")
        app.buttons["完成"].firstMatch.tap()
        XCTAssertTrue(any(app, "addressBar").waitForExistence(timeout: 10))
        sleep(1); shoot(app, prefix + "5-find-closed")

        tap(app, "tabsButton")
        XCTAssertTrue(any(app, "tabs.new").waitForExistence(timeout: 10))
        sleep(1)
        tap(app, "tabs.new")
        tap(app, "tabsButton")
        XCTAssertTrue(any(app, "tabs.done").waitForExistence(timeout: 10))
        sleep(1); shoot(app, prefix + "6-tabs")
        let cards = app.buttons.matching(identifier: "tabs.card"), count = cards.count
        XCTAssertGreaterThanOrEqual(count, 2)
        tap(app, "tabs.close.current"); sleep(1)
        XCTAssertLessThan(cards.count, count)
        tap(app, "tabs.done")

        app.terminate()
    }

    func testSlantInterface() throws { walkSlant(dark: false) }
    func testSlantInterfaceDark() throws { walkSlant(dark: true) }

    /// Holding a tool starts arranging; dragging reorders, hides, brings back and files under 更多.
    func testArrangePanel() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-RikuganInterface", "slant", "-RikuganPanelSample"]
        app.launch()
        tap(app, "slant.six", 30)
        XCTAssertTrue(any(app, "tray.bookmarks").waitForExistence(timeout: 10)); sleep(1)
        func inside(_ zone: String, _ id: String) -> Bool { any(app, "zone." + zone).descendants(matching: .any).matching(identifier: "chip." + id).firstMatch.exists }
        func drag(_ id: String, to target: XCUICoordinate) {
            any(app, id).press(forDuration: 0.7, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 0.4); sleep(1)
        }
        func middle(_ id: String) -> XCUICoordinate { any(app, id).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)) }

        any(app, "tray.bookmarks").press(forDuration: 0.9)
        XCTAssertTrue(any(app, "arrange.done").waitForExistence(timeout: 10)); sleep(1); shoot(app, "arrange-1")
        drag("chip.newTab", to: middle("chip.find"))
        XCTAssertGreaterThan(any(app, "chip.newTab").frame.midX, any(app, "chip.find").frame.midX)
        drag("chip.privateTab", to: any(app, "zone.hidden").coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)))
        XCTAssertTrue(inside("hidden", "privateTab"))
        shoot(app, "arrange-2")
        drag("chip.privateTab", to: middle("chip.share"))
        XCTAssertTrue(inside("main", "privateTab"))
        drag("chip.share", to: any(app, "zone.more").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)))
        XCTAssertTrue(inside("more", "share"))
        tap(app, "arrange.done"); sleep(1)
        XCTAssertFalse(any(app, "tray.share").exists)
        tap(app, "tray.more")
        XCTAssertTrue(any(app, "tray.share").waitForExistence(timeout: 10))
        tap(app, "tray.arrange"); tap(app, "arrange.reset"); sleep(1)
        XCTAssertTrue(inside("main", "share"))
        tap(app, "arrange.done")
        app.terminate()
    }

    /// 设置 → 界面风格 switches both ways without relaunching.
    func testSwitchInterface() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-RikuganInterface", "slant"]
        app.launch()
        tap(app, "slant.six", 30); tap(app, "tray.settings")
        XCTAssertTrue(app.buttons["经典"].waitForExistence(timeout: 10))
        sleep(1); shoot(app, "slant-settings")
        app.buttons["经典"].tap()
        XCTAssertTrue(app.buttons["pageMenu"].waitForExistence(timeout: 10))
        XCTAssertFalse(any(app, "slant.six").exists)
        sleep(1); shoot(app, "classic-home")
        app.buttons["pageMenu"].tap()
        XCTAssertTrue(app.buttons["设置"].waitForExistence(timeout: 10))
        app.buttons["设置"].tap()
        XCTAssertTrue(app.buttons["斜切"].waitForExistence(timeout: 10))
        sleep(1); shoot(app, "classic-settings")
        app.buttons["斜切"].tap()
        XCTAssertTrue(any(app, "slant.six").waitForExistence(timeout: 10))
    }
}
