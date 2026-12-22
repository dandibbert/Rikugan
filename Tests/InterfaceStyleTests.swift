import XCTest
import UIKit
import WebKit
@testable import Rikugan

final class InterfaceStyleTests: XCTestCase {
    func testOlderStateAndBackupsWithoutNewFieldsStillDecode() throws {
        var state = AppState.fresh()
        state.profiles[0].siteSettings = [SiteSettings(host: "example.com", contentBlocking: false)]
        // Nil optionals are omitted, which is exactly what earlier versions wrote.
        let data = try JSONEncoder().encode(state)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains("interfaceStyle") || text.contains("recentTools") || text.contains("extensionsEnabled"))
        let restored = try StateMigration.decode(data)
        XCTAssertEqual(restored.profiles, state.profiles)
        XCTAssertNil(restored.interfaceStyle)
        XCTAssertEqual(InterfaceStyle.resolve(nil), .slant)
        XCTAssertEqual(InterfaceStyle.resolve("classic"), .classic)
        XCTAssertEqual(InterfaceStyle.resolve("unknown"), .slant)
    }
    @MainActor func testInterfaceChoiceSurvivesRelaunchAndIdentityChange() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = AppModel(storageRoot: root)
        model.setInterface(.classic)
        model.updateProfile(model.profile.id) { $0.name = "Changed" }
        let reopened = AppModel(storageRoot: root)
        XCTAssertEqual(reopened.interface, .classic)
        XCTAssertEqual(reopened.profile.name, "Changed")
    }
    @MainActor func testExtensionsPerSiteRules() {
        let sites = [SiteSettings(host: "Example.com", extensionsEnabled: false), SiteSettings(host: "open.test", extensionsEnabled: true)]
        XCTAssertFalse(BrowserSession.extensionsAllowed(on: "example.com", sites: sites))
        XCTAssertFalse(BrowserSession.extensionsAllowed(on: "news.example.com", sites: sites))
        XCTAssertTrue(BrowserSession.extensionsAllowed(on: "notexample.com", sites: sites))
        XCTAssertTrue(BrowserSession.extensionsAllowed(on: "open.test", sites: sites))
        XCTAssertTrue(BrowserSession.extensionsAllowed(on: nil, sites: sites))
    }
    @MainActor func testRecentToolsAndEveryActionIsReachable() {
        XCTAssertEqual(SlantText.recent(nil, adding: "find"), ["find"])
        XCTAssertEqual(SlantText.recent(["a", "b", "c"], adding: "b"), ["b", "a", "c"])
        XCTAssertEqual(SlantText.recent(["1", "2", "3", "4", "5", "6"], adding: "7").count, 6)
        let listed = SlantAction.groups.flatMap(\.actions)
        XCTAssertEqual(Set(listed), Set(SlantAction.allCases))
        XCTAssertEqual(listed.count, Set(listed).count)
        for action in listed { XCTAssertNotNil(UIImage(systemName: action.symbol), action.symbol) }
    }
    func testDisplayFontIsBundledAndCoversInterfaceText() throws {
        let font = try XCTUnwrap(UIFont(name: Slant.fontName, size: 20))
        let text = "六眼标签全部功能页面提取能力资料我的外观拦截脚本扩展翻译阅读开关常用接着看未分组无痕打开的添加未能载入设置与下载身份空间"
        for character in text.utf16 {
            var unit = character, glyph = CGGlyph()
            XCTAssertTrue(CTFontGetGlyphsForCharacters(font as CTFont, &unit, &glyph, 1), String(UnicodeScalar(character)!))
        }
    }
}

final class StartGateTests: XCTestCase {
    @MainActor func testSlowWorkDoesNotHoldTheGateAndStillFinishes() async {
        var finished = false
        let slow = Task { @MainActor in try? await Task.sleep(nanoseconds: 1_500_000_000); finished = true }
        let started = Date()
        await StartGate().wait(for: [slow], atMost: 0.2)
        XCTAssertLessThan(Date().timeIntervalSince(started), 1.2)
        XCTAssertFalse(finished)
        await slow.value
        XCTAssertTrue(finished)
    }
    @MainActor func testGateOpensAsSoonAsWorkIsDone() async {
        let started = Date()
        await StartGate().wait(for: [Task { @MainActor in }], atMost: 5)
        await StartGate().wait(for: [], atMost: 5)
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
    }
}
