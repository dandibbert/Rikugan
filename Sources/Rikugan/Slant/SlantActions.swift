import SwiftUI
import UIKit

/// Tools of the slanted interface's panel. Which of them the panel shows, and in which order, is
/// PanelLayout; both interfaces run the same code (PageActions, QuickActions, BrowserSheet).
enum SlantAction: String, CaseIterable, Identifiable {
    case desktop, find, hide, refresh, zoom, scrollTop, site
    case media, images, video, pip, fullscreen, playPause, pdf, print, qrCode, qrScan, share
    case newTab, privateTab, reopen, allTabs, closeTab, closeOthers, home, forward
    case scripts, sync, extensions, blocking, autofill, console
    case bookmarks, history, addBookmark, addFavorite, downloads
    case profiles, toolbar, settings
    var id: String { rawValue }

    /// Names that fit under an icon.
    var short: String {
        switch self {
        case .newTab: return "新标签"
        case .privateTab: return "无痕"
        case .addBookmark: return "加书签"
        case .addFavorite: return "加收藏"
        case .find: return "查找"
        case .desktop: return "桌面版"
        case .media: return "媒体"
        case .images: return "图片"
        case .playPause: return "播放暂停"
        case .console: return "检查器"
        case .pdf: return "存 PDF"
        case .qrCode: return "二维码"
        case .qrScan: return "扫码"
        case .history: return "历史"
        case .scrollTop: return "回顶部"
        case .reopen: return "恢复关闭"
        case .closeTab: return "关闭标签"
        case .closeOthers: return "关闭其他"
        case .home: return "回首页"
        case .scripts: return "脚本管理"
        case .extensions: return "扩展管理"
        case .blocking: return "拦截规则"
        case .toolbar: return "按钮设置"
        default: return title
        }
    }

    /// Tools whose choices open inside the panel.
    var page: SlantPage? {
        switch self {
        case .refresh: return .refresh
        case .autofill: return .autofill
        case .video: return .video
        default: return nil
        }
    }

    var title: String { info.0 }
    var symbol: String { info.1 }
    private var info: (String, String) {
        switch self {
        case .desktop: return ("桌面版网站", "desktopcomputer")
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
        case .forward: return ("前进", "chevron.forward")
        case .scripts: return ("用户脚本", "curlybraces")
        case .sync: return ("脚本同步", "arrow.triangle.2.circlepath")
        case .extensions: return ("扩展", "puzzlepiece.extension")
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

    private var needsPage: Bool {
        switch self {
        case .desktop, .find, .hide, .refresh, .zoom, .scrollTop, .site, .media, .images, .video, .pip, .fullscreen,
             .playPause, .pdf, .print, .qrCode, .share, .home, .autofill, .console, .addBookmark, .addFavorite: return true
        default: return false
        }
    }

    @MainActor func available(_ tab: BrowserTab, _ manager: TabManager) -> Bool {
        if needsPage && tab.isHome { return false }
        switch self {
        case .reopen: return !manager.recentlyClosed.isEmpty
        case .closeOthers: return manager.visibleTabs.count > 1
        case .forward: return tab.canGoForward
        default: return true
        }
    }

    /// Something worth a number on the icon.
    @MainActor func count(_ tab: BrowserTab) -> Int { self == .media ? tab.sniffedMedia.count : 0 }
    @MainActor func isOn(_ tab: BrowserTab) -> Bool {
        switch self {
        case .desktop: return tab.desktopMode
        case .refresh: return tab.autoRefreshInterval != nil
        default: return false
        }
    }

    @MainActor func perform(_ c: ToolbarActionContext) {
        let tab = c.tab, manager = c.manager
        guard available(tab, manager) else { return }
        switch self {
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
        case .forward: tab.goForward()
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
        case .refresh, .autofill, .video: break // choices open inside the panel, see `page`
        }
    }
}

/// Pages of the panel above the address bar.
enum SlantPage: String {
    case main, more, arrange
    case dark, blocking, scripts, extensions, translate, reader
    case refresh, autofill, video
}

/// The six switches. The raw values are the ids stored in PanelLayout.switches.
enum SlantToggle: String, CaseIterable, Identifiable {
    case dark, blocking, scripts, extensions, translate, reader
    var id: String { rawValue }
    var title: String {
        switch self {
        case .dark: return "外观"
        case .blocking: return "拦截"
        case .scripts: return "脚本"
        case .extensions: return "扩展"
        case .translate: return "翻译"
        case .reader: return "阅读"
        }
    }
    var page: SlantPage { SlantPage(rawValue: rawValue)! }
    /// Full management page behind a long press; reading options are all in the panel.
    var sheet: BrowserSheet? {
        switch self {
        case .dark: return .darkMode
        case .blocking: return .adblock
        case .scripts: return .userscripts
        case .extensions: return .extensions
        case .translate: return .translation
        case .reader: return nil
        }
    }
    @MainActor func isOn(_ site: SlantSite) -> Bool {
        switch self {
        case .dark: return site.dark
        case .blocking: return site.blocking
        case .scripts: return site.scripts
        case .extensions: return site.extensions
        case .translate: return site.translated
        case .reader: return false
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
    func reload() {
        guard !tab.isHome else { return }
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
