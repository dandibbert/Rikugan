import SwiftUI
import WebKit

/// Page menu (spec §30) with page tools, userscript commands, extensions, AdBlock, media and sharing.
struct PageMenuButton: View {
    @ObservedObject var tab: BrowserTab
    @EnvironmentObject private var services: AppServices
    @EnvironmentObject private var manager: TabManager
    @EnvironmentObject private var runtime: ExtensionRuntime
    @EnvironmentObject private var adBlock: AdBlockEngine
    @EnvironmentObject private var autofill: AutofillStore
    @Binding var sheet: BrowserSheet?
    @Binding var importKind: BrowserView.ImportKind?

    private var siteDark: TriState? { tab.profile.siteSettings.settings(for: tab.host).darkMode }

    var body: some View {
        // Built when it opens (see DeferredMenuButton): the tab publishes script, extension and
        // media changes all the time, and a SwiftUI Menu rebuilt while open wraps and jumps.
        DeferredMenuButton(icon: "ellipsis.circle", accessibilityLabel: "更多", accessibilityIdentifier: "pageMenu") { topLevel() }
            .fixedSize()
    }

    private typealias M = MenuBuilder

    // Short top level; page tools, add-ons, media / files and settings each live in their own
    // submenu so the common actions are one tap away.
    private func topLevel() -> [UIMenuElement] {
        var sections: [UIMenuElement] = []
        var first: [UIMenuElement] = [
            M.item("新标签页", icon: "plus.square.on.square") { manager.newTab() },
            M.item("无痕标签页", icon: "hand.raised") { manager.newTab(isPrivate: true) },
        ]
        if !tab.isHome {
            first.append(M.item("分享", icon: "square.and.arrow.up") { PageActions.share(tab) })
            first.append(M.item("添加书签", icon: "book") { PageActions.addBookmark(tab) })
        }
        sections.append(M.section(first))
        if !tab.isHome {
            let running = tab.injectedScripts.count
            // The running-script count is a badge on the icon rather than part of the title.
            let addOnsIcon = running > 0 ? Icons.badged("puzzlepiece.extension", count: running) : nil
            let addOnsMenu = M.submenu("脚本 / 扩展 / 拦截", icon: "puzzlepiece.extension", image: addOnsIcon) { self.addOns() }
            if running > 0 { addOnsMenu.accessibilityLabel = "脚本 / 扩展 / 拦截，\(running) 个脚本运行中" }
            sections.append(M.section([
                M.submenu("网页工具", icon: "wrench.and.screwdriver") { pageTools() },
                addOnsMenu,
                M.submenu("媒体与文件" + (tab.sniffedMedia.isEmpty ? "" : "（\(tab.sniffedMedia.count)）"), icon: "play.rectangle.on.rectangle") { mediaAndFiles() },
            ]))
        }
        var last: [UIMenuElement] = [
            M.item("书签与历史", icon: "clock") { sheet = .bookmarks },
            M.item("下载", icon: "arrow.down.circle") { sheet = .downloads },
        ]
        if !tab.isHome { last.append(M.item("网站设置", icon: "slider.horizontal.3") { sheet = .siteSettings }) }
        last.append(M.item("设置", icon: "gearshape") { sheet = .settings })
        sections.append(M.section(last))
        return sections
    }

    // MARK: Submenus

    private func pageTools() -> [UIMenuElement] {
        let darkChoices: [(String, TriState)] = [("跟随全局设置", .auto), ("本网站始终开启", .on), ("本网站始终关闭", .off)]
        let current = siteDark ?? .auto
        let dark = UIMenu(title: "网页深色模式：" + darkModeSummary, image: Icons.uiImage("moon"), options: .singleSelection,
                          children: darkChoices.map { title, value in
                              M.item(title, checked: current == value) { tab.setPageDarkMode(value == .auto ? nil : value) }
                          })
        let tools = M.section([
            M.item("页内查找", icon: "doc.text.magnifyingglass") { PageActions.findInPage(tab) },
            M.item(translateTitle, icon: "character.bubble") { PageActions.translate(tab) },
            M.item("阅读模式", icon: "doc.plaintext") { sheet = .reader },
            dark,
            M.item(tab.desktopMode ? "请求移动版网站" : "请求桌面版网站", icon: tab.desktopMode ? "iphone" : "desktopcomputer") { tab.toggleDesktopMode() },
            M.item("复位页面缩放", icon: "arrow.up.left.and.arrow.down.right") { PageActions.resetZoom(tab) },
        ])
        let interval = Int(tab.autoRefreshInterval ?? 0)
        var refresh: [UIMenuElement] = [0, 5, 10, 30, 60, 300].map { seconds in
            M.item(refreshTitle(seconds), checked: interval == seconds) { tab.autoRefreshInterval = seconds == 0 ? nil : TimeInterval(seconds) }
        }
        refresh.append(M.item("自定义…") { askCustomRefresh() })
        var fill: [UIMenuElement] = [
            M.item("填充密码", icon: "key") { AutofillCoordinator.fillLogin(tab) },
            M.item("填充个人信息", icon: "person.text.rectangle") { AutofillCoordinator.fillProfile(tab) },
        ]
        for card in autofill.cards {
            fill.append(M.item("填充 \(card.nickname.isEmpty ? card.masked : card.nickname)", icon: "creditcard") { AutofillCoordinator.fillCard(tab, card: card) })
        }
        var qr: [UIMenuElement] = []
        if let url = tab.url { qr.append(M.item("当前网址二维码", icon: "qrcode") { sheet = .qrCode(url.absoluteString) }) }
        qr.append(M.item("扫描二维码", icon: "qrcode.viewfinder") { sheet = .qrScanner })
        let more = M.section([
            UIMenu(title: tab.autoRefreshInterval == nil ? "定时刷新" : "定时刷新（\(interval) 秒）", image: Icons.uiImage("timer"), children: refresh),
            UIMenu(title: "自动填充", image: Icons.uiImage("rectangle.and.pencil.and.ellipsis"), children: fill),
            M.item("打印", icon: "printer") { PageActions.print(tab) },
            M.item("创建 PDF", icon: "doc.richtext") { PageActions.createPDF(tab) },
            UIMenu(title: "二维码", image: Icons.uiImage("qrcode"), children: qr),
            M.item("添加到个人收藏", icon: "star") { PageActions.addBookmark(tab, favorites: true) },
            M.item("网页检查器", icon: "ladybug") { sheet = .console },
        ])
        return [tools, more]
    }

    private func addOns() -> [UIMenuElement] {
        let running = tab.injectedScripts.count
        let scripts = M.submenu("用户脚本" + (running == 0 ? "" : "（\(running) 个运行中）"), icon: "curlybraces") {
            // Commands are read when this submenu opens: scripts register them at any time.
            var items: [UIMenuElement] = tab.menuCommands.isEmpty
                ? [M.note("此页面没有脚本命令")]
                : tab.menuCommands.map { command in M.item("\(command.title)  ·  \(command.scriptName)") { tab.runMenuCommand(command) } }
            items.append(M.section([M.item("管理用户脚本", icon: "gearshape") { sheet = .userscripts }]))
            return items
        }
        let extensions = M.submenu("扩展", icon: "puzzlepiece.extension") {
            var items: [UIMenuElement] = runtime.toolbarExtensions.map { ext in
                M.item(ext.displayName, image: Self.menuImage(ext.actionState(for: tab.numericID).icon ?? ext.icon)) { runtime.performAction(ext, tab: tab) }
            }
            let entries = runtime.contextMenuEntries(for: ["page", "all", "frame"], tab: tab, linkURL: nil)
            if !entries.isEmpty {
                items.append(M.section(entries.map { entry in
                    M.item(entry.title, image: Self.menuImage(entry.image), checked: entry.checked, disabled: !entry.enabled) { entry.run() }
                }))
            }
            items.append(M.section([M.item("管理扩展", icon: "gearshape") { sheet = .extensions }]))
            return items
        }
        let blocking = M.submenu("广告拦截", icon: "shield.lefthalf.filled") {
            var items: [UIMenuElement] = []
            if let host = tab.host {
                items.append(M.item(adBlock.isAllowlisted(host) ? "在此网站启用拦截" : "在此网站停用拦截", icon: "shield.slash") { PageActions.toggleSiteAdBlock(tab) })
            }
            items.append(M.item("隐藏网页元素", icon: "eye.slash") { PageActions.elementPicker(tab) })
            items.append(M.item("内容拦截设置", icon: "gearshape") { sheet = .adblock })
            return items
        }
        return [scripts, extensions, blocking]
    }

    private func mediaAndFiles() -> [UIMenuElement] {
        [
            M.item("媒体资源" + (tab.sniffedMedia.isEmpty ? "" : "（\(tab.sniffedMedia.count)）"), icon: "play.rectangle.on.rectangle") { sheet = .media },
            M.item("查看图片", icon: "photo.on.rectangle") { sheet = .images },
            UIMenu(title: "视频", image: Icons.uiImage("video"), children: [
                M.item("画中画", icon: "pip.enter") { PageActions.videoAction(tab, "pip") },
                M.item("全屏", icon: "arrow.up.left.and.arrow.down.right") { PageActions.videoAction(tab, "fullscreen") },
                M.item("播放 / 暂停", icon: "playpause") { PageActions.videoAction(tab, "play") },
            ]),
        ]
    }

    /// Extension icons at menu size (the SwiftUI menu used the same 22 pt thumbnail).
    private static func menuImage(_ image: UIImage?) -> UIImage? {
        guard let image else { return Icons.uiImage("puzzlepiece.extension") }
        return image.preparingThumbnail(of: CGSize(width: 22, height: 22)) ?? image
    }

    private var darkModeSummary: String {
        switch siteDark {
        case .on?: return "本网站开"
        case .off?: return "本网站关"
        default:
            switch services.prefs.pageDarkMode {
            case .on: return "全局开"
            case .off: return "全局关"
            case .auto: return "跟随系统"
            }
        }
    }

    private var translateTitle: String {
        switch tab.translation {
        case .translated(let original): return original ? "显示译文" : "显示原文"
        case .translating: return "正在翻译…"
        default: return "翻译网页"
        }
    }

    private func refreshTitle(_ seconds: Int) -> String {
        switch seconds {
        case 0: return "关闭"
        case 60: return "1 分钟"
        case 300: return "5 分钟"
        default: return "\(seconds) 秒"
        }
    }

    private func askCustomRefresh() {
        let alert = UIAlertController(title: "定时刷新", message: "刷新间隔（秒）。仅在应用处于前台时生效。", preferredStyle: .alert)
        alert.addTextField { $0.keyboardType = .numberPad; $0.placeholder = "例如 15" }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "开始", style: .default) { _ in
            if let value = Double(alert.textFields?.first?.text ?? ""), value >= 1 { tab.autoRefreshInterval = value }
        })
        Presenter.present(alert, from: tab.webView)
    }
}

