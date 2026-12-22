import SwiftUI
import WebKit

// MARK: - Everything the page can do

enum SlantAction: String, CaseIterable, Identifiable {
    case translate, reader, desktop, dark, find, hide, refresh, site
    case media, images, pip, pdf, print, qr, share
    case newTab, privateTab, reopen, allTabs, closeTab, closeOthers, home
    case scripts, extensions, blocking, commands, autofill, console, fonts, matrix
    case bookmarks, history, addBookmark, downloads
    case identity, settings
    var id: String { rawValue }

    static let groups: [(title: String, actions: [SlantAction])] = [
        ("页面", [.translate, .reader, .desktop, .dark, .find, .hide, .refresh, .site]),
        ("提取", [.media, .images, .pip, .pdf, .print, .qr, .share]),
        ("标签", [.newTab, .privateTab, .reopen, .allTabs, .closeTab, .closeOthers, .home]),
        ("能力", [.scripts, .extensions, .blocking, .commands, .autofill, .console, .fonts, .matrix]),
        ("资料", [.bookmarks, .history, .addBookmark, .downloads]),
        ("我的", [.identity, .settings])
    ]
    var title: String { info.0 }
    var symbol: String { info.1 }
    private var info: (String, String) {
        switch self {
        case .translate: return ("翻译网页", "character.book.closed")
        case .reader: return ("阅读模式", "text.alignleft")
        case .desktop: return ("桌面版", "desktopcomputer")
        case .dark: return ("网页夜间", "moon")
        case .find: return ("页内查找", "magnifyingglass")
        case .hide: return ("隐藏元素", "eye.slash")
        case .refresh: return ("定时刷新", "timer")
        case .site: return ("此网站", "slider.horizontal.3")
        case .media: return ("媒体", "play.rectangle")
        case .images: return ("图片", "photo")
        case .pip: return ("画中画", "pip")
        case .pdf: return ("创建 PDF", "doc.richtext")
        case .print: return ("打印", "printer")
        case .qr: return ("二维码", "qrcode")
        case .share: return ("分享", "square.and.arrow.up")
        case .newTab: return ("新标签页", "plus")
        case .privateTab: return ("无痕标签页", "eyeglasses")
        case .reopen: return ("恢复最近关闭", "arrow.uturn.backward")
        case .allTabs: return ("全部标签", "square.on.square")
        case .closeTab: return ("关闭这个标签", "xmark")
        case .closeOthers: return ("关闭其他标签", "xmark.square")
        case .home: return ("回到首页", "house")
        case .scripts: return ("用户脚本", "curlybraces")
        case .extensions: return ("扩展", "puzzlepiece.extension")
        case .blocking: return ("内容拦截", "hand.raised")
        case .commands: return ("脚本菜单", "terminal")
        case .autofill: return ("自动填充", "person.crop.rectangle")
        case .console: return ("实验控制台", "terminal.fill")
        case .fonts: return ("网页字体", "textformat")
        case .matrix: return ("扩展 API", "checklist")
        case .bookmarks: return ("书签", "book")
        case .history: return ("历史", "clock")
        case .addBookmark: return ("添加书签", "bookmark")
        case .downloads: return ("下载", "arrow.down.circle")
        case .identity: return ("身份空间", "person.2")
        case .settings: return ("设置", "gearshape")
        }
    }
    var needsPage: Bool {
        switch self {
        case .translate, .reader, .desktop, .find, .hide, .site, .refresh, .media, .images, .pip, .pdf, .print, .qr, .share, .home, .console, .addBookmark: return true
        default: return false
        }
    }
    @MainActor func available(_ tab: BrowserTab, _ session: BrowserSession) -> Bool {
        if needsPage && tab.isHome { return false }
        switch self {
        case .reopen: return !session.profile.closedTabs.isEmpty
        case .closeOthers: return session.tabs.count > 1
        default: return true
        }
    }
    @MainActor func status(_ tab: BrowserTab, _ session: BrowserSession) -> String {
        let profile = session.profile
        switch self {
        case .translate: return tab.translated ? "已翻译" : ""
        case .desktop: return tab.desktop ? "开" : "关"
        case .dark: return SlantText.dark(tab.darkMode)
        case .refresh: return tab.autoRefreshSeconds > 0 ? "\(tab.autoRefreshSeconds) 秒" : "关"
        case .allTabs: return "\(session.tabs.count)"
        case .reopen: return profile.closedTabs.first.map { String($0.title.prefix(8)) } ?? ""
        case .scripts: return "\(profile.scripts.filter(\.enabled).count) / \(profile.scripts.count)"
        case .extensions: return "\(profile.extensions.filter(\.enabled).count) / \(profile.extensions.count)"
        case .blocking: return profile.settings.contentBlocking ? "开" : "关"
        case .commands: let count = session.commands.filter { $0.tabID == tab.id }.count; return count == 0 ? "" : "\(count)"
        case .bookmarks: return "\(profile.bookmarks.count)"
        case .history: return "\(profile.history.count)"
        case .downloads: return profile.downloads.isEmpty ? "" : "\(profile.downloads.count)"
        case .identity: return profile.name
        default: return ""
        }
    }
}

enum SlantText {
    static func dark(_ mode: String) -> String { mode == "on" ? "始终" : (mode == "auto" ? "自动" : "关") }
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
    /// Most recent first, no repeats, at most six.
    static func recent(_ list: [String]?, adding id: String) -> [String] { Array(([id] + (list ?? []).filter { $0 != id }).prefix(6)) }
}

// MARK: - Browser page pieces

extension BrowserPage {
    func perform(_ action: SlantAction) {
        guard action.available(tab, session) else { return }
        model.updateProfile(session.profileID) { $0.settings.recentTools = SlantText.recent($0.settings.recentTools, adding: action.rawValue) }
        switch action {
        case .translate: tool = .translate
        case .reader: tool = .reader
        case .desktop: tab.toggleDesktop()
        case .dark: cycleAppearance()
        case .find: showFind = true
        case .hide: tab.beginElementPicker()
        case .refresh: tool = .refresh
        case .site: tool = .site
        case .media: tool = .media
        case .images: tool = .images
        case .pip: tab.video("pip")
        case .pdf: Task { if let url = await tab.makePDF() { BrowserPresentation.share([url], from: tab.existingWebView) } }
        case .print: tab.printPage()
        case .qr: tool = .qr
        case .share: share()
        case .newTab: session.addTab()
        case .privateTab: session.addTab(isPrivate: true)
        case .reopen: session.reopenClosed()
        case .allTabs: openPanel(.tabs)
        case .closeTab: session.close(tab)
        case .closeOthers: session.closeOthers(keeping: tab)
        case .home: tab.goHome()
        case .scripts, .extensions: openPanel(.addons)
        case .blocking: tool = .blocking
        case .commands: openPanel(.commands)
        case .autofill: tool = .autofill
        case .console: tool = .console
        case .fonts: tool = .fonts
        case .matrix: tool = .matrix
        case .bookmarks: openPanel(.library)
        case .history: openPanel(.history)
        case .addBookmark: session.addBookmark()
        case .downloads: openPanel(.downloads)
        case .identity: openPanel(.profiles)
        case .settings: openPanel(.settings)
        }
    }
    /// Changes the site's own override when it has one, otherwise the shared setting.
    func cycleAppearance() {
        guard session.profile.site(for: tab.host)?.darkMode != nil else { cycleDark(); return }
        let order = ["off", "auto", "on"]
        let next = order[((order.firstIndex(of: tab.darkMode) ?? -1) + 1) % order.count]
        session.updateSite(tab.host) { $0.darkMode = next }
        tab.applyDecorations()
    }

    var slantChrome: some View {
        HStack(spacing: 8) {
            if !tab.isHome && !addressFocused {
                Button { if tab.canGoBack { tab.webView.goBack() } else { tab.goHome() } } label: {
                    Image(systemName: tab.canGoBack ? "chevron.left" : "house").font(.system(size: 19, weight: .bold)).frame(width: 36, height: 46)
                }.accessibilityLabel(tab.canGoBack ? "后退" : "回到首页").accessibilityIdentifier("browser.back")
            }
            HStack(spacing: 7) {
                if tab.isHome || addressFocused { Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .semibold)).foregroundStyle(Slant.soft) }
                else if tab.isPrivate { Image(systemName: "eyeglasses").font(.system(size: 15, weight: .semibold)).accessibilityLabel("无痕") }
                TextField("搜索或输入网址", text: $input)
                    .font(.system(size: 15)).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .keyboardType(.webSearch).submitLabel(.go).focused($addressFocused)
                    .accessibilityIdentifier("browser.address")
                    .onSubmit { tab.loadInput(input); addressFocused = false }
                if addressFocused {
                    if !input.isEmpty { Button { input = "" } label: { Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).frame(width: 30, height: 44) }.accessibilityLabel("清空地址") }
                } else if !tab.isHome {
                    Button { if tab.isLoading { tab.webView.stopLoading() } else { tab.webView.reload() } } label: {
                        Image(systemName: tab.isLoading ? "xmark" : "arrow.clockwise").font(.system(size: 15, weight: .semibold)).frame(width: 30, height: 44)
                    }.accessibilityLabel(tab.isLoading ? "停止" : "刷新")
                }
            }
            .padding(.leading, 18).padding(.trailing, 12).frame(height: 46)
            .background { SlantBox(fill: Slant.card, stroke: Slant.edge) }
            if addressFocused {
                Button("取消") { addressFocused = false }.font(.system(size: 15, weight: .semibold)).frame(minWidth: 44, minHeight: 44)
            } else {
                Button { trayOpen = false; openPanel(.tabs) } label: {
                    Text("\(session.tabs.count)").font(Font.custom(Slant.fontName, fixedSize: 24)).foregroundStyle(Slant.onBlock)
                        .frame(width: 48, height: 46).background { SlantBox(fill: Slant.block, stroke: Slant.edge, width: 1) }
                }.accessibilityLabel("标签页，共 \(session.tabs.count) 个").accessibilityIdentifier("browser.tabs")
                sixButton
            }
        }
        .buttonStyle(SlantPress()).foregroundStyle(Slant.ink)
        .padding(.leading, 12).padding(.trailing, 14).padding(.top, 9).padding(.bottom, 7)
        .background(Slant.paper)
        .overlay(alignment: barOnTop ? .bottom : .top) {
            GeometryReader { proxy in
                Rectangle().fill(Slant.edge)
                if tab.isLoading { Rectangle().fill(Slant.red).frame(width: proxy.size.width * max(0.04, tab.progress)).animation(reduced ? nil : .linear(duration: 0.15), value: tab.progress) }
            }.frame(height: 4).accessibilityHidden(true)
        }
    }
    private var sixButton: some View {
        Button { trayOpen.toggle() } label: {
            VStack(spacing: 3) {
                Text("六").font(Font.custom(Slant.fontName, fixedSize: 25)).foregroundStyle(Color.white).frame(height: 26)
                HStack(spacing: 3) {
                    ForEach(Array(lamps.enumerated()), id: \.offset) { _, lit in
                        Rectangle().fill(lit ? Color.white : Color.black.opacity(0.42)).frame(width: 5, height: 5)
                    }
                }
            }.frame(width: 66, height: 46).background { SlantBox(fill: Slant.red) }
                .animation(reduced ? nil : Slant.curve(0.16), value: lamps)
        }
        .accessibilityLabel("六项开关").accessibilityValue("已开 \(lamps.filter { $0 }.count) 项").accessibilityIdentifier("browser.six")
        .contextMenu { ForEach(ShortcutCatalog.all, id: \.id) { item in Button(item.title, systemImage: item.symbol) { shortcut(item.id) } } }
    }
    private var lamps: [Bool] {
        [tab.darkMode != "off", tab.blockingAllowed, tab.userscriptsAllowed, tab.extensionsAllowed, tab.translated, tool == .reader]
    }

    @ViewBuilder var slantOverlays: some View {
        ZStack(alignment: .bottom) {
            if trayOpen {
                Color.black.opacity(0.28).contentShape(Rectangle()).onTapGesture { trayOpen = false }
                    .accessibilityLabel("收起面板").accessibilityAddTraits(.isButton).transition(.opacity)
                SlantTray(page: self, tab: tab, session: session).transition(reduced ? .identity : .move(edge: .bottom))
            }
            if addressFocused && !suggestions.isEmpty { slantSuggestions }
        }.animation(Slant.motion(0.26, reduced: reduced), value: trayOpen)
    }
    private var slantSuggestions: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(suggestions) { item in
                    Button { tab.loadInput(item.target); addressFocused = false } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                            Text(item.subtitle).font(.footnote).foregroundStyle(Slant.soft).lineLimit(1)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18).frame(minHeight: 54)
                            .overlay(alignment: .bottom) { Rectangle().fill(Slant.gray).frame(height: 2) }
                    }.buttonStyle(SlantPress())
                }
            }
        }.frame(maxHeight: 270).background(Slant.paper).foregroundStyle(Slant.ink)
            .overlay(alignment: .top) { Rectangle().fill(Slant.red).frame(height: 4) }
    }
    var slantFind: some View {
        HStack(spacing: 6) {
            TextField("在页面中查找", text: $findText).onSubmit { Task { await runFind(1) } }.submitLabel(.search)
                .padding(.horizontal, 18).frame(height: 44).background { SlantBox(fill: Slant.card, stroke: Slant.edge) }
                .accessibilityIdentifier("find.input")
            Text(findTotal == 0 ? "0" : "\(findIndex) / \(findTotal)").font(.footnote.monospacedDigit()).foregroundStyle(Slant.soft)
            Button { Task { await runFind(-1) } } label: { Image(systemName: "chevron.up").frame(width: 38, height: 44) }.accessibilityLabel("上一个")
            Button { Task { await runFind(1) } } label: { Image(systemName: "chevron.down").frame(width: 38, height: 44) }.accessibilityLabel("下一个")
            Button { showFind = false; tab.clearFind() } label: { Image(systemName: "xmark").frame(width: 38, height: 44) }.accessibilityLabel("关闭查找")
        }.font(.system(size: 16, weight: .semibold)).buttonStyle(SlantPress()).foregroundStyle(Slant.ink)
            .padding(.horizontal, 12).padding(.vertical, 8).background(Slant.paper)
            .overlay(alignment: .top) { Rectangle().fill(Slant.edge).frame(height: 4) }
    }
    func slantError(_ error: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            CutTitle(text: "未能载入", size: 34)
            Text(error).font(.subheadline)
            Button { tab.pageError = nil; tab.webView.reload() } label: {
                Text("重新载入").font(.system(size: 16, weight: .bold)).foregroundStyle(Color.white)
                    .padding(.horizontal, 28).frame(height: 46).background { SlantBox(fill: Slant.red) }
            }.buttonStyle(SlantPress())
        }.padding(22).frame(maxWidth: 380, alignment: .leading).background(Slant.paper).overlay { Rectangle().strokeBorder(Slant.edge, lineWidth: 4) }
            .foregroundStyle(Slant.ink).padding(20)
    }
}

// MARK: - The six switches

struct SlantTray: View {
    let page: BrowserPage
    @ObservedObject var tab: BrowserTab
    @ObservedObject var session: BrowserSession
    @EnvironmentObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var arrived = false
    var body: some View {
        Group { if verticalSizeClass == .compact { ScrollView { sheet } } else { sheet } }
        .buttonStyle(SlantPress()).foregroundStyle(Slant.ink)
        .onAppear { arrived = true }
        .accessibilityElement(children: .contain).accessibilityIdentifier("browser.tray")
    }
    private var sheet: some View {
        VStack(spacing: 10) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: sizeClass == .regular || verticalSizeClass == .compact ? 3 : 2), spacing: 8) {
                cell(0, "外观", detail: appearance, on: tab.darkMode != "off", id: "tray.dark") { page.cycleAppearance() }
                cell(1, "拦截", detail: blocking, on: tab.blockingAllowed, id: "tray.blocking") { tab.toggleBlocking() }
                cell(2, "脚本", detail: scripts, on: tab.userscriptsAllowed, id: "tray.scripts") { if tab.isHome { leave { page.openPanel(.addons) } } else { tab.toggleScripts() } }
                cell(3, "扩展", detail: extensions, on: tab.extensionsAllowed, id: "tray.extensions") { if tab.isHome { leave { page.openPanel(.addons) } } else { tab.toggleExtensions() } }
                    .disabled(tab.isPrivate)
                cell(4, "翻译", detail: tab.isHome ? "打开网页后可用" : (tab.translated ? "点按看原文" : "译成\(target)"), on: tab.translated, id: "tray.translate") {
                    if tab.translated { tab.restoreOriginalText() } else { leave { page.perform(.translate) } }
                }.disabled(tab.isHome)
                cell(5, "阅读", detail: tab.isHome ? "打开网页后可用" : "只看正文", on: false, id: "tray.reader") { leave { page.perform(.reader) } }.disabled(tab.isHome)
            }
            if !tab.isHome { ExtensionActionStrip(session: session, tab: tab) }
            if !model.profile.settings.shortcuts.isEmpty {
                HStack(spacing: 8) {
                    ForEach(model.profile.settings.shortcuts, id: \.self) { id in
                        Button { leave { page.shortcut(id) } } label: {
                            Image(systemName: ShortcutCatalog.symbol(id)).font(.system(size: 17, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 44)
                                .background { SlantBox(fill: Slant.gray) }
                        }.accessibilityLabel(ShortcutCatalog.title(id))
                            .disabled(tab.isHome && !["newTab", "closeTab", "dark", "userscripts"].contains(id))
                    }
                }
            }
            HStack(spacing: 0) {
                quick("前进", "chevron.right", enabled: tab.canGoForward) { tab.webView.goForward() }
                quick("新标签", "plus") { session.addTab() }
                quick("查找", "magnifyingglass", enabled: !tab.isHome) { page.perform(.find) }
                quick("分享", "square.and.arrow.up", enabled: !tab.isHome) { page.perform(.share) }
                quick("全部功能", "square.stack.3d.up", id: "tray.everything") { page.everythingOpen = true }
            }
        }
        .frame(maxWidth: 760).frame(maxWidth: .infinity)
        .padding(.horizontal, 16).padding(.top, 44).padding(.bottom, 8)
        .background {
            ZStack {
                SlantLid(left: 22, right: 0).fill(Slant.red)
                SlantLid(left: 30, right: 14).fill(Slant.paper)
                    .offset(y: arrived ? 0 : 40).animation(Slant.motion(0.2, reduced: reduced, delay: 0.05), value: arrived)
            }
        }
    }
    private func leave(_ action: @escaping () -> Void) {
        page.trayOpen = false
        DispatchQueue.main.asyncAfter(deadline: .now() + (reduced ? 0 : 0.12), execute: action)
    }
    private func cell(_ index: Int, _ name: String, detail: String, on: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { SlantSwitch(name: name, detail: detail, on: on) }
            .accessibilityLabel(name).accessibilityValue((on ? "开" : "关") + "，" + detail).accessibilityIdentifier(id)
            .offset(x: arrived || reduced ? 0 : (index % 2 == 0 ? -70 : 70)).opacity(arrived || reduced ? 1 : 0)
            .animation(Slant.motion(0.17, reduced: reduced, delay: 0.04 + Double(index / 2) * 0.025), value: arrived)
    }
    private func quick(_ title: String, _ symbol: String, enabled: Bool = true, id: String = "", action: @escaping () -> Void) -> some View {
        Button { leave(action) } label: {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 19, weight: .semibold)).frame(height: 22)
                Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
            }.frame(maxWidth: .infinity).frame(height: 58)
        }.disabled(!enabled).accessibilityIdentifier(id.isEmpty ? "tray." + title : id)
    }
    private var target: String { TranslateSheet.languages.first { $0.0 == model.profile.settings.translateTarget }?.1 ?? "中文" }
    private var appearance: String {
        switch tab.darkMode { case "on": return "网页始终夜间"; case "auto": return "网页跟随系统"; default: return "网页保持原样" }
    }
    private var blocking: String {
        if !model.profile.settings.contentBlocking { return "已全部关闭" }
        return tab.isHome ? "所有网站" : (tab.blockingAllowed ? "这个网站" : "本站已放行")
    }
    private var scripts: String {
        if tab.isHome { return "共 \(model.profile.scripts.filter(\.enabled).count) 个" }
        guard tab.userscriptsAllowed else { return "本站已停用" }
        guard let url = URL(string: tab.address) else { return "没有匹配本站的" }
        let count = model.profile.scripts.filter { $0.enabled && $0.matchesURL(url) }.count
        return count == 0 ? "没有匹配本站的" : "\(count) 个匹配本站"
    }
    private var extensions: String {
        if tab.isPrivate { return "无痕中不可用" }
        if !tab.isHome && !tab.extensionsAllowed { return "本站已停用" }
        return "\(session.contexts.count) 个已启用"
    }
}

struct SlantSwitch: View {
    let name: String
    let detail: String
    let on: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(Slant.display(27)).lineLimit(1)
                Text(detail).font(.system(size: 13)).lineLimit(1).minimumScaleFactor(0.8)
            }
            Spacer(minLength: 0)
            Text(on ? "开" : "关").font(Slant.display(23)).id(on)
                .transition(reduced ? .identity : .asymmetric(insertion: .scale(scale: 1.8).combined(with: .opacity), removal: .identity))
        }
        .foregroundStyle(on ? Slant.onBlock : Slant.ink)
        .padding(.leading, 24).padding(.trailing, 16).frame(maxWidth: .infinity, minHeight: 62)
        .background {
            ZStack {
                SlantShape().fill(Slant.card)
                SlantShape().fill(Slant.red).overlay { SlantShape().fill(Slant.block).padding(.leading, 9) }
                    .mask(alignment: .leading) { GeometryReader { Rectangle().frame(width: on ? $0.size.width : 0) } }
                SlantShape().stroke(Slant.edge, lineWidth: 2)
            }
        }
        .contentShape(SlantShape())
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .animation(Slant.motion(0.16, reduced: reduced), value: on)
    }
}

/// Panel outline whose top edge runs from `left` down to `right` points below the top.
struct SlantLid: Shape {
    var left: CGFloat
    var right: CGFloat
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.minY + left))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + right))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.closeSubpath()
        }
    }
}

// MARK: - Everything screen

struct SlantEverything: View {
    @ObservedObject var tab: BrowserTab
    @ObservedObject var session: BrowserSession
    var close: (SlantAction?) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var selected = 0
    private var recent: [SlantAction] { (session.profile.settings.recentTools ?? []).compactMap(SlantAction.init(rawValue:)).prefix(3).map { $0 } }
    var body: some View {
        GeometryReader { proxy in
            let rail = min(170, proxy.size.width * 0.37)
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    CutTitle(text: "全部功能", size: 38, onDark: true)
                    Spacer()
                    Button { close(nil) } label: {
                        Image(systemName: "xmark").font(.system(size: 19, weight: .black)).foregroundStyle(Slant.night)
                            .frame(width: 54, height: 46).background { SlantBox(fill: .white) }
                    }.accessibilityLabel("关闭").accessibilityIdentifier("everything.close")
                }.padding(.leading, 20).padding(.trailing, 16).padding(.top, 10).padding(.bottom, 14)
                HStack(alignment: .top, spacing: 8) {
                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(SlantAction.groups.enumerated()), id: \.offset) { index, group in category(index, group.title, width: rail) }
                        }.padding(.top, 6)
                    }.frame(width: rail)
                    ScrollView {
                        VStack(spacing: 9) { ForEach(SlantAction.groups[selected].actions) { row($0) } }
                            .padding(.vertical, 6).padding(.trailing, 16).padding(.leading, 4)
                    }.id(selected).transition(reduced ? .identity : .asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .identity))
                }.clipped()
                if !recent.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("最近用过").font(.footnote).foregroundStyle(Slant.onBlockSoft)
                        HStack(spacing: 10) {
                            ForEach(recent) { action in
                                Button { close(action) } label: {
                                    Label(action.title, systemImage: action.symbol).font(.system(size: 14, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
                                        .padding(.horizontal, 14).frame(maxWidth: .infinity).frame(height: 48)
                                        .background { SlantBox(fill: Slant.night, stroke: Slant.paperFixed) }
                                }.disabled(!action.available(tab, session)).accessibilityIdentifier("recent." + action.rawValue)
                            }
                        }
                    }.padding(.horizontal, 20).padding(.vertical, 12)
                }
            }.frame(maxWidth: 900).frame(maxWidth: .infinity)
        }
        .buttonStyle(SlantPress()).foregroundStyle(Slant.paperFixed)
        .background {
            ZStack {
                Slant.night
                SlantPolygon(points: [CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 0.075), CGPoint(x: 0.38, y: 0.165), CGPoint(x: 0.48, y: 0)]).fill(Slant.red)
                SlantPolygon(points: [CGPoint(x: 0.42, y: 0.21), CGPoint(x: 1, y: 0.21), CGPoint(x: 1, y: 1), CGPoint(x: 0.04, y: 1)]).fill(Color(white: 0.17))
            }.ignoresSafeArea()
        }
    }
    private func category(_ index: Int, _ title: String, width: CGFloat) -> some View {
        let on = index == selected
        return Button { withAnimation(Slant.motion(0.18, reduced: reduced)) { selected = index } } label: {
            Text(title).font(.custom(Slant.fontName, fixedSize: on ? 48 : 33)).lineLimit(1)
                .foregroundStyle(on ? Color.white : Slant.onBlockSoft)
                .rotationEffect(.degrees(on ? -5 : 0)).padding(.leading, 18)
                .frame(width: width, height: 74, alignment: .leading)
                .background {
                    if on {
                        ZStack {
                            SlantPolygon(points: [CGPoint(x: 0, y: 0.2), CGPoint(x: 0.97, y: 0.05), CGPoint(x: 0.89, y: 0.87), CGPoint(x: 0, y: 1)]).fill(.white)
                            SlantPolygon(points: [CGPoint(x: 0, y: 0.15), CGPoint(x: 0.93, y: 0), CGPoint(x: 0.86, y: 0.79), CGPoint(x: 0, y: 0.92)]).fill(Slant.red)
                        }.transition(reduced ? .identity : .move(edge: .leading))
                    }
                }
        }.accessibilityLabel(title).accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("category." + title)
    }
    private func row(_ action: SlantAction) -> some View {
        Button { close(action) } label: {
            HStack(spacing: 10) {
                Image(systemName: action.symbol).font(.system(size: 17, weight: .semibold)).frame(width: 24)
                Text(action.title).font(.system(size: 16, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                Text(action.status(tab, session)).font(.system(size: 13)).lineLimit(1).foregroundStyle(Color(white: 0.33))
            }.foregroundStyle(Slant.night).padding(.leading, 20).padding(.trailing, 18).frame(minHeight: 54)
                .background { SlantBox(fill: Slant.paperFixed) }
        }.disabled(!action.available(tab, session)).accessibilityIdentifier("action." + action.rawValue)
    }
}

// MARK: - Home

struct SlantHome: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var session: BrowserSession
    var openPanel: (BrowserPanel) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    /// The opening animation belongs to a cold start only.
    @MainActor private static var opened = false
    @State private var arrived = SlantHome.opened
    private struct Site: Identifiable { var id: String { url }; let title: String; let url: String }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    CutTitle(text: "六眼", size: 50, stamped: arrived)
                    Spacer()
                    Button { openPanel(.profiles) } label: {
                        HStack(spacing: 7) {
                            Image(systemName: model.profile.symbol)
                            Text(model.profile.name).lineLimit(1)
                            Image(systemName: "chevron.down").font(.system(size: 11, weight: .black))
                        }.font(.system(size: 15, weight: .bold)).foregroundStyle(Slant.night).padding(.horizontal, 18).frame(height: 46)
                            .background { SlantBox(fill: .white, stroke: Slant.night, width: 3) }
                    }.accessibilityLabel("当前身份：\(model.profile.name)，点按切换").accessibilityIdentifier("home.profiles")
                }.padding(.top, 12).padding(.bottom, 26)

                SlantHeading(title: "常用") { link("全部书签") { openPanel(.library) } }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 74), spacing: 12)], spacing: 14) {
                    ForEach(Array(sites.enumerated()), id: \.element.id) { index, site in
                        tile(site, index).offset(x: arrived ? 0 : -46).opacity(arrived ? 1 : 0)
                            .animation(Slant.motion(0.2, reduced: reduced, delay: 0.1 + Double(index) * 0.02), value: arrived)
                    }
                }.padding(.top, 14).padding(.bottom, 20).padding(.horizontal, 4)

                SlantHeading(title: "接着看", red: true) { link("全部标签") { openPanel(.tabs) } }
                if recent.isEmpty {
                    Text("看过的网页会留在这里，方便接着看。").font(.subheadline).foregroundStyle(Slant.soft).padding(.vertical, 18)
                }
                ForEach(Array(recent.enumerated()), id: \.element.id) { index, page in
                    Button { resume(page) } label: { index == 0 ? AnyView(lead(page)) : AnyView(line(page)) }
                        .offset(x: arrived ? 0 : 60).opacity(arrived ? 1 : 0)
                        .animation(Slant.motion(0.2, reduced: reduced, delay: 0.12 + Double(index) * 0.03), value: arrived)
                }
                HStack(spacing: 0) {
                    direct("书签", "book") { openPanel(.library) }
                    direct("历史", "clock") { openPanel(.history) }
                    direct("下载", "arrow.down.circle") { openPanel(.downloads) }
                    direct("扩展", "puzzlepiece.extension") { openPanel(.addons) }.accessibilityIdentifier("home.addons")
                    direct("设置", "gearshape") { openPanel(.settings) }
                }.padding(.top, 12)
            }.padding(.horizontal, 20).padding(.bottom, 20).frame(maxWidth: 760).frame(maxWidth: .infinity)
        }
        .buttonStyle(SlantPress()).foregroundStyle(Slant.ink)
        .background(alignment: .top) { backdrop }
        // The loading cover hides the page until extensions are ready; start after it lifts.
        .onChange(of: session.ready, initial: true) { _, ready in
            guard ready, !arrived else { return }
            SlantHome.opened = true; arrived = true
        }
    }
    private var backdrop: some View {
        ZStack(alignment: .topTrailing) {
            Slant.paper
            if let image = wallpaper {
                GeometryReader { proxy in
                    Image(uiImage: image).resizable().scaledToFill().frame(width: proxy.size.width, height: proxy.size.height).clipped()
                        .overlay(Slant.paper.opacity(model.profile.settings.immersiveWallpaper ? 0.55 : 0.82))
                }
            }
            ZStack {
                SlantPolygon(points: [CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 0.73), CGPoint(x: 0, y: 1), CGPoint(x: 0.21, y: 0)]).fill(Slant.red)
                SlantPolygon(points: [CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 0.59), CGPoint(x: 0.28, y: 0.78), CGPoint(x: 0.45, y: 0)]).fill(Slant.block)
            }.frame(width: 178, height: 128)
        }.ignoresSafeArea().accessibilityHidden(true)
    }
    private func link(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { HStack(spacing: 3) { Text(title); Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)) }.font(.system(size: 14)).foregroundStyle(Slant.ink).frame(minHeight: 42) }
    }
    private func tile(_ site: Site, _ index: Int) -> some View {
        let style = [1, 0, 2, 0, 2, 0, 1, 2][index % 8]
        return Button { if let url = URL(string: site.url) { session.activeTab?.navigate(url) } } label: {
            VStack(spacing: 7) {
                Text(String(site.title.prefix(1)).uppercased()).font(.custom(Slant.fontName, fixedSize: 32))
                    .foregroundStyle(style == 2 ? Slant.ink : Slant.onBlock).frame(maxWidth: .infinity).frame(height: 54)
                    .background { SlantBox(fill: [Slant.block, Slant.red, Slant.card][style], stroke: style == 1 ? nil : Slant.edge) }
                Text(site.title).font(.system(size: 13)).lineLimit(1)
            }
        }.accessibilityLabel(site.title)
    }
    private func lead(_ page: PageRecord) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(page.title).font(.system(size: 17, weight: .bold)).lineLimit(1)
                Text(SlantText.host(page.url)).font(.system(size: 13)).foregroundStyle(Slant.onBlockSoft).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(SlantText.ago(page.date)).font(.system(size: 13)).foregroundStyle(Slant.onBlockSoft)
        }.foregroundStyle(Slant.onBlock).padding(.horizontal, 22).frame(minHeight: 62)
            .background { SlantBox(fill: Slant.block, stroke: Slant.edge, shadow: Slant.red, width: 1) }.padding(.top, 14).padding(.bottom, 10).padding(.trailing, 8)
    }
    private func line(_ page: PageRecord) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(page.title).font(.system(size: 16, weight: .bold)).lineLimit(1)
                Text(SlantText.host(page.url)).font(.system(size: 13)).foregroundStyle(Slant.soft).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(SlantText.ago(page.date)).font(.system(size: 13)).foregroundStyle(Slant.soft)
        }.frame(minHeight: 56).overlay(alignment: .bottom) { Rectangle().fill(Slant.gray).frame(height: 2) }
    }
    private func direct(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) { Image(systemName: symbol).font(.system(size: 21, weight: .semibold)).frame(height: 24); Text(title).font(.system(size: 13, weight: .medium)) }
                .frame(maxWidth: .infinity).frame(height: 62)
        }
    }
    private func resume(_ page: PageRecord) {
        if let open = session.tabs.first(where: { !$0.isPrivate && !$0.isHome && $0.address == page.url }) { session.select(open) }
        else if let url = URL(string: page.url) { session.activeTab?.navigate(url) }
    }
    private var recent: [PageRecord] { Array(model.profile.history.prefix(3)) }
    private var sites: [Site] {
        var result: [Site] = [], seen = Set<String>()
        func add(_ title: String, _ url: String) {
            guard result.count < 8, URL(string: url) != nil, seen.insert(url).inserted else { return }
            result.append(Site(title: title, url: url))
        }
        for page in model.profile.bookmarks.prefix(8) { add(page.title, page.url) }
        if model.profile.bookmarks.isEmpty {
            add("Google", "https://www.google.com"); add("GitHub", "https://github.com"); add("扩展自检页", "https://example.com")
        }
        let bookmarked = Set(result.compactMap { URL(string: $0.url)?.host })
        var counts: [String: Int] = [:]
        for page in model.profile.history { if let url = URL(string: page.url), let host = url.host, url.scheme == "https", !bookmarked.contains(host) { counts[host, default: 0] += 1 } }
        for (host, _) in counts.sorted(by: { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }) { add(SlantText.host("https://" + host), "https://" + host) }
        return result
    }
    private var wallpaper: UIImage? {
        let name = model.profile.settings.wallpaperFile
        guard !name.isEmpty else { return nil }
        return UIImage(contentsOfFile: model.directory(model.profile.id).appendingPathComponent(name).path)
    }
}

struct SlantLoading: View {
    var body: some View {
        ZStack {
            Slant.paper.ignoresSafeArea()
            VStack(spacing: 18) {
                CutTitle(text: "六眼", size: 50)
                HStack(spacing: 8) { ProgressView(); Text("正在载入身份与扩展…").accessibilityIdentifier("session.loading").font(.subheadline).foregroundStyle(Slant.soft) }
            }
        }
    }
}
