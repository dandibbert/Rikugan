import SwiftUI
import WebKit

// MARK: - Address bar

struct SlantBar: View {
    @EnvironmentObject private var manager: TabManager
    @Binding var editing: Bool
    @Binding var sheet: BrowserSheet?
    @Binding var showTabs: Bool
    @Binding var page: SlantPage?
    @Binding var showSidebar: Bool
    @Binding var showCustomize: Bool
    let regular: Bool
    let onTop: Bool

    var body: some View {
        if let tab = manager.activeTab {
            SlantBarContent(tab: tab, editing: $editing, page: $page, showSidebar: $showSidebar,
                            regular: regular, onTop: onTop,
                            context: ToolbarActionContext(tab: tab, manager: manager, sheet: $sheet, showTabs: $showTabs, showCustomize: $showCustomize))
        }
    }
}

private struct SlantBarContent: View {
    @ObservedObject var tab: BrowserTab
    @Binding var editing: Bool
    @Binding var page: SlantPage?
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

    private var row: ShortcutRow? { services.prefs.showShortcutRow ? services.prefs.activeShortcutRow : nil }

    var body: some View {
        VStack(spacing: 2) {
            bar
            if !regular, !tab.findActive, page != .arrange, let row {
                HStack(spacing: 0) { ForEach(0..<ShortcutRow.slotCount, id: \.self) { shortcut(row, $0).frame(maxWidth: .infinity) } }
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

    private var bar: some View {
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
                if regular, let row {
                    // The bar has its own forward button here.
                    ForEach(0..<ShortcutRow.slotCount, id: \.self) { if row.buttons[$0] != .forward { shortcut(row, $0) } }
                }
                tabs
                six
            }
        }
    }

    // MARK: One-tap buttons

    private func usable(_ action: ToolbarAction) -> Bool {
        switch action {
        case .back: return tab.canGoBack
        case .forward: return tab.canGoForward
        case .translate, .media, .desktopSite, .readerMode, .findInPage, .share, .images, .elementPicker, .addBookmark, .scrollToTop, .home, .reload: return !tab.isHome
        case .reopenClosedTab: return !manager.recentlyClosed.isEmpty
        default: return true
        }
    }
    @ViewBuilder private func shortcut(_ row: ShortcutRow, _ index: Int) -> some View {
        let action = row.buttons[index], held = row.longPress[index]
        let run = { page = nil; QuickActions.perform(action, context) }
        let label = shortcutLabel(action)
        Group {
            if held == .none, action == .forward || action == .back {
                Button(action: run) { label }.contextMenu { HistoryMenuItems(tab: tab, forward: action == .forward) }.disabled(!usable(action))
            } else if held == .none, action == .newTab {
                Button(action: run) { label }.contextMenu { TabsMenuItems() }
            } else {
                label.opacity(usable(action) ? 1 : 0.35).modifier(TapHold(tap: { if usable(action) { run() } }, hold: {
                    if held != .none { page = nil; QuickActions.perform(held, context) }
                    else if action == .darkMode { page = .dark }
                    else { context.showCustomize.wrappedValue = true }
                }))
            }
        }
        .accessibilityLabel(QuickActions.title(action)).accessibilityIdentifier("shortcut." + action.rawValue)
    }
    private func shortcutLabel(_ action: ToolbarAction) -> some View {
        let on = action == .darkMode ? SlantSite(tab: tab).dark : (action == .desktopSite && tab.desktopMode)
        return Image(icon: QuickActions.symbol(action)).font(.system(size: 19, weight: .semibold)).foregroundStyle(Slant.ink)
            .frame(minWidth: 36, maxWidth: regular ? 36 : .infinity).frame(height: regular ? 46 : 42)
            .overlay(alignment: .bottom) { if on { Rectangle().fill(Slant.red).frame(width: 22, height: 4).padding(.bottom, 2) } }
            .contentShape(Rectangle()).accessibilityElement(children: .ignore)
    }

    // MARK: Bar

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
            .modifier(AddressBarGestures(tab: tab, editing: Binding(get: { editing }, set: { editing = $0; if $0 { page = nil } }), sheet: context.sheet))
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
            Button { page = nil; QuickActions.perform(.tabSwitcher, context) } label: { tabCount }.contextMenu { TabsMenuItems() }
        }
        .accessibilityLabel("标签页，共 \(manager.visibleTabs.count) 个").accessibilityIdentifier("tabsButton")
    }

    private var lamps: [Bool] {
        let site = SlantSite(tab: tab)
        return services.prefs.panelLayout.switches.compactMap(SlantToggle.init).map { $0 == .reader ? context.sheet.wrappedValue == .reader : $0.isOn(site) }
    }
    private var six: some View {
        let lamps = self.lamps
        return Button { page = page == nil ? .main : nil } label: {
            VStack(spacing: 3) {
                Text("六").font(.custom(Slant.fontName, fixedSize: 25)).foregroundStyle(Color.white).frame(height: 26)
                HStack(spacing: 3) {
                    ForEach(Array(lamps.enumerated()), id: \.offset) { _, lit in
                        Rectangle().fill(lit ? Color.white : Color.black.opacity(0.42)).frame(width: 5, height: 5)
                    }
                }
            }
            .frame(width: 66, height: 46).background { SlantBox(fill: Slant.red) }
            .animation(reduced ? nil : Slant.curve(0.16), value: lamps)
        }
        .accessibilityLabel("六项开关").accessibilityValue("已开 \(lamps.filter { $0 }.count) 项").accessibilityIdentifier("slant.six")
        .contextMenu {
            Button { page = .arrange } label: { Label("排布面板", icon: "square.grid.2x2") }
            Button { QuickActions.perform(.settings, context) } label: { Label("设置", icon: "gearshape") }
            Button { context.showCustomize.wrappedValue = true } label: { Label("按钮与手势", icon: "hammer") }
        }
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
