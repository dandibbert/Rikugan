import SwiftUI
import WebKit

// MARK: - Address bar

struct SlantBar: View {
    @EnvironmentObject private var manager: TabManager
    @Binding var editing: Bool
    @Binding var sheet: BrowserSheet?
    @Binding var showTabs: Bool
    @Binding var trayOpen: Bool
    @Binding var everythingOpen: Bool
    @Binding var showSidebar: Bool
    @Binding var showCustomize: Bool
    let regular: Bool
    let onTop: Bool

    var body: some View {
        if let tab = manager.activeTab {
            SlantBarContent(tab: tab, editing: $editing, trayOpen: $trayOpen, everythingOpen: $everythingOpen, showSidebar: $showSidebar,
                            regular: regular, onTop: onTop,
                            context: ToolbarActionContext(tab: tab, manager: manager, sheet: $sheet, showTabs: $showTabs, showCustomize: $showCustomize))
        }
    }
}

private struct SlantBarContent: View {
    @ObservedObject var tab: BrowserTab
    @Binding var editing: Bool
    @Binding var trayOpen: Bool
    @Binding var everythingOpen: Bool
    @Binding var showSidebar: Bool
    let regular: Bool
    let onTop: Bool
    let context: ToolbarActionContext
    @EnvironmentObject private var services: AppServices
    @EnvironmentObject private var manager: TabManager
    @EnvironmentObject private var profile: ProfileContext
    @EnvironmentObject private var adBlock: AdBlockEngine
    @EnvironmentObject private var runtime: ExtensionRuntime
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        HStack(spacing: 8) {
            if tab.findActive {
                FindBarContent(tab: tab)
            } else {
                if regular {
                    Button { withAnimation { showSidebar.toggle() } } label: { glyph("sidebar.left") }.accessibilityLabel("侧边栏")
                }
                if regular || !tab.isHome { back }
                if regular {
                    held(.forward) { Button { tab.goForward() } label: { glyph("chevron.forward") }.contextMenu { HistoryMenuItems(tab: tab, forward: true) } }
                        .disabled(!tab.canGoForward).accessibilityLabel("前进").accessibilityIdentifier("forward")
                }
                address
                if regular { ForEach(runtime.toolbarExtensions.prefix(6)) { ExtensionActionButton(ext: $0, tab: tab).frame(minWidth: 32, minHeight: 44) } }
                tabs
                six
            }
        }
        .buttonStyle(SlantPress()).foregroundStyle(Slant.ink)
        .padding(.leading, 12).padding(.trailing, 14).padding(.top, 9).padding(.bottom, 7)
        .frame(maxWidth: .infinity)
        .background(Slant.paper)
        .overlay(alignment: onTop ? .bottom : .top) { progressLine }
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { value in
            let action = services.prefs.swipeUpToolbarAction
            guard !regular, action != .none, value.translation.height < -40, abs(value.translation.width) < abs(value.translation.height) else { return }
            QuickActions.perform(action, context)
        })
    }

    private var progressLine: some View {
        GeometryReader { proxy in
            Rectangle().fill(Slant.edge)
            if tab.isLoading {
                Rectangle().fill(Slant.red).frame(width: proxy.size.width * max(0.04, tab.progress))
                    .animation(reduced ? nil : .linear(duration: 0.15), value: tab.progress)
            }
        }
        .frame(height: 4).accessibilityHidden(true)
    }

    private func glyph(_ name: String) -> some View {
        Image(icon: name).font(.system(size: 19, weight: .semibold)).foregroundStyle(Slant.ink).frame(width: 36, height: 46).contentShape(Rectangle())
    }

    /// A long press assigned to this button in 工具栏与手势 replaces its built-in long-press menu.
    @ViewBuilder private func held(_ button: ToolbarAction, @ViewBuilder standard: () -> some View) -> some View {
        let layout = services.prefs.toolbarLayout.normalized
        let assigned = layout.buttons.firstIndex(of: button).map { layout.longPress[$0] } ?? .none
        if assigned == .none { standard() } else {
            Group {
                if button == .tabSwitcher { tabCount } else { glyph(QuickActions.symbol(button)) }
            }
            .onTapGesture { QuickActions.perform(button, context) }
            .onLongPressGesture(minimumDuration: 0.45) {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                QuickActions.perform(assigned, context)
            }
            .accessibilityAddTraits(.isButton)
        }
    }

    @ViewBuilder private var back: some View {
        if tab.canGoBack {
            held(.back) { Button { tab.goBack() } label: { glyph("chevron.backward") }.contextMenu { HistoryMenuItems(tab: tab, forward: false) } }
                .accessibilityLabel("后退").accessibilityIdentifier("back")
        } else {
            Button { tab.goHome() } label: { glyph("house") }.disabled(tab.isHome).accessibilityLabel("回到首页").accessibilityIdentifier("back")
        }
    }

    private var address: some View {
        HStack(spacing: 4) {
            HStack(spacing: 6) {
                if tab.isHome { Image(icon: "magnifyingglass").font(.system(size: 15, weight: .semibold)).foregroundStyle(Slant.soft) }
                if tab.isPrivate { Image(icon: "hand.raised.fill").font(.system(size: 14)).foregroundStyle(Slant.red).accessibilityLabel("无痕") }
                if let url = tab.url, url.scheme == "https", !tab.isHome {
                    Image(icon: tab.hasSecureContent ? "lock.fill" : "lock.open").font(.caption2).foregroundStyle(Slant.soft)
                }
                AddressLabel(tab: tab)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .modifier(AddressBarGestures(tab: tab, editing: Binding(get: { editing }, set: { editing = $0; if $0 { trayOpen = false } }), sheet: context.sheet))
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("addressBar")
            if tab.isLoading {
                Button { tab.stop() } label: { Image(icon: "xmark").font(.system(size: 15, weight: .semibold)).frame(width: 30, height: 44) }.accessibilityLabel("停止")
            } else if !tab.isHome {
                Button { tab.reload() } label: { Image(icon: "arrow.clockwise").font(.system(size: 15, weight: .semibold)).frame(width: 30, height: 44) }.accessibilityLabel("刷新")
            }
        }
        .modifier(FieldFrame(slant: true))
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private var tabCount: some View {
        Text("\(min(manager.visibleTabs.count, 99))").font(.custom(Slant.fontName, fixedSize: 24)).foregroundStyle(Slant.onBlock)
            .frame(width: 48, height: 46).background { SlantBox(fill: Slant.block, stroke: Slant.edge, width: 1) }.contentShape(Rectangle())
    }
    private var tabs: some View {
        held(.tabSwitcher) {
            Button { trayOpen = false; QuickActions.perform(.tabSwitcher, context) } label: { tabCount }.contextMenu { TabsMenuItems() }
        }
        .accessibilityLabel("标签页，共 \(manager.visibleTabs.count) 个").accessibilityIdentifier("tabsButton")
    }

    private var lamps: [Bool] {
        let site = SlantSite(tab: tab)
        return [site.dark, site.blocking, site.scripts, site.extensions, site.translated, context.sheet.wrappedValue == .reader]
    }
    private var six: some View {
        let lamps = self.lamps
        return VStack(spacing: 3) {
                Text("六").font(.custom(Slant.fontName, fixedSize: 25)).foregroundStyle(Color.white).frame(height: 26)
                HStack(spacing: 3) {
                    ForEach(Array(lamps.enumerated()), id: \.offset) { _, lit in
                        Rectangle().fill(lit ? Color.white : Color.black.opacity(0.42)).frame(width: 5, height: 5)
                    }
                }
            }
            .frame(width: 66, height: 46).background { SlantBox(fill: Slant.red) }
            .animation(reduced ? nil : Slant.curve(0.16), value: lamps)
            .accessibilityHidden(true)
            .overlay {
                PageMenuButton(tab: tab, sheet: context.sheet, importKind: .constant(nil),
                               longPress: .init(value: "已开 \(lamps.filter { $0 }.count) 项", tap: { trayOpen.toggle() }, opening: { trayOpen = false }))
            }
    }
}

// MARK: - The six switches

/// Dimmed page plus the panel that rises above the address bar.
struct SlantPanel: View {
    @ObservedObject var tab: BrowserTab
    @Binding var open: Bool
    @Binding var everythingOpen: Bool
    @Binding var sheet: BrowserSheet?
    @Binding var showTabs: Bool
    @Binding var showCustomize: Bool
    @EnvironmentObject private var manager: TabManager
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        ZStack(alignment: .bottom) {
            if open {
                Color.black.opacity(0.28).contentShape(Rectangle()).onTapGesture { open = false }
                    .accessibilityLabel("收起面板").accessibilityAddTraits(.isButton).transition(.opacity)
                SlantTray(tab: tab, open: $open, everythingOpen: $everythingOpen,
                          context: ToolbarActionContext(tab: tab, manager: manager, sheet: $sheet, showTabs: $showTabs, showCustomize: $showCustomize))
                    .transition(reduced ? .identity : .move(edge: .bottom))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .clipped()
        .allowsHitTesting(open)
        .animation(Slant.motion(0.26, reduced: reduced), value: open)
    }
}

private struct SlantTray: View {
    @ObservedObject var tab: BrowserTab
    @Binding var open: Bool
    @Binding var everythingOpen: Bool
    let context: ToolbarActionContext
    @EnvironmentObject private var services: AppServices
    @EnvironmentObject private var profile: ProfileContext
    @EnvironmentObject private var adBlock: AdBlockEngine
    @EnvironmentObject private var runtime: ExtensionRuntime
    @EnvironmentObject private var userscripts: UserScriptStore
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var arrived = false

    var body: some View {
        // Small phones and landscape: the panel scrolls instead of being cut off.
        ViewThatFits(in: .vertical) { panel; ScrollView(showsIndicators: false) { panel } }
            .buttonStyle(SlantPress()).foregroundStyle(Slant.ink)
            .onAppear { arrived = true }
            .accessibilityElement(children: .contain).accessibilityIdentifier("slant.tray")
    }

    private var panel: some View {
        let site = SlantSite(tab: tab)
        let wide = sizeClass == .regular || verticalSizeClass == .compact
        return VStack(spacing: 10) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: wide ? 3 : 2), spacing: 8) {
                cell(0, "外观", detail: site.compatibility ? "兼容模式中不可用" : site.darkSummary, on: site.dark, id: "tray.dark") { site.toggleDark() }
                    .disabled(site.compatibility)
                    .contextMenu {
                        if !tab.isHome {
                            let own = tab.siteSettings.darkMode ?? .auto
                            darkChoice("跟随全局设置", own == .auto, nil)
                            darkChoice("本网站始终开启", own == .on, .on)
                            darkChoice("本网站始终关闭", own == .off, .off)
                        }
                    }
                cell(1, "拦截", detail: blockingDetail(site), on: site.blocking, id: "tray.blocking") { site.toggleBlocking() }
                    .contextMenu { manage("内容拦截设置", .adblock) }
                cell(2, "脚本", detail: scriptsDetail(site), on: site.scripts, id: "tray.scripts") {
                    if tab.isHome { leave { context.sheet.wrappedValue = .userscripts } } else { site.toggleScripts() }
                }
                .contextMenu {
                    ForEach(tab.menuCommands) { command in
                        Button("\(command.title)  ·  \(command.scriptName)") { leave { tab.runMenuCommand(command) } }
                    }
                    manage("管理用户脚本", .userscripts)
                }
                cell(3, "扩展", detail: extensionsDetail(site), on: site.extensions, id: "tray.extensions") {
                    if tab.isHome { leave { context.sheet.wrappedValue = .extensions } } else { site.toggleExtensions() }
                }.disabled(tab.isPrivate).contextMenu {
                    ForEach(tab.isHome || tab.isPrivate ? [] : runtime.toolbarExtensions) { ext in
                        Button(ext.displayName) { leave { runtime.performAction(ext, tab: tab) } }
                    }
                    manage("管理扩展", .extensions)
                }
                cell(4, "翻译", detail: translateDetail(site), on: site.translated, id: "tray.translate") { leave { PageActions.translate(tab) } }
                    .disabled(tab.isHome || site.compatibility)
                cell(5, "阅读", detail: tab.isHome ? "打开网页后可用" : (site.compatibility ? "兼容模式中不可用" : "只看正文"), on: false, id: "tray.reader") {
                    leave { context.sheet.wrappedValue = .reader }
                }.disabled(tab.isHome || site.compatibility)
            }
            if !tab.isHome && !tab.menuCommands.isEmpty { commandRow }
            if !tab.isHome && !tab.isPrivate && !runtime.toolbarExtensions.isEmpty { extensionRow }
            if !ownButtons.isEmpty { ownRow }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: wide ? 9 : 5), spacing: 2) {
                if !tab.isHome {
                    Button { leave { tab.goForward() } } label: { quickLabel("前进", "chevron.forward") }
                        .disabled(!tab.canGoForward).contextMenu { HistoryMenuItems(tab: tab, forward: true) }.accessibilityIdentifier("tray.forward")
                }
                ForEach(tab.isHome ? SlantAction.onHome : SlantAction.onPage) { quick($0) }
                Button { leave { everythingOpen = true } } label: { quickLabel("全部功能", "square.stack.3d.up") }.accessibilityIdentifier("tray.everything")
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

    /// Commands the scripts on this page registered, one tap each.
    private var commandRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(tab.menuCommands) { command in
                    Button { leave { tab.runMenuCommand(command) } } label: {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(command.title).font(.system(size: 14, weight: .bold)).lineLimit(1)
                            Text(command.scriptName).font(.system(size: 11)).foregroundStyle(Slant.soft).lineLimit(1)
                        }
                        .frame(maxWidth: 190, alignment: .leading).fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 18).frame(height: 44).background { SlantBox(fill: Slant.card, stroke: Slant.edge) }
                    }.accessibilityIdentifier("tray.command")
                }
            }.padding(.horizontal, 2)
        }
    }

    private var extensionRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(runtime.toolbarExtensions) { ext in
                    ExtensionActionButton(ext: ext, tab: tab).frame(width: 54, height: 44).background { SlantBox(fill: Slant.card, stroke: Slant.edge) }
                }
            }.padding(.horizontal, 2)
        }
    }

    /// Buttons chosen in 工具栏与手势 that this interface does not already show elsewhere, plus
    /// those with an assigned long press, which has nowhere else to go.
    private var ownButtons: [(button: ToolbarAction, longPress: ToolbarAction)] {
        let covered: Set<ToolbarAction> = [.back, .forward, .tabSwitcher, .pageMenu, .darkMode, .newTab, .findInPage, .share, .translate, .readerMode, .none]
        let layout = services.prefs.toolbarLayout.normalized
        // The bar itself honours the long press of these.
        let onBar: Set<ToolbarAction> = sizeClass == .regular ? [.back, .forward, .tabSwitcher, .pageMenu, .none] : [.back, .tabSwitcher, .pageMenu, .none]
        return zip(layout.buttons, layout.longPress).filter { !covered.contains($0.0) || ($0.1 != .none && !onBar.contains($0.0)) }.map { ($0.0, $0.1) }
    }
    private var ownRow: some View {
        HStack(spacing: 8) {
            ForEach(Array(ownButtons.enumerated()), id: \.offset) { _, item in
                Image(icon: QuickActions.symbol(item.button)).font(.system(size: 18, weight: .semibold))
                    .frame(maxWidth: .infinity).frame(height: 44).background { SlantBox(fill: Slant.gray) }.contentShape(Rectangle())
                    .onTapGesture { leave { QuickActions.perform(item.button, context) } }
                    .onLongPressGesture(minimumDuration: 0.45) {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        leave { if item.longPress == .none { context.showCustomize.wrappedValue = true } else { QuickActions.perform(item.longPress, context) } }
                    }
                    .accessibilityElement().accessibilityAddTraits(.isButton).accessibilityLabel(QuickActions.title(item.button))
            }
        }
    }

    private func leave(_ action: @escaping () -> Void) {
        open = false
        DispatchQueue.main.asyncAfter(deadline: .now() + (reduced ? 0 : 0.12), execute: action)
    }
    private func cell(_ index: Int, _ name: String, detail: String, on: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { SlantSwitch(name: name, detail: detail, on: on) }
            .accessibilityLabel(name).accessibilityValue((on ? "开" : "关") + "，" + detail).accessibilityIdentifier(id)
            .offset(x: arrived || reduced ? 0 : (index % 2 == 0 ? -70 : 70)).opacity(arrived || reduced ? 1 : 0)
            .animation(Slant.motion(0.17, reduced: reduced, delay: 0.04 + Double(index / 2) * 0.025), value: arrived)
    }
    @ViewBuilder private func quick(_ action: SlantAction) -> some View {
        let label = quickLabel(action.short, action.symbol, count: count(action), on: isOn(action))
        Group {
            if action.hasMenu {
                label.accessibilityHidden(true).overlay {
                    DeferredMenuArea(accessibilityLabel: action.short, accessibilityIdentifier: "tray." + action.rawValue) {
                        SlantActionMenu.rows(action, tab: tab, sheet: context.sheet) { leave($0) }
                    }
                }
            } else {
                Button { leave { action.perform(context, remember: false) } } label: { label }.accessibilityIdentifier("tray." + action.rawValue)
            }
        }
        .disabled(!action.available(tab, context.manager))
    }
    private func count(_ action: SlantAction) -> Int {
        switch action {
        case .media: return tab.sniffedMedia.count
        case .commands: return tab.menuCommands.count
        default: return 0
        }
    }
    private func isOn(_ action: SlantAction) -> Bool {
        switch action {
        case .desktop: return tab.desktopMode
        case .refresh: return tab.autoRefreshInterval != nil
        default: return false
        }
    }
    private func quickLabel(_ title: String, _ symbol: String, count: Int = 0, on: Bool = false) -> some View {
        VStack(spacing: 3) {
            Image(icon: symbol).font(.system(size: 18, weight: .semibold)).foregroundStyle(on ? Slant.onBlock : Slant.ink)
                .frame(width: 44, height: 26).background { if on { SlantBox(fill: Slant.block) } }
                .overlay(alignment: .topTrailing) {
                    if count > 0 {
                        Text("\(min(count, 99))").font(.system(size: 11, weight: .bold)).foregroundStyle(Color.white)
                            .padding(.horizontal, 4).frame(minWidth: 16, minHeight: 15).background(Slant.red).offset(x: 4, y: -3)
                    }
                }
            Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity).frame(height: 50).contentShape(Rectangle())
        .accessibilityElement(children: .combine).accessibilityValue(on ? "开" : (count > 0 ? "\(count)" : ""))
    }
    private func manage(_ title: String, _ target: BrowserSheet) -> some View {
        Button { leave { context.sheet.wrappedValue = target } } label: { Label(title, icon: "gearshape") }
    }
    private func darkChoice(_ title: String, _ on: Bool, _ value: TriState?) -> some View {
        Button { tab.setPageDarkMode(value) } label: { if on { Label(title, systemImage: "checkmark") } else { Text(title) } }
    }

    private func blockingDetail(_ site: SlantSite) -> String {
        if !services.prefs.adBlockEnabled { return "全部网站已关" }
        return tab.isHome ? "全部网站" : (site.blocking ? "这个网站" : "本站已放行")
    }
    private func scriptsDetail(_ site: SlantSite) -> String {
        if tab.isHome { return "管理 \(userscripts.scripts.count) 个脚本" }
        guard site.scripts else { return "本站已停用" }
        return tab.injectedScripts.isEmpty ? "本站没有在运行的" : "\(tab.injectedScripts.count) 个运行中"
    }
    private func extensionsDetail(_ site: SlantSite) -> String {
        if tab.isPrivate { return "无痕中不运行" }
        if tab.isHome { return "管理 \(runtime.records.count) 个扩展" }
        return site.extensions ? "\(runtime.toolbarExtensions.count) 个已启用" : "本站已停用"
    }
    private func translateDetail(_ site: SlantSite) -> String {
        if tab.isHome { return "打开网页后可用" }
        if site.compatibility { return "兼容模式中不可用" }
        switch tab.translation {
        case .translating: return "正在翻译"
        case .translated(let original): return original ? "点按看译文" : "点按看原文"
        default: return "译成\(TranslationLanguage.name(for: services.prefs.translationTargetLanguage))"
        }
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

// MARK: - Everything page

struct SlantEverything: View {
    @ObservedObject var tab: BrowserTab
    @Binding var sheet: BrowserSheet?
    @Binding var showTabs: Bool
    @Binding var showCustomize: Bool
    /// Closes the page; the action, if any, runs once the browser is visible again.
    let close: ((() -> Void)?) -> Void
    @EnvironmentObject private var services: AppServices
    @EnvironmentObject private var manager: TabManager
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var selected = 0

    private var context: ToolbarActionContext {
        ToolbarActionContext(tab: tab, manager: manager, sheet: $sheet, showTabs: $showTabs, showCustomize: $showCustomize)
    }
    private var recent: [SlantAction] { services.prefs.recentTools.compactMap(SlantAction.init(rawValue:)).filter { !$0.hasMenu }.prefix(3).map { $0 } }

    var body: some View {
        GeometryReader { proxy in
            let rail = min(170, proxy.size.width * 0.37)
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    CutTitle(text: "全部功能", size: 38, onDark: true)
                    Spacer()
                    Button { close(nil) } label: {
                        Image(icon: "xmark").font(.system(size: 19, weight: .black)).foregroundStyle(Slant.night)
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
                if !recent.isEmpty { recentRow }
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

    private var recentRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("最近用过").font(.footnote).foregroundStyle(Slant.onBlockSoft)
            HStack(spacing: 10) {
                ForEach(recent) { action in
                    Button { close { action.perform(context) } } label: {
                        Label(action.title, icon: action.symbol).font(.system(size: 14, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
                            .padding(.horizontal, 14).frame(maxWidth: .infinity).frame(height: 48)
                            .background { SlantBox(fill: Slant.night, stroke: Slant.paperFixed) }
                    }.disabled(!action.available(tab, manager)).accessibilityIdentifier("recent." + action.rawValue)
                }
            }
        }.padding(.horizontal, 20).padding(.vertical, 12)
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

    @ViewBuilder private func row(_ action: SlantAction) -> some View {
        Group {
            if action.hasMenu {
                rowLabel(action).accessibilityHidden(true).overlay {
                    DeferredMenuArea(accessibilityLabel: action.title, accessibilityIdentifier: "action." + action.rawValue) {
                        SlantActionMenu.rows(action, tab: tab, sheet: $sheet) { close($0) }
                    }
                }.opacity(action.available(tab, manager) ? 1 : 0.35)
            } else {
                Button { close { action.perform(context) } } label: { rowLabel(action) }.accessibilityIdentifier("action." + action.rawValue)
            }
        }.disabled(!action.available(tab, manager))
    }
    private func rowLabel(_ action: SlantAction) -> some View {
        HStack(spacing: 10) {
            Image(icon: action.symbol).font(.system(size: 17, weight: .semibold)).frame(width: 24)
            Text(action.title).font(.system(size: 16, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 4)
            Text(action.status(tab, manager)).font(.system(size: 13)).lineLimit(1).foregroundStyle(Color(white: 0.33))
            if action.hasMenu { Image(icon: "chevron.down").font(.system(size: 11, weight: .bold)) }
        }.foregroundStyle(Slant.night).padding(.leading, 20).padding(.trailing, 18).frame(minHeight: 54)
            .background { SlantBox(fill: Slant.paperFixed) }.contentShape(Rectangle())
    }
}

struct SlantError: View {
    let message: String
    let retry: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            CutTitle(text: "未能载入", size: 34)
            Text(message).font(.subheadline)
            Button(action: retry) {
                Text("重新载入").font(.system(size: 16, weight: .bold)).foregroundStyle(Color.white)
                    .padding(.horizontal, 28).frame(height: 46).background { SlantBox(fill: Slant.red) }
            }.buttonStyle(SlantPress())
        }
        .padding(22).frame(maxWidth: 380, alignment: .leading).overlay { Rectangle().strokeBorder(Slant.edge, lineWidth: 4) }
        .foregroundStyle(Slant.ink).padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Slant.paper)
    }
}
