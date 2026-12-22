import XCTest

final class BrowserUITests: XCTestCase {
    @MainActor func testSharedScriptsRequireIndividualConfirmation() throws {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launchArguments = ["--uitesting", "--classic-ui", "--share-queue-fixture"]; app.launch()
        XCTAssertTrue(app.staticTexts["Share queued 1"].waitForExistence(timeout: 30))
        XCTAssertTrue(app.buttons["script.confirm"].exists)
        app.buttons["script.cancel"].tap()
        XCTAssertTrue(app.staticTexts["Share queued 2"].waitForExistence(timeout: 15))
        app.buttons["script.confirm"].tap()
        XCTAssertTrue(app.buttons["home.addons"].waitForExistence(timeout: 15))
        app.buttons["home.addons"].tap()
        app.segmentedControls.buttons["用户脚本"].tap()
        XCTAssertTrue(app.staticTexts["Share queued 2"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Share queued 1"].exists)
    }
    @MainActor func testExtensionUserscriptAndProfileIsolation() throws {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launchArguments = ["--uitesting", "--classic-ui"]; app.launch()
        XCTAssertTrue(app.buttons["home.addons"].waitForExistence(timeout: 30))
        let home = XCTAttachment(screenshot: app.screenshot()); home.name = "01-Home"; home.lifetime = .keepAlways; add(home)
        app.buttons["home.addons"].tap()
        app.buttons["addons.demo"].tap()
        app.alerts.buttons["安装示例"].tap()
        XCTAssertTrue(app.alerts.buttons["好"].waitForExistence(timeout: 100))
        let installationMessage = app.alerts.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " | ")
        print("INSTALL_RESULT: " + installationMessage)
        XCTAssertFalse(installationMessage.contains("未能启动"), installationMessage)
        app.alerts.buttons["好"].tap()
        XCTAssertTrue(app.buttons["home.addons"].waitForExistence(timeout: 15))
        app.buttons["home.addons"].tap()
        XCTAssertTrue(app.buttons["extension.run.Rikugan Demo"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["extension.run.Rikugan Demo"].isEnabled)
        app.buttons["addons.done"].tap()
        navigate(app)
        XCTAssertTrue(app.webViews.staticTexts["用户脚本运行成功"].waitForExistence(timeout: 30))
        XCTAssertTrue(app.webViews.staticTexts["扩展运行成功"].waitForExistence(timeout: 30), app.webViews.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " | "))
        XCTAssertTrue(app.webViews.staticTexts["GM 存储计数：1"].exists)
        XCTAssertTrue(app.webViews.staticTexts["扩展完整自检通过"].waitForExistence(timeout: 30), app.webViews.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " | "))
        app.webViews.buttons["写入身份标记"].tap()
        XCTAssertTrue(app.webViews.staticTexts["本身份已保存"].exists)
        let runtime = XCTAttachment(screenshot: app.screenshot()); runtime.name = "02-Runtime"; runtime.lifetime = .keepAlways; add(runtime)
        XCTAssertTrue(app.buttons["extension.toolbar.Rikugan Demo"].waitForExistence(timeout: 10))
        app.buttons["extension.toolbar.Rikugan Demo"].tap()
        XCTAssertTrue(app.webViews.staticTexts["弹窗运行成功"].waitForExistence(timeout: 20))
        let popup = XCTAttachment(screenshot: app.screenshot()); popup.name = "03-Extension-Popup"; popup.lifetime = .keepAlways; add(popup)
        app.navigationBars.buttons["完成"].tap()
        app.buttons["browser.profiles"].tap()
        app.buttons["profiles.add"].tap()
        app.alerts.textFields.firstMatch.tap(); app.alerts.textFields.firstMatch.typeText("工作")
        app.alerts.buttons["创建"].tap()
        XCTAssertTrue(app.buttons["home.addons"].waitForExistence(timeout: 15))
        navigate(app)
        XCTAssertTrue(app.webViews.staticTexts["本身份是空的"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.webViews.staticTexts["用户脚本运行成功"].exists)
        XCTAssertFalse(app.webViews.staticTexts["扩展运行成功"].exists)
        app.buttons["browser.profiles"].tap()
        app.buttons["profile.个人"].tap()
        XCTAssertTrue(app.webViews.staticTexts["本身份已保存"].waitForExistence(timeout: 30))
        XCTAssertTrue(app.webViews.staticTexts["扩展运行成功"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.webViews.staticTexts["GM 存储计数：2"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.webViews.staticTexts["扩展完整自检通过"].waitForExistence(timeout: 30))
    }
    /// Walks every screen of the slanted interface and checks that its switches really act on the page.
    @MainActor func testSlantedInterfaceEndToEnd() throws {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launchArguments = ["--uitesting"]; app.launch()
        XCTAssertTrue(app.buttons["home.addons"].waitForExistence(timeout: 30))
        sleep(1); shot(app, "11-Slant-Home")
        app.buttons["home.addons"].tap()
        let demo = app.buttons["addons.demo"]
        XCTAssertTrue(demo.waitForExistence(timeout: 10))
        for _ in 0..<4 where !demo.isHittable { app.swipeUp() }
        demo.tap()
        app.alerts.buttons["安装示例"].tap()
        XCTAssertTrue(app.alerts.buttons["好"].waitForExistence(timeout: 100))
        app.alerts.buttons["好"].tap()
        XCTAssertTrue(app.buttons["home.addons"].waitForExistence(timeout: 15))
        app.buttons["home.addons"].tap()
        XCTAssertTrue(app.buttons["extension.run.Rikugan Demo"].waitForExistence(timeout: 20))
        shot(app, "12-Slant-Addons")
        app.buttons["addons.done"].tap()
        navigate(app)
        XCTAssertTrue(app.webViews.staticTexts["用户脚本运行成功"].waitForExistence(timeout: 30))
        XCTAssertTrue(app.webViews.staticTexts["扩展运行成功"].waitForExistence(timeout: 30))
        shot(app, "13-Slant-Page")

        openTray(app); sleep(1); shot(app, "14-Slant-Six")
        XCTAssertTrue(app.buttons["extension.toolbar.Rikugan Demo"].exists)
        XCTAssertTrue((app.buttons["tray.extensions"].value as? String ?? "").hasPrefix("开"))
        app.buttons["tray.extensions"].tap()
        XCTAssertTrue(app.webViews.staticTexts["用户脚本运行成功"].waitForExistence(timeout: 30))
        sleep(2)
        XCTAssertFalse(app.webViews.staticTexts["扩展运行成功"].exists, "Extension still ran on a site where it is switched off")
        app.buttons["tray.scripts"].tap(); sleep(3)
        XCTAssertFalse(app.webViews.staticTexts["用户脚本运行成功"].exists, "Script still ran on a site where it is switched off")
        shot(app, "15-Slant-Six-Off")
        app.buttons["tray.scripts"].tap()
        XCTAssertTrue(app.webViews.staticTexts["用户脚本运行成功"].waitForExistence(timeout: 30))
        app.buttons["tray.extensions"].tap()
        XCTAssertTrue(app.webViews.staticTexts["扩展运行成功"].waitForExistence(timeout: 30))

        app.buttons["tray.everything"].tap()
        XCTAssertTrue(app.buttons["everything.close"].waitForExistence(timeout: 5)); sleep(1)
        shot(app, "16-Slant-Everything")
        app.buttons["action.find"].tap()
        XCTAssertTrue(app.textFields["find.input"].waitForExistence(timeout: 5))
        app.buttons["关闭查找"].tap()
        openTray(app); app.buttons["tray.everything"].tap()
        XCTAssertTrue(app.buttons["recent.find"].waitForExistence(timeout: 5)); sleep(1)
        app.buttons["category.标签"].tap(); sleep(1)
        shot(app, "17-Slant-Everything-Tabs")
        app.buttons["everything.close"].tap()
        XCTAssertTrue(app.buttons["everything.close"].waitForNonExistence(timeout: 5)); sleep(1)

        app.buttons["browser.tabs"].tap()
        XCTAssertTrue(app.buttons["tabs.new"].waitForExistence(timeout: 5)); sleep(1)
        app.buttons["tabs.new"].tap()
        XCTAssertTrue(app.buttons["home.addons"].waitForExistence(timeout: 10)); sleep(1)
        shot(app, "18-Slant-Home-Recent")
        app.buttons["browser.tabs"].tap()
        XCTAssertTrue(app.buttons["tabs.close.current"].waitForExistence(timeout: 5)); sleep(1)
        shot(app, "19-Slant-Tabs")
        app.buttons["tabs.close.current"].tap(); sleep(1)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tabs.close'")).count, 1)

        app.buttons["tabs.newProfile"].tap()
        app.alerts.textFields.firstMatch.tap(); app.alerts.textFields.firstMatch.typeText("工作")
        app.alerts.buttons["创建"].tap()
        XCTAssertTrue(app.buttons["tabs.profile.个人"].waitForExistence(timeout: 20)); sleep(2)
        shot(app, "20-Slant-Identities")
        app.buttons["tabs.profile.个人"].tap(); sleep(1)
        // A slow extension must not keep the browser covered.
        XCTAssertTrue(app.staticTexts["session.loading"].waitForNonExistence(timeout: 12), "Loading cover stayed up")
        app.buttons["tabs.done"].tap()
        XCTAssertTrue(app.buttons["tabs.new"].waitForNonExistence(timeout: 5)); sleep(1)
        XCTAssertTrue(app.webViews.staticTexts["扩展运行成功"].waitForExistence(timeout: 60))
        app.buttons["browser.back"].tap()
        XCTAssertTrue(app.buttons["home.addons"].waitForExistence(timeout: 10))
    }
    /// Settings switches the whole interface and keeps the data.
    @MainActor func testInterfaceSwitchInSettings() throws {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launchArguments = ["--uitesting"]; app.launch()
        XCTAssertTrue(app.buttons["home.addons"].waitForExistence(timeout: 30))
        app.buttons["设置"].tap()
        let classic = app.segmentedControls.buttons["经典"]
        XCTAssertTrue(classic.waitForExistence(timeout: 10)); sleep(1)
        shot(app, "21-Slant-Settings")
        classic.tap(); app.navigationBars.buttons["完成"].tap()
        XCTAssertTrue(app.buttons["更多"].waitForExistence(timeout: 10)); sleep(1)
        XCTAssertFalse(app.buttons["browser.six"].exists)
        shot(app, "22-Classic-After-Switch")
        // XCUITest cannot compute a hit point for a Menu that also has a context menu, so touch its centre.
        app.buttons["更多"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let settings = app.buttons["设置与下载"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        // The menu opens upwards from the toolbar, so its last item sits at the top, above the first screenful.
        for _ in 0..<4 where !settings.isHittable { app.swipeDown(); sleep(1) }
        XCTAssertTrue(settings.isHittable)
        shot(app, "23-Classic-Menu"); settings.tap()
        XCTAssertTrue(app.segmentedControls.buttons["斜切"].waitForExistence(timeout: 10))
        app.segmentedControls.buttons["斜切"].tap(); app.navigationBars.buttons["完成"].tap()
        XCTAssertTrue(app.buttons["browser.six"].waitForExistence(timeout: 10))
    }
    @MainActor func testSlantedInterfaceAtNight() throws {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launchArguments = ["--uitesting", "--dark"]; app.launch()
        XCTAssertTrue(app.buttons["home.addons"].waitForExistence(timeout: 30)); sleep(1)
        shot(app, "31-Night-Home")
        navigate(app); sleep(3); openTray(app); sleep(1)
        shot(app, "32-Night-Six")
        app.buttons["browser.tabs"].tap(); sleep(1)
        shot(app, "33-Night-Tabs")
    }
    @MainActor private func openTray(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["browser.six"].waitForExistence(timeout: 10))
        app.buttons["browser.six"].tap()
        XCTAssertTrue(app.buttons["tray.everything"].waitForExistence(timeout: 5))
    }
    @MainActor private func shot(_ app: XCUIApplication, _ name: String) {
        let image = XCTAttachment(screenshot: app.screenshot()); image.name = name; image.lifetime = .keepAlways; add(image)
    }
    @MainActor private func navigate(_ app: XCUIApplication) {
        let address = app.textFields["browser.address"]
        XCTAssertTrue(address.waitForExistence(timeout: 15)); address.tap()
        address.typeText("http://127.0.0.1:8765/\n")
    }
}
