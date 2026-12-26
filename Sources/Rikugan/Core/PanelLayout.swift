import Foundation

/// What the slanted interface's panel shows and in which order. The user arranges it by dragging:
/// tools live on the panel itself, one level down under 更多, or are not shown at all.
public struct PanelLayout: Codable, Equatable {
    public enum Zone: String, CaseIterable { case main, more, hidden }

    public var switches: [String]
    public var main: [String]
    public var more: [String]
    public var hidden: [String]

    public static let `default` = PanelLayout(
        switches: ["dark", "blocking", "scripts", "extensions", "translate", "reader"],
        main: ["newTab", "privateTab", "addBookmark", "addFavorite", "share", "find",
               "desktop", "hide", "refresh", "autofill", "site", "zoom",
               "media", "images", "video", "pdf", "print", "qrCode",
               "bookmarks", "history", "downloads", "console", "settings"],
        more: ["qrScan", "scrollTop", "reopen", "allTabs", "closeTab", "closeOthers", "home", "forward", "sync", "profiles", "toolbar"],
        hidden: ["pip", "fullscreen", "playPause", "scripts", "extensions", "blocking"])

    public init(switches: [String], main: [String], more: [String], hidden: [String]) {
        self.switches = switches; self.main = main; self.more = more; self.hidden = hidden
    }

    /// Tolerates arrangements saved by other versions: every known tool appears exactly once, tools
    /// that are new go to 更多, and 设置 is never hidden.
    public var normalized: PanelLayout {
        let known = Self.default
        let tools = Set(known.main + known.more + known.hidden)
        var seen = Set<String>()
        func keep(_ list: [String]) -> [String] { list.filter { tools.contains($0) && seen.insert($0).inserted } }
        var result = PanelLayout(switches: [], main: keep(main), more: keep(more), hidden: keep(hidden))
        for id in known.main + known.more where !seen.contains(id) { result.more.append(id) }
        for id in known.hidden where !seen.contains(id) { result.hidden.append(id) }
        if let index = result.hidden.firstIndex(of: "settings") { result.hidden.remove(at: index); result.more.append("settings") }
        var switchSeen = Set<String>()
        result.switches = switches.filter { known.switches.contains($0) && switchSeen.insert($0).inserted }
        result.switches += known.switches.filter { !switchSeen.contains($0) }
        return result
    }

    public subscript(zone: Zone) -> [String] {
        get { switch zone { case .main: return main; case .more: return more; case .hidden: return hidden } }
        set { switch zone { case .main: main = newValue; case .more: more = newValue; case .hidden: hidden = newValue } }
    }

    public func zone(of id: String) -> Zone? { Zone.allCases.first { self[$0].contains(id) } }

    /// Puts a tool at `index` of `zone` (at its end when nil). False when nothing changed.
    @discardableResult public mutating func move(_ id: String, to zone: Zone, at index: Int? = nil) -> Bool {
        guard let from = self.zone(of: id), !(zone == .hidden && id == "settings") else { return false }
        let before = self
        self[from].removeAll { $0 == id }
        let count = self[zone].count
        self[zone].insert(id, at: min(max(index ?? count, 0), count))
        return self != before
    }

    @discardableResult public mutating func moveSwitch(_ id: String, at index: Int) -> Bool {
        guard switches.contains(id) else { return false }
        let before = switches
        switches.removeAll { $0 == id }
        switches.insert(id, at: min(max(index, 0), switches.count))
        return switches != before
    }
}

/// The five one-tap buttons under the slanted address bar, each with a long press.
public struct ShortcutRow: Codable, Equatable {
    public var buttons: [ToolbarAction]
    /// `.none` = the button's built-in long press.
    public var longPress: [ToolbarAction]
    public static let slotCount = 5
    public static let defaultButtons: [ToolbarAction] = [.forward, .darkMode, .findInPage, .share, .newTab]

    public init(buttons: [ToolbarAction] = defaultButtons, longPress: [ToolbarAction] = []) {
        self.buttons = buttons; self.longPress = longPress
        while self.longPress.count < buttons.count { self.longPress.append(.none) }
    }

    /// Starts from the buttons the user chose for the classic toolbar that the slanted bar does not
    /// have, so a customised toolbar keeps its buttons and long presses.
    public init(classic: ToolbarLayout) {
        let layout = classic.normalized
        let own = zip(layout.buttons, layout.longPress).filter { ![.back, .tabSwitcher, .pageMenu, .none].contains($0.0) }
        self.init(buttons: own.map { $0.0 }, longPress: own.map { $0.1 })
        self = normalized
    }

    /// Exactly five different buttons; gaps are filled with the default ones.
    public var normalized: ShortcutRow {
        var result = ShortcutRow(buttons: [], longPress: [])
        for (index, button) in buttons.enumerated() where button != .none && button != .pageMenu && !result.buttons.contains(button) && result.buttons.count < Self.slotCount {
            result.buttons.append(button)
            result.longPress.append(index < longPress.count ? longPress[index] : .none)
        }
        for button in Self.defaultButtons + ToolbarAction.assignable where result.buttons.count < Self.slotCount && !result.buttons.contains(button) {
            result.buttons.append(button)
            result.longPress.append(.none)
        }
        return result
    }
}

/// Keeps items where they were while their ids change. Scripts show a menu command's state by
/// unregistering it and registering it again under another title, which moves it to the end of the
/// list; its button must stay under the finger.
public struct StableOrder: Equatable {
    private var slots: [String?] = []
    public init() {}
    public var ids: [String] { slots.compactMap { $0 } }

    public mutating func update(_ current: [String]) {
        for index in slots.indices { if let id = slots[index], !current.contains(id) { slots[index] = nil } }
        for id in current where !slots.contains(id) {
            if let free = slots.firstIndex(where: { $0 == nil }) { slots[free] = id } else { slots.append(id) }
        }
    }
}
