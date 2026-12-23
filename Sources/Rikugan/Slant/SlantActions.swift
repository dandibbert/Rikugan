import SwiftUI
import UIKit

/// Entries of the slanted interface's "全部功能" page. Together they cover the classic page menu;
/// both interfaces run the same code (PageActions, QuickActions, BrowserSheet).
enum SlantAction: String, CaseIterable, Identifiable {
    case translate, reader, desktop, dark, find, hide, refresh, zoom, scrollTop, site
    case media, images, pip, fullscreen, playPause, pdf, print, qrCode, qrScan, share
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
        case .dark, .refresh, .commands, .extensionMenu, .autofill: return true
        default: return false
        }
    }

    private var needsPage: Bool {
        switch self {
        case .translate, .reader, .desktop, .dark, .find, .hide, .refresh, .zoom, .scrollTop, .site, .media, .images, .pip, .fullscreen,
             .playPause, .pdf, .print, .qrCode, .share, .home, .commands, .extensionMenu, .autofill, .console, .addBookmark, .addFavorite: return true
        default: return false
        }
    }

    @MainActor func available(_ tab: BrowserTab, _ manager: TabManager) -> Bool {
        if needsPage && tab.isHome { return false }
        switch self {
        case .reopen: return !manager.recentlyClosed.isEmpty
        case .closeOthers: return manager.visibleTabs.count > 1
        case .extensionMenu: return !tab.isPrivate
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

    @MainActor func perform(_ c: ToolbarActionContext) {
        let tab = c.tab, manager = c.manager
        guard available(tab, manager) else { return }
        AppServices.shared.prefs.noteRecentTool(rawValue)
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
        case .dark, .refresh, .commands, .extensionMenu, .autofill: break // choices come from SlantActionMenu
        }
    }
}

/// Rows of the entries that offer choices. `run` closes the page first, then performs the choice.
struct SlantActionMenu: View {
    let action: SlantAction
    @ObservedObject var tab: BrowserTab
    let run: (@escaping () -> Void) -> Void
    @EnvironmentObject private var autofill: AutofillStore

    var body: some View {
        switch action {
        case .dark:
            let current = tab.siteSettings.darkMode ?? .auto
            check("跟随全局设置", current == .auto) { tab.setPageDarkMode(nil) }
            check("本网站始终开启", current == .on) { tab.setPageDarkMode(.on) }
            check("本网站始终关闭", current == .off) { tab.setPageDarkMode(.off) }
        case .refresh:
            let interval = Int(tab.autoRefreshInterval ?? 0)
            ForEach([0, 5, 10, 30, 60, 300], id: \.self) { seconds in
                check(PageActions.refreshTitle(seconds), interval == seconds) { tab.autoRefreshInterval = seconds == 0 ? nil : TimeInterval(seconds) }
            }
            Button("自定义…") { run { PageActions.askCustomRefresh(tab) } }
        case .commands:
            if tab.menuCommands.isEmpty { Text("此页面没有脚本命令") }
            ForEach(tab.menuCommands) { command in
                Button("\(command.title)  ·  \(command.scriptName)") { run { tab.runMenuCommand(command) } }
            }
        case .extensionMenu:
            let entries = tab.profile.extensions.contextMenuEntries(for: ["page", "all", "frame"], tab: tab, linkURL: nil)
            if entries.isEmpty { Text("此页面没有扩展菜单") }
            ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                check(entry.title, entry.checked) { entry.run() }.disabled(!entry.enabled)
            }
        case .autofill:
            Button("填充密码") { run { AutofillCoordinator.fillLogin(tab) } }
            Button("填充个人信息") { run { AutofillCoordinator.fillProfile(tab) } }
            ForEach(autofill.cards) { card in
                Button("填充 \(card.nickname.isEmpty ? card.masked : card.nickname)") { run { AutofillCoordinator.fillCard(tab, card: card) } }
            }
        default: EmptyView()
        }
    }

    @ViewBuilder private func check(_ title: String, _ on: Bool, _ choose: @escaping () -> Void) -> some View {
        Button { run(choose) } label: { if on { Label(title, systemImage: "checkmark") } else { Text(title) } }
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
        switch prefs.pageDarkMode { case .on: return "全部网站开"; case .off: return "全部网站关"; case .auto: return "跟随系统" }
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
