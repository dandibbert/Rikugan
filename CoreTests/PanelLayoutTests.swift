import XCTest
@testable import RikuganCore

final class PanelLayoutTests: XCTestCase {
    private func tools(_ layout: PanelLayout) -> [String] { (layout.main + layout.more + layout.hidden).sorted() }

    func testMovingBetweenZones() {
        var layout = PanelLayout.default
        XCTAssertTrue(layout.move("print", to: .hidden))
        XCTAssertEqual(layout.zone(of: "print"), .hidden)
        XCTAssertTrue(layout.move("qrScan", to: .main, at: 0))
        XCTAssertEqual(layout.main.first, "qrScan")
        XCTAssertTrue(layout.move("newTab", to: .more))
        XCTAssertEqual(layout.more.last, "newTab")
        XCTAssertTrue(layout.move("print", to: .main, at: 99))
        XCTAssertEqual(layout.main.last, "print")
        XCTAssertEqual(tools(layout), tools(.default))
    }

    func testReorderingLandsOnTheTarget() {
        var layout = PanelLayout.default
        // Dragging forwards and backwards both end in the slot under the finger.
        layout.move("newTab", to: .main, at: 3)
        XCTAssertEqual(layout.main.firstIndex(of: "newTab"), 3)
        layout.move("newTab", to: .main, at: 1)
        XCTAssertEqual(layout.main.firstIndex(of: "newTab"), 1)
        XCTAssertFalse(layout.move("newTab", to: .main, at: 1))
        XCTAssertTrue(layout.moveSwitch("scripts", at: 0))
        XCTAssertEqual(layout.switches.first, "scripts")
        XCTAssertFalse(layout.moveSwitch("print", at: 0))
    }

    func testSettingsCannotBeHidden() {
        var layout = PanelLayout.default
        XCTAssertFalse(layout.move("settings", to: .hidden))
        XCTAssertTrue(layout.move("settings", to: .more))
        layout.more.removeAll { $0 == "settings" }
        layout.hidden.append("settings")
        XCTAssertEqual(layout.normalized.zone(of: "settings"), .more)
    }

    func testSavedArrangementsFromOtherVersions() throws {
        let odd = PanelLayout(switches: ["reader", "gone", "reader"], main: ["print", "gone", "print"], more: ["print"], hidden: ["share"]).normalized
        XCTAssertEqual(odd.switches.first, "reader")
        XCTAssertEqual(odd.switches.count, 6)
        XCTAssertEqual(odd.main, ["print"])
        XCTAssertEqual(odd.zone(of: "newTab"), .more)
        XCTAssertEqual(odd.zone(of: "share"), .hidden)
        XCTAssertEqual(odd.zone(of: "pip"), .hidden)
        XCTAssertEqual(tools(odd), tools(.default))
        XCTAssertEqual(PanelLayout.default.normalized, .default)

        var prefs = Preferences()
        prefs.panelLayout.move("print", to: .hidden)
        prefs.shortcutRow = ShortcutRow(buttons: [.downloads], longPress: [.history])
        let decoded = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(prefs))
        XCTAssertEqual(decoded, prefs)
        XCTAssertEqual(try JSONDecoder().decode(Preferences.self, from: Data("{}".utf8)).panelLayout, .default)
    }

    func testShortcutRowKeepsTheClassicButtons() {
        XCTAssertEqual(ShortcutRow(classic: .default).buttons, [.forward, .darkMode, .findInPage, .share, .newTab])
        let own = ToolbarLayout(buttons: [.back, .downloads, .translate, .tabSwitcher, .pageMenu], longPress: [.none, .history, .settings, .none, .none])
        let row = ShortcutRow(classic: own)
        XCTAssertEqual(row.buttons, [.downloads, .translate, .forward, .darkMode, .findInPage])
        XCTAssertEqual(row.longPress, [.history, .settings, .none, .none, .none])
        let odd = ShortcutRow(buttons: [.pageMenu, .share, .share, .none], longPress: []).normalized
        XCTAssertEqual(odd.buttons.count, 5)
        XCTAssertEqual(Set(odd.buttons).count, 5)
        XCTAssertEqual(odd.buttons.first, .share)
    }

    func testCommandsKeepTheirPlace() {
        var order = StableOrder()
        order.update(["a", "b", "c"])
        order.update(["b", "c"])           // a unregisters…
        order.update(["b", "c", "a2"])     // …and comes back with another title
        XCTAssertEqual(order.ids, ["a2", "b", "c"])
        order.update(["b", "c", "a2", "d"])
        XCTAssertEqual(order.ids, ["a2", "b", "c", "d"])
        order.update([])
        order.update(["x", "y"])
        XCTAssertEqual(order.ids, ["x", "y"])
    }
}
