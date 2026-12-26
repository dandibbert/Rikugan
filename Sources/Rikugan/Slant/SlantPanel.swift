import SwiftUI
import UIKit

// The panel above the address bar. Everything about the current page happens here, with the page
// still visible: the six switches and their details, the tools, and arranging the tools.

/// Tap and long press on one control, with press feedback. (A Button with a simultaneous long
/// press also fires its tap when the finger lifts.)
struct TapHold: ViewModifier {
    let tap: () -> Void
    let hold: () -> Void
    @State private var pressed = false
    func body(content: Content) -> some View {
        content.contentShape(Rectangle())
            .opacity(pressed ? 0.7 : 1)
            .onTapGesture(perform: tap)
            .onLongPressGesture(minimumDuration: 0.45) {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                hold()
            } onPressingChanged: { pressed = $0 }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { tap() }
            .accessibilityAction(named: "更多选项") { hold() }
    }
}

/// Where the draggable tiles and their drop zones are, in window coordinates.
private struct TileFrames: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) { value.merge(nextValue()) { $1 } }
}
private extension View {
    func tileFrame(_ key: String) -> some View {
        background { GeometryReader { Color.clear.preference(key: TileFrames.self, value: [key: $0.frame(in: .global)]) } }
    }
}

struct SlantPanel: View {
    @ObservedObject var tab: BrowserTab
    @Binding var page: SlantPage?
    @Binding var sheet: BrowserSheet?
    @Binding var showTabs: Bool
    @Binding var showCustomize: Bool
    @EnvironmentObject private var manager: TabManager
    @EnvironmentObject private var services: AppServices
    @Environment(\.accessibilityReduceMotion) private var reduced

    private struct Drag { var id: String; var isSwitch: Bool; var point: CGPoint; var movedAt = Date.distantPast; var overHidden = false }
    @State private var drag: Drag?
    @State private var frames: [String: CGRect] = [:]

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .bottom) {
                if let page {
                    Color.black.opacity(0.13).contentShape(Rectangle()).onTapGesture { self.page = nil }
                        .accessibilityLabel("收起面板").accessibilityAddTraits(.isButton).transition(.opacity)
                    SlantTray(tab: tab, page: Binding(get: { page }, set: { self.page = $0 }), dragged: drag?.id, height: proxy.size.height,
                              context: ToolbarActionContext(tab: tab, manager: manager, sheet: $sheet, showTabs: $showTabs, showCustomize: $showCustomize)) { self.page = nil }
                        .transition(reduced ? .identity : .move(edge: .bottom))
                }
                if let drag { ghost(drag, origin: proxy.frame(in: .global).origin) }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .bottom)
        }
        .clipped()
        .background { HoldToDrag(enabled: page == .main || page == .more || page == .arrange, delay: page == .arrange ? 0.12 : 0.45,
                                 hit: tile, began: begin, moved: { move(to: $0) }, ended: end) }
        .onPreferenceChange(TileFrames.self) { frames = $0 }
        .allowsHitTesting(page != nil)
        .animation(Slant.motion(0.26, reduced: reduced), value: page)
    }

    // MARK: Dragging

    private func tile(at point: CGPoint) -> String? {
        let hits = frames.filter { $0.key.hasPrefix("tile.") && $0.value.contains(point) }.map { String($0.key.dropFirst(5)) }
        // Tiles scrolled out of view still have frames, under the switches and the hidden zone.
        if let item = hits.first(where: { $0.hasPrefix("switch.") }) { return item }
        let hidden = frames["zone.hidden"]?.contains(point) == true
        return hits.first { (services.prefs.panelLayout.zone(of: $0) == .hidden) == hidden }
    }
    private func begin(_ key: String, _ point: CGPoint) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        let isSwitch = key.hasPrefix("switch."), id = isSwitch ? String(key.dropFirst(7)) : key
        // 更多 itself stays where it is; holding it only starts arranging.
        if id != "more" { drag = Drag(id: id, isSwitch: isSwitch, point: point) }
        page = .arrange
    }
    private func move(to point: CGPoint, last: Bool = false) {
        guard var drag else { return }
        drag.point = point
        defer { self.drag = drag }
        // Not before the previous move has been laid out, or tiles would jump back and forth.
        guard page == .arrange, last || Date().timeIntervalSince(drag.movedAt) > 0.12 else { return }
        var layout = services.prefs.panelLayout
        let over = tile(at: point)
        if drag.isSwitch {
            guard let over, over.hasPrefix("switch."), let index = layout.switches.firstIndex(of: String(over.dropFirst(7))),
                  layout.moveSwitch(drag.id, at: index) else { return }
        } else {
            // The hidden zone is pinned over the others, so it goes first.
            let zone = [PanelLayout.Zone.hidden, .main, .more].first { frames["zone." + $0.rawValue]?.contains(point) == true }
            drag.overHidden = zone == .hidden
            guard let zone else { return }
            if over == "more" { guard layout.zone(of: drag.id) != .more, layout.move(drag.id, to: .more) else { return } }
            else if let over, over != drag.id, let index = layout[zone].firstIndex(of: over) { guard layout.move(drag.id, to: zone, at: index) else { return } }
            else if layout.zone(of: drag.id) != zone { guard layout.move(drag.id, to: zone) else { return } }
            else { return }
        }
        drag.movedAt = Date()
        UISelectionFeedbackGenerator().selectionChanged()
        withAnimation(Slant.motion(0.17, reduced: reduced)) { services.prefs.panelLayout = layout }
    }
    private func end(_ point: CGPoint?) {
        if let point { move(to: point, last: true) }
        if drag?.id == "settings", drag?.overHidden == true { ToastCenter.shared.show("「设置」不能删掉，可以放进「更多」", symbol: "gearshape") }
        withAnimation(Slant.motion(0.15, reduced: reduced)) { drag = nil }
    }
    private func ghost(_ drag: Drag, origin: CGPoint) -> some View {
        Group {
            if drag.isSwitch { Text(SlantToggle(rawValue: drag.id)?.title ?? "").font(.custom(Slant.fontName, fixedSize: 23)) }
            else if let action = SlantAction(rawValue: drag.id) { ToolLabel(title: action.short, symbol: action.symbol) }
        }
        .foregroundStyle(Color.white).frame(width: 74, height: 60).background { SlantBox(fill: Slant.red) }
        .position(x: drag.point.x - origin.x, y: drag.point.y - origin.y - 12)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// One long-press-and-drag recogniser for the whole panel, on the window so that it keeps tracking
/// the finger while the panel changes to the arranging page underneath it.
private struct HoldToDrag: UIViewRepresentable {
    let enabled: Bool
    let delay: TimeInterval
    let hit: (CGPoint) -> String?
    let began: (String, CGPoint) -> Void
    let moved: (CGPoint) -> Void
    let ended: (CGPoint?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> Anchor { let view = Anchor(); view.coordinator = context.coordinator; view.isUserInteractionEnabled = false; return view }
    func updateUIView(_ view: Anchor, context: Context) {
        context.coordinator.owner = self
        let recognizer = context.coordinator.recognizer
        guard recognizer.state == .possible else { return } // never touch a running drag
        context.coordinator.apply()
    }
    /// True from the moment a tile is picked up until just after it is let go, so lifting the finger
    /// never also counts as a tap on the tool under it.
    @MainActor static var holding = false

    static func dismantleUIView(_ view: Anchor, coordinator: Coordinator) { coordinator.recognizer.view?.removeGestureRecognizer(coordinator.recognizer) }

    final class Anchor: UIView {
        weak var coordinator: Coordinator?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let recognizer = coordinator?.recognizer else { return }
            recognizer.view?.removeGestureRecognizer(recognizer)
            window?.addGestureRecognizer(recognizer)
        }
    }

    @MainActor final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var owner: HoldToDrag
        let recognizer = UILongPressGestureRecognizer()
        private var start: String?
        init(_ owner: HoldToDrag) {
            self.owner = owner
            super.init()
            recognizer.addTarget(self, action: #selector(changed))
            recognizer.delegate = self
        }
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let window = recognizer.view as? UIWindow, window.rootViewController?.presentedViewController == nil else { return false }
            start = owner.hit(touch.location(in: window))
            return start != nil
        }
        func apply() { recognizer.minimumPressDuration = owner.delay; recognizer.isEnabled = owner.enabled }
        // The panel's own buttons track the same touch; without this they keep the hold from starting.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
        @objc private func changed() {
            guard let window = recognizer.view else { return }
            let point = recognizer.location(in: window)
            switch recognizer.state {
            case .began: HoldToDrag.holding = true; if let start { owner.began(start, point) }
            case .changed: owner.moved(point)
            case .ended: owner.ended(point)
            default: owner.ended(nil)
            }
            // Settings that arrived during the drag were held back.
            if [.ended, .cancelled, .failed].contains(recognizer.state) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in HoldToDrag.holding = false; self?.apply() } }
        }
    }
}

// MARK: - Panel contents

private struct ToolLabel: View {
    let title: String
    let symbol: String
    var body: some View {
        VStack(spacing: 3) {
            Image(icon: symbol).font(.system(size: 19, weight: .semibold)).frame(height: 24)
            Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.75)
        }
    }
}

private struct SlantTray: View {
    @ObservedObject var tab: BrowserTab
    @Binding var page: SlantPage
    let dragged: String?
    let height: CGFloat
    let context: ToolbarActionContext
    let close: () -> Void
    @EnvironmentObject private var services: AppServices
    @EnvironmentObject private var profile: ProfileContext
    @EnvironmentObject private var adBlock: AdBlockEngine
    @EnvironmentObject private var runtime: ExtensionRuntime
    @EnvironmentObject private var userscripts: UserScriptStore
    @EnvironmentObject private var autofill: AutofillStore
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var arrived = false
    /// Scripts that belong to this page, whether or not they are switched on.
    @State private var pageScripts: [UUID] = []
    @State private var commandOrder = StableOrder()
    @State private var knownCommands: [String: ScriptMenuCommand] = [:]

    private var wide: Bool { sizeClass == .regular || verticalSizeClass == .compact }
    private var columns: Int { wide ? 12 : 6 }
    private var layout: PanelLayout { services.prefs.panelLayout }

    var body: some View {
        Group {
            switch page {
            case .main: ViewThatFits(in: .vertical) { mainPage; ScrollView(showsIndicators: false) { mainPage }.scrollDisabled(dragged != nil) }
            case .more: morePage
            case .arrange: arrangePage
            case .dark: detail("外观", manage: ("全局设置", .darkMode)) { darkPage }
            case .blocking: detail("拦截", manage: ("规则", .adblock)) { blockingPage }
            case .scripts: detail("脚本", manage: ("管理", .userscripts)) { scriptsPage }
            case .extensions: detail("扩展", manage: ("管理", .extensions)) { extensionsPage }
            case .translate: detail("翻译", manage: ("设置", .translation)) { translatePage }
            case .reader: detail("阅读") { readerPage }
            case .refresh: detail("定时刷新") { refreshPage }
            case .autofill: detail("自动填充") { autofillPage }
            case .video: detail("视频") { videoPage }
            }
        }
        .id(page)
        .transition(reduced ? .identity : .asymmetric(insertion: .offset(x: 46).combined(with: .opacity), removal: .identity))
        .buttonStyle(SlantPress()).foregroundStyle(Slant.ink)
        .frame(maxWidth: 760).frame(maxWidth: .infinity)
        .padding(.horizontal, 14).padding(.top, 42).padding(.bottom, 8)
        .background {
            ZStack {
                SlantLid(left: 22, right: 0).fill(Slant.red)
                SlantLid(left: 30, right: 14).fill(Slant.paper)
                    .offset(y: arrived ? 0 : 40).animation(Slant.motion(0.2, reduced: reduced, delay: 0.05), value: arrived)
            }.contentShape(Rectangle())
        }
        .onAppear { arrived = true; findScripts(); trackCommands() }
        .onChange(of: tab.url) { old, new in if old?.host != new?.host { pageScripts = [] }; findScripts() }
        .onChange(of: userscripts.scripts.count) { _, _ in findScripts() }
        .onChange(of: tab.injectedScripts) { _, _ in findScripts() }
        .onChange(of: tab.menuCommands) { _, _ in trackCommands() }
        .accessibilityElement(children: .contain).accessibilityIdentifier("slant.tray")
    }

    /// Closes the panel first, for tools that show something of their own.
    private func leave(_ action: @escaping () -> Void) {
        close()
        DispatchQueue.main.asyncAfter(deadline: .now() + (reduced ? 0 : 0.12), execute: action)
    }
    private func open(_ sheet: BrowserSheet) { leave { context.sheet.wrappedValue = sheet } }

    // MARK: Main page

    private var mainPage: some View {
        let site = SlantSite(tab: tab)
        return VStack(spacing: 8) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: wide ? 6 : 3), spacing: 8) {
                ForEach(Array(layout.switches.compactMap(SlantToggle.init).enumerated()), id: \.element.id) { index, item in
                    switchCell(item, site)
                        .offset(x: arrived || reduced ? 0 : (index % 2 == 0 ? -70 : 70)).opacity(arrived || reduced ? 1 : 0)
                        .animation(Slant.motion(0.17, reduced: reduced, delay: 0.04 + Double(index / 3) * 0.025), value: arrived)
                }
            }.padding(.horizontal, 5)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: columns), spacing: 1) {
                ForEach(Array(tools(.main).enumerated()), id: \.element.id) { index, action in tool(action, prominent: index < columns) }
                Button { if !HoldToDrag.holding { page = .more } } label: { ToolLabel(title: "更多", symbol: "ellipsis.circle").modifier(ToolTile(prominent: tools(.main).count < columns)) }
                    .accessibilityIdentifier("tray.more").tileFrame("tile.more")
            }
        }
    }
    private func tools(_ zone: PanelLayout.Zone) -> [SlantAction] { layout[zone].compactMap(SlantAction.init) }

    private func tool(_ action: SlantAction, prominent: Bool = false) -> some View {
        Button {
            if HoldToDrag.holding { return }
            if let target = action.page { page = target }
            else if action == .desktop { tab.toggleDesktopMode() } // its state shows here, so stay
            else { leave { action.perform(context) } }
        } label: {
            ToolLabel(title: action.short, symbol: action.symbol).modifier(ToolTile(prominent: prominent, on: action.isOn(tab), count: action.count(tab)))
        }
        .disabled(!action.available(tab, context.manager))
        .accessibilityLabel(action.title).accessibilityValue(action.isOn(tab) ? "开" : "").accessibilityIdentifier("tray." + action.rawValue)
        .accessibilityHint("长按可以排布")
        .tileFrame("tile." + action.rawValue)
    }

    private func switchCell(_ item: SlantToggle, _ site: SlantSite) -> some View {
        let on = item.isOn(site), usable = usable(item, site)
        let hold = { if let sheet = item.sheet { open(sheet) } else { page = item.page } }
        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text(item.title).font(.custom(Slant.fontName, fixedSize: 25)).lineLimit(1)
                Text(summary(item, site)).font(.system(size: 12)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .padding(.leading, 17).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .opacity(usable ? 1 : 0.35)
            .modifier(TapHold(tap: { if usable { flip(item, site) } }, hold: hold))
            .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
            .accessibilityLabel(item.title).accessibilityValue((on ? "开" : "关") + "，" + summary(item, site)).accessibilityIdentifier("tray." + item.rawValue)
            .accessibilityAction { if usable { flip(item, site) } }
            SlantShape(maxLean: 9).fill(on ? Slant.onBlock : Slant.ink).opacity(0.3).frame(width: 11, height: 40).accessibilityHidden(true)
            Image(icon: "chevron.forward").font(.system(size: 14, weight: .bold)).frame(width: 32).frame(maxHeight: .infinity)
                .modifier(TapHold(tap: { page = item.page }, hold: hold))
                .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
                .accessibilityLabel(item.title + "详情").accessibilityIdentifier("detail." + item.rawValue)
                .accessibilityAction { page = item.page }
        }
        .foregroundStyle(on ? Slant.onBlock : Slant.ink).frame(height: 58)
        .background { switchBack(on) }
        .animation(Slant.motion(0.16, reduced: reduced), value: on)
    }
    private func switchBack(_ on: Bool) -> some View {
        ZStack {
            SlantShape().fill(Slant.card)
            SlantShape().fill(Slant.red).overlay { SlantShape().fill(Slant.block).padding(.leading, 8) }
                .mask(alignment: .leading) { GeometryReader { Rectangle().frame(width: on ? $0.size.width : 0) } }
            SlantShape().stroke(Slant.edge, lineWidth: 2)
        }.accessibilityHidden(true)
    }

    private func usable(_ item: SlantToggle, _ site: SlantSite) -> Bool {
        switch item {
        case .dark: return !site.compatibility
        case .extensions: return !tab.isPrivate
        case .translate, .reader: return !tab.isHome && !site.compatibility
        default: return true
        }
    }
    private func flip(_ item: SlantToggle, _ site: SlantSite) {
        switch item {
        case .dark: site.toggleDark()
        case .blocking: site.toggleBlocking()
        // Without a page there is no site to switch them for: show the lists.
        case .scripts: if tab.isHome { page = .scripts } else { site.toggleScripts() }
        case .extensions: if tab.isHome { page = .extensions } else { site.toggleExtensions() }
        case .translate: leave { PageActions.translate(tab) }
        case .reader: open(.reader)
        }
    }
    private func summary(_ item: SlantToggle, _ site: SlantSite) -> String {
        if site.compatibility, [.dark, .translate, .reader].contains(item) { return "兼容模式" }
        switch item {
        case .dark: return site.darkSummary
        case .blocking:
            if !services.prefs.adBlockEnabled { return "全部已关" }
            return tab.isHome ? "全部网站" : (site.blocking ? "这个网站" : "本站放行")
        case .scripts:
            if tab.isHome { return "\(userscripts.scripts.filter(\.enabled).count) 个开着" }
            guard site.scripts else { return "本站停用" }
            return tab.injectedScripts.isEmpty ? "没有运行" : "\(tab.injectedScripts.count) 个运行"
        case .extensions:
            if tab.isPrivate { return "无痕不运行" }
            return tab.isHome || site.extensions ? "\(runtime.enabledExtensions.count) 个启用" : "本站停用"
        case .translate:
            if tab.isHome { return "要先开网页" }
            switch tab.translation {
            case .translating: return "正在翻译"
            case .translated(let original): return original ? "看译文" : "看原文"
            default: return TranslationLanguage.name(for: services.prefs.translationTargetLanguage)
            }
        case .reader: return tab.isHome ? "要先开网页" : "只看正文"
        }
    }

    // MARK: More and arranging

    private var morePage: some View {
        VStack(spacing: 8) {
            header("更多") {
                Button { page = .arrange } label: { Label("排布", icon: "square.grid.2x2").font(.system(size: 15, weight: .bold)).padding(.horizontal, 8).frame(height: 44) }
                    .accessibilityIdentifier("tray.arrange")
            }
            if tools(.more).isEmpty {
                Text("这里是空的，点「排布」拖进来。").font(.subheadline).foregroundStyle(Slant.soft).padding(.vertical, 16)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: columns), spacing: 1) { ForEach(tools(.more)) { tool($0) } }
        }
    }

    private var arrangePage: some View {
        VStack(spacing: 5) {
            HStack(spacing: 6) {
                Text("排布").font(.custom(Slant.fontName, fixedSize: 30)).padding(.leading, 8).accessibilityAddTraits(.isHeader)
                Spacer()
                Button { withAnimation(Slant.motion(0.2, reduced: reduced)) { services.prefs.panelLayout = .default } } label: {
                    Text("恢复默认").font(.system(size: 15, weight: .bold)).padding(.horizontal, 10).frame(height: 44)
                }.accessibilityIdentifier("arrange.reset")
                Button { page = .main } label: {
                    Text("完成").font(.system(size: 15, weight: .bold)).foregroundStyle(Color.white).frame(width: 74, height: 44).background { SlantBox(fill: Slant.red) }
                }.accessibilityIdentifier("arrange.done")
            }
            HStack(spacing: 4) {
                ForEach(layout.switches.compactMap(SlantToggle.init)) { item in
                    let on = item.isOn(SlantSite(tab: tab))
                    Text(item.title).font(.custom(Slant.fontName, fixedSize: 20)).foregroundStyle(on ? Slant.onBlock : Slant.ink)
                        .frame(maxWidth: .infinity).frame(height: 42).background { switchBack(on) }
                        .opacity(dragged == item.rawValue ? 0.25 : 1).tileFrame("tile.switch." + item.rawValue)
                        .accessibilityElement(children: .ignore).accessibilityLabel(item.title).accessibilityIdentifier("chip.switch." + item.rawValue)
                }
            }.padding(.horizontal, 4)
            ViewThatFits(in: .vertical) { zones; ScrollView(showsIndicators: false) { zones }.scrollDisabled(dragged != nil) }.layoutPriority(-1)
            zone(.hidden, "不显示", "随时可以拖回来")
        }
    }
    private var zones: some View {
        VStack(spacing: 5) {
            zone(.main, "面板上", wide ? "第一排是色块" : "第一排是大色块")
            zone(.more, "更多", "点「更多」才出现")
        }
    }
    private func zone(_ zone: PanelLayout.Zone, _ title: String, _ hint: String) -> some View {
        VStack(spacing: 1) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.custom(Slant.fontName, fixedSize: 20)).accessibilityAddTraits(.isHeader)
                Spacer()
                Text(hint).font(.system(size: 12)).foregroundStyle(Slant.soft)
            }.padding(.horizontal, 6)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: columns), spacing: 0) {
                ForEach(Array(tools(zone).enumerated()), id: \.element.id) { index, action in chip(action, prominent: zone == .main && index < columns) }
                if zone == .main {
                    ToolLabel(title: "更多", symbol: "ellipsis.circle").modifier(ToolTile(prominent: tools(.main).count < columns)).opacity(0.45).tileFrame("tile.more")
                        .accessibilityElement(children: .ignore).accessibilityLabel("更多，固定在最后")
                }
            }
            .overlay { if zone != .main && tools(zone).isEmpty { Text("拖到这里").font(.system(size: 13)).foregroundStyle(Slant.soft) } }
            .frame(minHeight: 54).padding(2)
            .overlay { Rectangle().strokeBorder(Slant.soft, style: StrokeStyle(lineWidth: 2, dash: [5, 4])).allowsHitTesting(false).accessibilityHidden(true) }
            .contentShape(Rectangle()).tileFrame("zone." + zone.rawValue)
            .accessibilityElement(children: .contain).accessibilityIdentifier("zone." + zone.rawValue)
        }
    }
    private func chip(_ action: SlantAction, prominent: Bool) -> some View {
        ToolLabel(title: action.short, symbol: action.symbol).modifier(ToolTile(prominent: prominent))
            .opacity(dragged == action.rawValue ? 0.2 : 1).tileFrame("tile." + action.rawValue)
            .accessibilityElement(children: .ignore).accessibilityLabel(action.title).accessibilityIdentifier("chip." + action.rawValue)
            .accessibilityAction(named: "放到面板上") { services.prefs.panelLayout.move(action.rawValue, to: .main) }
            .accessibilityAction(named: "放进更多") { services.prefs.panelLayout.move(action.rawValue, to: .more) }
            .accessibilityAction(named: "不显示") { services.prefs.panelLayout.move(action.rawValue, to: .hidden) }
    }

    // MARK: Building blocks of the detail pages

    private func header(_ title: String, @ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: 10) {
            Button { page = .main } label: {
                Image(icon: "chevron.backward").font(.system(size: 17, weight: .bold)).foregroundStyle(Color.white).frame(width: 50, height: 44).background { SlantBox(fill: Slant.red) }
            }.accessibilityLabel("返回").accessibilityIdentifier("tray.back")
            Text(title).font(.custom(Slant.fontName, fixedSize: 30)).lineLimit(1).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            trailing()
        }.padding(.leading, 4)
    }
    private func detail(_ title: String, manage: (String, BrowserSheet)? = nil, @ViewBuilder content: @escaping () -> some View) -> some View {
        VStack(spacing: 6) {
            header(title) {
                if let manage {
                    Button { open(manage.1) } label: {
                        HStack(spacing: 3) { Text(manage.0); Image(icon: "chevron.forward").font(.system(size: 12, weight: .bold)) }
                            .font(.system(size: 15, weight: .bold)).padding(.horizontal, 8).frame(height: 44)
                    }.accessibilityIdentifier("tray.manage")
                }
            }
            // At most about half of the page area, so the page stays in view.
            AtMost(height: max(150, height * (verticalSizeClass == .compact ? 0.6 : 0.5))) {
                ViewThatFits(in: .vertical) { VStack(spacing: 0) { content() }; ScrollView { VStack(spacing: 0) { content() } } }
            }
        }.padding(.horizontal, 2)
    }
    private func line(_ title: String, _ detail: String = "", icon: UIImage? = nil, on: Bool? = nil, id: String = "", flip: @escaping () -> Void = {}) -> some View {
        HStack(spacing: 10) {
            if let icon { Image(uiImage: icon).resizable().scaledToFit().frame(width: 24, height: 24).accessibilityHidden(true) }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 16, weight: .bold)).lineLimit(1)
                if !detail.isEmpty { Text(detail).font(.system(size: 13)).foregroundStyle(Slant.soft).lineLimit(1) }
            }
            Spacer(minLength: 6)
            if let on {
                Button(action: flip) {
                    Text(on ? "开" : "关").font(.custom(Slant.fontName, fixedSize: 19)).foregroundStyle(on ? Slant.onBlock : Slant.ink)
                        .frame(width: 62, height: 34).background { SlantBox(fill: on ? Slant.block : Slant.card, stroke: Slant.edge) }.frame(height: 46).contentShape(Rectangle())
                }.accessibilityLabel(title).accessibilityValue(on ? "开" : "关").accessibilityIdentifier(id)
            }
        }.padding(.horizontal, 4).frame(minHeight: 52).modifier(SlantRule())
    }
    private func block(_ title: String, on: Bool = false, id: String = "tray.choice", action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 14, weight: .bold)).lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.center)
                .foregroundStyle(on ? Slant.onBlock : Slant.ink).padding(.horizontal, 14)
                .frame(maxWidth: .infinity, minHeight: 46).background { SlantBox(fill: on ? Slant.block : Slant.card, stroke: Slant.edge) }.contentShape(Rectangle())
        }.accessibilityLabel(title).accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier(id)
    }
    private func blocks(_ count: Int = 2, @ViewBuilder _ content: () -> some View) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: count), spacing: 7, content: content)
            .padding(.horizontal, 4).padding(.vertical, 8)
    }
    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(Slant.soft).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4).padding(.vertical, 8)
    }

    // MARK: Scripts

    private func findScripts() {
        let url = tab.isHome ? nil : tab.url, running = tab.injectedScripts
        let found = userscripts.scripts.filter { script in
            guard let url else { return true }
            return running.contains(script.id) || script.metadata.matches(url)
        }
        // Scripts with commands first, switched-off ones last. The order then holds while the panel
        // is open, so nothing moves away from the finger when a script is switched.
        let withCommands = Set(tab.menuCommands.map(\.scriptID))
        func rank(_ script: InstalledUserScript) -> Int { withCommands.contains(script.id) ? 0 : (running.contains(script.id) ? 1 : (script.enabled ? 2 : 3)) }
        let kept = pageScripts.filter { id in found.contains { $0.id == id } }
        pageScripts = kept + (0...3).flatMap { level in found.filter { rank($0) == level && !kept.contains($0.id) }.map(\.id) }
    }
    private func trackCommands() {
        for command in tab.menuCommands { knownCommands[command.id] = command }
        // While a page reloads its commands are gone for a moment: keep showing the last ones.
        if tab.menuCommands.isEmpty && tab.isLoading { return }
        commandOrder.update(tab.menuCommands.map(\.id))
    }
    private func commands(of script: UUID) -> [ScriptMenuCommand] {
        commandOrder.ids.compactMap { knownCommands[$0] }.filter { $0.scriptID == script }
    }

    @ViewBuilder private var scriptsPage: some View {
        let site = SlantSite(tab: tab)
        let listed = pageScripts.compactMap { userscripts.script($0) }
        if !tab.isHome { line("在这个网站运行脚本", on: site.scripts, id: "scripts.site") { site.toggleScripts() } }
        Group {
            if listed.isEmpty { note(tab.isHome ? "还没有安装脚本。" : "没有适用于这个网页的脚本。") }
            ForEach(listed) { script in
                line(script.name, scriptState(script, site), on: script.enabled, id: "script." + script.name) {
                    userscripts.setEnabled(script.id, !script.enabled)
                    site.reload()
                }
                let list = script.enabled && !tab.isHome ? commands(of: script.id) : []
                if !list.isEmpty {
                    // Tapping one leaves the panel open, so commands can be switched in a row.
                    blocks { ForEach(list) { command in block(command.title, id: "command." + command.title) { tab.runMenuCommand(command) } } }
                        .modifier(SlantRule())
                }
            }
        }.disabled(!tab.isHome && !site.scripts)
    }
    private func scriptState(_ script: InstalledUserScript, _ site: SlantSite) -> String {
        if !script.enabled { return "已关闭" }
        if tab.isHome { return "已开启" }
        return tab.injectedScripts.contains(script.id) ? "运行中" : "没有运行"
    }

    // MARK: Extensions

    @ViewBuilder private var extensionsPage: some View {
        let site = SlantSite(tab: tab)
        let entries = tab.isHome || tab.isPrivate ? [] : runtime.contextMenuEntries(for: ["page", "all", "frame"], tab: tab, linkURL: nil)
        if tab.isPrivate { note("扩展在无痕标签页中不运行。") }
        else if !tab.isHome { line("在这个网站运行扩展", on: site.extensions, id: "extensions.site") { site.toggleExtensions() } }
        Group {
            if runtime.records.isEmpty { note("还没有安装扩展。") }
            ForEach(runtime.records) { record in
                let ext = record.enabled ? runtime.loaded[record.id] : nil
                line(record.name, record.lastErrors.first ?? (record.enabled ? "已启用" : "已停用"), icon: ext.flatMap { $0.actionState(for: tab.numericID).icon ?? $0.icon },
                     on: record.enabled, id: "extension." + record.name) {
                    runtime.setEnabled(record.id, !record.enabled)
                    site.reload()
                }
                if let ext, !tab.isPrivate {
                    let state = ext.actionState(for: tab.numericID)
                    blocks {
                        block(state.badgeText.isEmpty ? "打开" : "打开（\(state.badgeText)）") { leave { runtime.performAction(ext, tab: tab) } }.disabled(!state.enabled)
                        if ext.manifest.optionsPage != nil { block("选项") { leave { runtime.openOptions(ext, from: tab) } } }
                        if !tab.isHome && record.hostAccess == .onClick { block("在此网站运行") { runtime.runOnCurrentSite(ext, tab: tab) } }
                        ForEach(Array(entries.filter { $0.extID == record.id }.enumerated()), id: \.offset) { _, entry in
                            block(entry.title, on: entry.checked) { entry.run() }.disabled(!entry.enabled)
                        }
                    }.modifier(SlantRule())
                }
            }
        }.disabled(!tab.isHome && !tab.isPrivate && !site.extensions)
    }

    // MARK: Blocking

    @ViewBuilder private var blockingPage: some View {
        let site = SlantSite(tab: tab)
        line(tab.isHome ? "在全部网站拦截广告" : "拦截这个网站的广告", services.prefs.adBlockEnabled ? "" : "全部网站都已关闭，打开会一起恢复", on: site.blocking, id: "blocking.site") { site.toggleBlocking() }
        if !tab.isHome {
            let prefix = (tab.host ?? "") + "##"
            let own = adBlock.customRuleLines.filter { $0.hasPrefix(prefix) }
            blocks {
                block("隐藏网页元素", id: "blocking.pick") { leave { PageActions.elementPicker(tab) } }
                block(own.isEmpty ? "没有隐藏的元素" : "恢复隐藏的 \(own.count) 个元素", id: "blocking.restore") {
                    adBlock.setCustomRules(adBlock.customRules.components(separatedBy: .newlines)
                        .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix(prefix) }.joined(separator: "\n"))
                    site.reload()
                }.disabled(own.isEmpty)
            }
        }
    }

    // MARK: Appearance, translation, reading

    @ViewBuilder private var darkPage: some View {
        if tab.isHome || tab.host == nil {
            line("全部网站的深色模式")
            blocks(3) {
                darkChoice("跟随系统", services.prefs.pageDarkMode == .auto) { services.prefs.pageDarkMode = .auto }
                darkChoice("始终开启", services.prefs.pageDarkMode == .on) { services.prefs.pageDarkMode = .on }
                darkChoice("始终关闭", services.prefs.pageDarkMode == .off) { services.prefs.pageDarkMode = .off }
            }
        } else {
            let own = tab.siteSettings.darkMode ?? .auto
            line("这个网站的深色模式", SlantSite(tab: tab).compatibility ? "兼容模式中不可用" : "")
            blocks(3) {
                darkChoice("跟随全局", own == .auto) { tab.setPageDarkMode(nil) }
                darkChoice("始终开启", own == .on) { tab.setPageDarkMode(.on) }
                darkChoice("始终关闭", own == .off) { tab.setPageDarkMode(.off) }
            }.disabled(SlantSite(tab: tab).compatibility)
        }
    }
    private func darkChoice(_ title: String, _ on: Bool, _ choose: @escaping () -> Void) -> some View { block(title, on: on, id: "dark." + title, action: choose) }

    private var languages: [String] {
        let current = services.prefs.translationTargetLanguage
        var list = ["zh-CN", "zh-TW", "en", "ja", "ko", "fr"].filter { code in TranslationLanguage.common.contains { $0.code == code } }
        if !list.contains(current) { list.insert(current, at: 0) }
        return list
    }
    @ViewBuilder private var translatePage: some View {
        let site = SlantSite(tab: tab), usable = !tab.isHome && !site.compatibility
        line(site.translated ? "正在看译文" : "翻译这一页", tab.isHome ? "打开网页后可用" : (site.compatibility ? "兼容模式中不可用" : ""), on: site.translated, id: "translate.page") { PageActions.translate(tab) }
            .disabled(!usable)
        line("译成")
        blocks(3) {
            ForEach(languages, id: \.self) { code in
                block(TranslationLanguage.name(for: code), on: code == services.prefs.translationTargetLanguage) {
                    services.prefs.translationTargetLanguage = code
                    if usable { TranslationCoordinator.translate(tab, target: code) }
                }
            }
        }
    }

    @ViewBuilder private var readerPage: some View {
        let site = SlantSite(tab: tab)
        blocks(3) {
            block("字小一点") { services.prefs.readerFontSize = max(12, services.prefs.readerFontSize - 1) }
            Text("\(services.prefs.readerFontSize)").font(.custom(Slant.fontName, fixedSize: 26)).frame(maxWidth: .infinity, minHeight: 46).accessibilityLabel("字号 \(services.prefs.readerFontSize)")
            block("字大一点") { services.prefs.readerFontSize = min(34, services.prefs.readerFontSize + 1) }
            ForEach([("紧凑", 1.4), ("标准行距", 1.7), ("宽松", 2.0)], id: \.1) { name, value in
                block(name, on: services.prefs.readerLineHeight == value) { services.prefs.readerLineHeight = value }
            }
        }.modifier(SlantRule())
        blocks(5) {
            ForEach([("自动", "auto"), ("浅色", "light"), ("米色", "sepia"), ("灰色", "gray"), ("深色", "dark")], id: \.1) { name, value in
                block(name, on: services.prefs.readerTheme == value) { services.prefs.readerTheme = value }
            }
        }
        Button { open(.reader) } label: {
            Text("开始阅读").font(.system(size: 16, weight: .bold)).foregroundStyle(Color.white).frame(maxWidth: .infinity, minHeight: 48).background { SlantBox(fill: Slant.red) }
        }.padding(.horizontal, 4).padding(.vertical, 6).disabled(tab.isHome || site.compatibility).accessibilityIdentifier("reader.open")
    }

    // MARK: Tools with choices

    private var refreshPage: some View {
        let interval = Int(tab.autoRefreshInterval ?? 0), presets = [0, 5, 10, 30, 60, 300]
        return blocks(3) {
            ForEach(presets, id: \.self) { seconds in
                block(PageActions.refreshTitle(seconds), on: interval == seconds, id: "refresh.\(seconds)") { tab.autoRefreshInterval = seconds == 0 ? nil : TimeInterval(seconds) }
            }
            block(presets.contains(interval) ? "自定义…" : "\(interval) 秒", on: !presets.contains(interval)) { PageActions.askCustomRefresh(tab) }
        }.disabled(tab.isHome)
    }
    private var autofillPage: some View {
        blocks {
            block("填充密码") { leave { AutofillCoordinator.fillLogin(tab) } }
            block("填充个人信息") { leave { AutofillCoordinator.fillProfile(tab) } }
            ForEach(autofill.cards) { card in
                block("填充 \(card.nickname.isEmpty ? card.masked : card.nickname)") { leave { AutofillCoordinator.fillCard(tab, card: card) } }
            }
        }.disabled(tab.isHome)
    }
    private var videoPage: some View {
        blocks(3) {
            block("画中画") { PageActions.videoAction(tab, "pip") }
            block("全屏") { leave { PageActions.videoAction(tab, "fullscreen") } }
            block("播放 / 暂停") { PageActions.videoAction(tab, "play") }
        }.disabled(tab.isHome)
    }
}

/// As tall as its content, up to a limit. (A frame with maxHeight grows to the limit instead.)
private struct AtMost: Layout {
    let height: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: min(proposal.height ?? height, height))) ?? .zero
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// The square a tool sits in. The first row is set in solid slanted blocks.
private struct ToolTile: ViewModifier {
    var prominent = false
    var on = false
    var count = 0
    func body(content: Content) -> some View {
        content.foregroundStyle(on ? Slant.onBlock : Slant.ink).padding(.horizontal, prominent ? 5 : 1)
            .frame(maxWidth: .infinity).frame(height: prominent ? 54 : 51)
            .background { if on { SlantBox(fill: Slant.block) } else if prominent { SlantBox(fill: Slant.gray) } }
            .overlay(alignment: .top) {
                if count > 0 {
                    Text("\(min(count, 99))").font(.system(size: 11, weight: .bold)).foregroundStyle(Color.white)
                        .padding(.horizontal, 4).frame(minWidth: 16, minHeight: 15).background(Slant.red).offset(x: 14, y: 2)
                }
            }
            .padding(.bottom, prominent ? 4 : 0).contentShape(Rectangle())
    }
}
