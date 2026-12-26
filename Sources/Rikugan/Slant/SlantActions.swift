import SwiftUI
import UIKit

/// Entries of the slanted interface's "全部功能" page. Together they cover the classic page menu;
/// both interfaces run the same code (PageActions, QuickActions, BrowserSheet).
enum SlantAction: String, CaseIterable, Identifiable {
    case translate, reader, desktop, dark, find, hide, refresh, zoom, scrollTop, site
    case media, images, video, pip, fullscreen, playPause, pdf, print, qrCode, qrScan, share
    case newTab, privateTab, reopen, allTabs, closeTab, closeOthers, home
    case scripts, commands, sync, extensions, extensionMenu, blocking, autofill, console
    case bookmarks, history, addBookmark, addFavorite, downloads
    case profiles, toolbar, settings
    var id: String { rawValue }

    static let groups: [(title: String, actions: [SlantAction])] = [
        ("页面", [.translate, .reader, .desktop, .dark, .find, .hide, .refresh, .zoom, .scrollTop, .site]),
        ("提取", [.media, .images, .pip, .fullscreen, .playPause, .pdf, .print, .qrCode, .qrScan, .share]),
        ("标签", [.newTab, .privateTab, .reopen, .allTabs, .closeTab, .closeOthers, .home]),
        ("能力", [.scripts, .commands, .sync, .extensions, .extensionMenu, .blocking, .autofill, .console]),
        ("资料", [.bookmarks, .history, .addBookmark, .addFavorite, .downloads]),
        ("我的", [.profiles, .toolbar, .settings]),
    ]

    /// Shown directly in the panel above the address bar; everything else is one page further.
    static let onPage: [SlantAction] = [
        .newTab, .privateTab, .find, .share,
        .addBookmark, .desktop, .hide, .media, .images,
        .commands, .extensionMenu, .video, .autofill, .refresh,
        .site, .console, .pdf, .print, .qrCode,
        .bookmarks, .history, .downloads, .settings,
    ]
    static let onHome: [SlantAction] = [.newTab, .privateTab, .reopen, .bookmarks, .history, .downloads, .qrScan, .sync, .settings]

    /// Names that fit under an icon in the panel.
    var short: String {
        switch self {
        case .newTab: return "新标签"
        case .privateTab: return "无痕"
        case .reopen: return "恢复关闭"
        case .find: return "查找"
        case .desktop: return "桌面版"
        case .media: return "媒体"
        case .images: return "图片"
        case .extensionMenu: return "扩展"
        case .console: return "检查器"
        case .pdf: return "存 PDF"
        case .qrCode: return "二维码"
        case .qrScan: return "扫码"
        case .history: return "历史"
        default: return title
        }
    }

    var title: String { info.0 }
    var symbol: String { info.1 }
    private var info: (String, String) {
        switch self {
        case .translate: return ("翻译网页", "character.bubble")
        case .reader: return ("阅读模式", "doc.plaintext")
        case .desktop: return ("桌面版网站", "desktopcomputer")
        case .dark: return ("网页深色", "moon")
        case .find: return ("页内查找", "doc.text.magnifyingglass")
        case .hide: return ("隐藏元素", "eye.slash")
        case .refresh: return ("定时刷新", "timer")
        case .zoom: return ("复位缩放", "arrow.up.left.and.arrow.down.right")
        case .scrollTop: return ("回到顶部", "arrow.up.to.line")
        case .site: return ("网站设置", "slider.horizontal.3")
        case .media: return ("媒体资源", "play.rectangle.on.rectangle")
        case .images: return ("查看图片", "photo.on.rectangle")
        case .video: return ("视频", "video")
        case .pip: return ("画中画", "pip.enter")
        case .fullscreen: return ("视频全屏", "video")
        case .playPause: return ("播放 / 暂停", "playpause")
        case .pdf: return ("创建 PDF", "doc.richtext")
        case .print: return ("打印", "printer")
        case .qrCode: return ("网址二维码", "qrcode")
        case .qrScan: return ("扫描二维码", "qrcode.viewfinder")
        case .share: return ("分享", "square.and.arrow.up")
        case .newTab: return ("新标签页", "plus.square.on.square")
        case .privateTab: return ("无痕标签页", "hand.raised")
        case .reopen: return ("恢复最近关闭", "arrow.uturn.backward")
        case .allTabs: return ("全部标签", "square.on.square")
        case .closeTab: return ("关闭这个标签", "xmark")
        case .closeOthers: return ("关闭其他标签", "xmark.square")
        case .home: return ("回到首页", "house")
        case .scripts: return ("用户脚本", "curlybraces")
        case .commands: return ("脚本命令", "terminal")
        case .sync: return ("脚本同步", "arrow.triangle.2.circlepath")
        case .extensions: return ("扩展", "puzzlepiece.extension")
        case .extensionMenu: return ("扩展菜单", "puzzlepiece.extension.fill")
        case .blocking: return ("内容拦截", "shield.lefthalf.filled")
        case .autofill: return ("自动填充", "key")
        case .console: return ("网页检查器", "ladybug")
        case .bookmarks: return ("书签", "book")
        case .history: return ("历史记录", "clock")
        case .addBookmark: return ("添加书签", "bookmark")
        case .addFavorite: return ("加到个人收藏", "star")
        case .downloads: return ("下载", "arrow.down.circle")
        case .profiles: return ("身份", "person.2")
        case .toolbar: return ("按钮与手势", "hammer")
        case .settings: return ("设置", "gearshape")
        }
    }

    /// Entries that open a small menu of choices instead of acting at once.
    var hasMenu: Bool {
        switch self {
        case .dark, .refresh, .commands, .extensionMenu, .video, .autofill: return true
        default: return false
        }
    }

    private var needsPage: Bool {
        switch self {
        case .translate, .reader, .desktop, .dark, .find, .hide, .refresh, .zoom, .scrollTop, .site, .media, .images, .video, .pip, .fullscreen,
             .playPause, .pdf, .print, .qrCode, .share, .home, .commands, .extensionMenu, .autofill, .console, .addBookmark, .addFavorite: return true
        default: return false
        }
    }

    @MainActor func available(_ tab: BrowserTab, _ manager: TabManager) -> Bool {
        if needsPage && tab.isHome { return false }
        switch self {
        case .reopen: return !manager.recentlyClosed.isEmpty
        case .closeOthers: return manager.visibleTabs.count > 1
        default: return true
        }
    }

    @MainActor func status(_ tab: BrowserTab, _ manager: TabManager) -> String {
        let services = AppServices.shared, profile = tab.profile
        func count(_ value: Int) -> String { value == 0 ? "" : "\(value)" }
        switch self {
        case .translate: if case .translated(let original) = tab.translation { return original ? "看译文" : "看原文" }; return ""
        case .desktop: return tab.desktopMode ? "开" : "关"
        case .dark: return SlantSite(tab: tab).darkSummary
        case .refresh: return tab.autoRefreshInterval.map { PageActions.refreshTitle(Int($0)) } ?? "关"
        case .media: return count(tab.sniffedMedia.count)
        case .reopen: return manager.recentlyClosed.first.map { String($0.title.prefix(8)) } ?? ""
        case .allTabs: return "\(manager.tabs.count)"
        case .scripts: return "\(profile.userscripts.scripts.filter(\.enabled).count) / \(profile.userscripts.scripts.count)"
        case .commands: return count(tab.menuCommands.count)
        case .sync: return ScriptSyncService.shared.config().enabled ? "开" : "关"
        case .extensions: return "\(profile.extensions.records.filter(\.enabled).count) / \(profile.extensions.records.count)"
        case .blocking: return services.prefs.adBlockEnabled ? "开" : "关"
        case .bookmarks: return count(profile.bookmarks.nodes.filter { !$0.isFolder }.count)
        case .profiles: return profile.info.name
        default: return ""
        }
    }

    /// `remember`: list it under 最近用过 on the "全部功能" page.
    @MainActor func perform(_ c: ToolbarActionContext, remember: Bool = true) {
        let tab = c.tab, manager = c.manager
        guard available(tab, manager) else { return }
        if remember { AppServices.shared.prefs.noteRecentTool(rawValue) }
        switch self {
        case .translate: PageActions.translate(tab)
        case .reader: c.sheet.wrappedValue = .reader
        case .desktop: tab.toggleDesktopMode()
        case .find: PageActions.findInPage(tab)
        case .hide: PageActions.elementPicker(tab)
        case .zoom: PageActions.resetZoom(tab)
        case .scrollTop: QuickActions.perform(.scrollToTop, c)
        case .site: c.sheet.wrappedValue = .siteSettings
        case .media: c.sheet.wrappedValue = .media
        case .images: c.sheet.wrappedValue = .images
        case .pip: PageActions.videoAction(tab, "pip")
        case .fullscreen: PageActions.videoAction(tab, "fullscreen")
        case .playPause: PageActions.videoAction(tab, "play")
        case .pdf: PageActions.createPDF(tab)
        case .print: PageActions.print(tab)
        case .qrCode: if let url = tab.url { c.sheet.wrappedValue = .qrCode(url.absoluteString) }
        case .qrScan: c.sheet.wrappedValue = .qrScanner
        case .share: PageActions.share(tab)
        case .newTab: manager.newTab()
        case .privateTab: manager.newTab(isPrivate: true)
        case .reopen: manager.reopenLastClosed()
        case .allTabs: QuickActions.perform(.tabSwitcher, c)
        case .closeTab: manager.close(tab)
        case .closeOthers: manager.closeOthers(than: tab)
        case .home: tab.goHome()
        case .scripts: c.sheet.wrappedValue = .userscripts
        case .sync: c.sheet.wrappedValue = .scriptSync
        case .extensions: c.sheet.wrappedValue = .extensions
        case .blocking: c.sheet.wrappedValue = .adblock
        case .console: c.sheet.wrappedValue = .console
        case .bookmarks: c.sheet.wrappedValue = .bookmarks
        case .history: c.sheet.wrappedValue = .history
        case .addBookmark: PageActions.addBookmark(tab)
        case .addFavorite: PageActions.addBookmark(tab, favorites: true)
        case .downloads: c.sheet.wrappedValue = .downloads
        case .profiles: c.sheet.wrappedValue = .profiles
        case .toolbar: c.showCustomize.wrappedValue = true
        case .settings: c.sheet.wrappedValue = .settings
        case .dark, .refresh, .commands, .extensionMenu, .video, .autofill: break // choices come from SlantActionMenu
        }
    }
}

/// Rows of the entries that offer choices, read when the menu opens. `run` closes the panel or page
/// first, then performs the choice.
@MainActor enum SlantActionMenu {
    private typealias M = MenuBuilder

    static func rows(_ action: SlantAction, tab: BrowserTab, sheet: Binding<BrowserSheet?>, run: @escaping (@escaping () -> Void) -> Void) -> [UIMenuElement] {
        func item(_ title: String, icon: String? = nil, image: UIImage? = nil, checked: Bool = false, disabled: Bool = false, _ choose: @escaping () -> Void) -> UIAction {
            M.item(title, icon: icon, image: image, checked: checked, disabled: disabled) { run(choose) }
        }
        switch action {
        case .dark:
            let current = tab.siteSettings.darkMode ?? .auto
            return [
                item("跟随全局设置", checked: current == .auto) { tab.setPageDarkMode(nil) },
                item("本网站始终开启", checked: current == .on) { tab.setPageDarkMode(.on) },
                item("本网站始终关闭", checked: current == .off) { tab.setPageDarkMode(.off) },
            ]
        case .refresh:
            let interval = Int(tab.autoRefreshInterval ?? 0)
            return [0, 5, 10, 30, 60, 300].map { seconds in
                item(PageActions.refreshTitle(seconds), checked: interval == seconds) { tab.autoRefreshInterval = seconds == 0 ? nil : TimeInterval(seconds) }
            } + [item("自定义…") { PageActions.askCustomRefresh(tab) }]
        case .commands:
            let commands: [UIMenuElement] = tab.menuCommands.isEmpty
                ? [M.note("此页面没有脚本命令")]
                : tab.menuCommands.map { command in item("\(command.title)  ·  \(command.scriptName)") { tab.runMenuCommand(command) } }
            return commands + [M.section([item("管理用户脚本", icon: "gearshape") { sheet.wrappedValue = .userscripts }])]
        case .extensionMenu:
            guard let runtime = tab.profile.extensions else { return [M.note("没有启用的扩展")] }
            var rows: [UIMenuElement] = runtime.toolbarExtensions.map { ext in
                item(ext.displayName, image: PageMenuButton.menuImage(ext.actionState(for: tab.numericID).icon ?? ext.icon)) { runtime.performAction(ext, tab: tab) }
            }
            let entries = runtime.contextMenuEntries(for: ["page", "all", "frame"], tab: tab, linkURL: nil)
            if !entries.isEmpty {
                rows.append(M.section(entries.map { entry in
                    item(entry.title, image: PageMenuButton.menuImage(entry.image), checked: entry.checked, disabled: !entry.enabled) { entry.run() }
                }))
            }
            if rows.isEmpty { rows = [M.note("没有启用的扩展")] }
            return rows + [M.section([item("管理扩展", icon: "gearshape") { sheet.wrappedValue = .extensions }])]
        case .video:
            return [
                item("画中画", icon: "pip.enter") { PageActions.videoAction(tab, "pip") },
                item("全屏", icon: "arrow.up.left.and.arrow.down.right") { PageActions.videoAction(tab, "fullscreen") },
                item("播放 / 暂停", icon: "playpause") { PageActions.videoAction(tab, "play") },
            ]
        case .autofill:
            return [
                item("填充密码", icon: "key") { AutofillCoordinator.fillLogin(tab) },
                item("填充个人信息", icon: "person.text.rectangle") { AutofillCoordinator.fillProfile(tab) },
            ] + AppServices.shared.autofill.cards.map { card in
                item("填充 \(card.nickname.isEmpty ? card.masked : card.nickname)", icon: "creditcard") { AutofillCoordinator.fillCard(tab, card: card) }
            }
        default: return []
        }
    }
}

/// State of the current site for the six switches, read from the same stores as 网站设置.
@MainActor struct SlantSite {
    let tab: BrowserTab
    private var prefs: Preferences { AppServices.shared.prefs }
    private var adBlock: AdBlockEngine { AppServices.shared.adBlock }
    private var site: SiteSettings { tab.siteSettings }

    /// Rikugan's own page scripts are off here, so dark mode, translation and reader cannot run.
    var compatibility: Bool { !tab.isHome && site.compatibilityMode == true }

    private var darkSetting: TriState { (tab.isHome ? nil : site.darkMode) ?? prefs.pageDarkMode }
    var dark: Bool {
        guard !compatibility else { return false }
        return darkSetting == .on || (darkSetting == .auto && UITraitCollection.current.userInterfaceStyle == .dark)
    }
    var darkSummary: String {
        if !tab.isHome, let own = site.darkMode, own != .auto { return own == .on ? "本站开" : "本站关" }
        switch prefs.pageDarkMode { case .on: return "全局开"; case .off: return "全局关"; case .auto: return "跟随系统" }
    }
    var blocking: Bool {
        guard prefs.adBlockEnabled else { return false }
        guard !tab.isHome, let host = tab.host else { return true }
        return site.contentBlocking != false && !adBlock.isAllowlisted(host)
    }
    var scripts: Bool { tab.isHome || site.userScriptsEnabled != false }
    var extensions: Bool { !tab.isPrivate && (tab.isHome || site.extensionsEnabled != false) }
    var translated: Bool { if case .translated(let original) = tab.translation { return !original }; return false }

    // On the start page the first two switches change the setting for every site.
    func toggleDark() {
        let next: TriState = dark ? .off : .on
        if tab.isHome || tab.host == nil { AppServices.shared.prefs.pageDarkMode = next } else { tab.setPageDarkMode(next) }
    }
    func toggleBlocking() {
        guard !tab.isHome, let host = tab.host else { AppServices.shared.prefs.adBlockEnabled.toggle(); return }
        if !prefs.adBlockEnabled {
            AppServices.shared.prefs.adBlockEnabled = true
            setBlocking(host, true)
        } else { setBlocking(host, !blocking) }
        reload()
    }
    private func setBlocking(_ host: String, _ on: Bool) {
        adBlock.setAllowlisted(host, !on)
        tab.profile.siteSettings.update(host) { $0.contentBlocking = on ? nil : false }
    }
    func toggleScripts() { change { $0.userScriptsEnabled = $0.userScriptsEnabled == false ? nil : false } }
    func toggleExtensions() { change { $0.extensionsEnabled = $0.extensionsEnabled == false ? nil : false } }
    private func change(_ edit: (inout SiteSettings) -> Void) {
        guard let host = tab.host else { return }
        tab.profile.siteSettings.update(host, edit)
        reload()
    }
    private func reload() {
        tab.markInjected(for: URL(string: "about:invalid")!)
        tab.reload()
    }
}

enum SlantText {
    static func host(_ address: String) -> String {
        guard let host = URL(string: address)?.host else { return address }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
    static func ago(_ date: Date, now: Date = Date()) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "刚刚" }
        if seconds < 3600 { return "\(Int(seconds / 60)) 分钟前" }
        if Calendar.current.isDate(date, inSameDayAs: now) { return "\(Int(seconds / 3600)) 小时前" }
        if let day = Calendar.current.date(byAdding: .day, value: -1, to: now), Calendar.current.isDate(date, inSameDayAs: day) { return "昨天" }
        return "\(max(1, Int(seconds / 86400))) 天前"
    }
}
