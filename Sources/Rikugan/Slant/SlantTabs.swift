import SwiftUI

/// Tab overview of the slanted interface: identities on top, then every space (private, groups,
/// ungrouped) as its own section.
struct SlantTabs: View {
    let close: () -> Void
    @EnvironmentObject private var services: AppServices
    @EnvironmentObject private var manager: TabManager
    @EnvironmentObject private var profile: ProfileContext
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var query = ""
    @State private var searching = false
    @State private var showNewProfile = false
    @State private var showNewGroup = false
    @State private var showGroupOrder = false
    @State private var renaming: TabGroupSnapshot?
    @State private var deleting: TabGroupSnapshot?
    @State private var name = ""

    var body: some View {
        VStack(spacing: 0) {
            header
            if searching {
                TextField("搜索标签", text: $query).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .modifier(FieldFrame(slant: true)).accessibilityIdentifier("tabs.search")
                    .padding(.horizontal, 18).padding(.bottom, 10).frame(maxWidth: 760)
            }
            identities
            list
            footer
        }
        .buttonStyle(SlantPress()).foregroundStyle(Slant.ink)
        .background(Slant.paper.ignoresSafeArea())
        .sheet(isPresented: $showGroupOrder) { GroupOrderSheet().environmentObject(manager) }
        .alert("新建身份", isPresented: $showNewProfile) {
            TextField("例如：工作、小号", text: $name)
            Button("取消", role: .cancel) { name = "" }
            Button("创建") {
                let trimmed = take()
                guard !trimmed.isEmpty else { return }
                services.profiles.create(name: trimmed, symbol: "briefcase")
                if let created = services.profiles.profiles.last { services.profiles.switchTo(created.id) }
            }
        } message: { Text("每个身份有独立的登录状态、书签、脚本和扩展。图标可以在设置里改。") }
        .alert("新建标签页组", isPresented: $showNewGroup) {
            TextField("名称", text: $name)
            Button("取消", role: .cancel) { name = "" }
            Button("创建") { let trimmed = take(); if !trimmed.isEmpty { manager.createGroup(name: trimmed) } }
        }
        .alert("重命名标签页组", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { group in
            TextField("名称", text: $name)
            Button("取消", role: .cancel) { name = "" }
            Button("好") { let trimmed = take(); if !trimmed.isEmpty { manager.renameGroup(group.id, to: trimmed) } }
        }
        .alert("删除标签页组？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { group in
            Button("只删组，保留标签页") { manager.deleteGroup(group.id, mode: .moveTabsToDefault) }
            Button("连同标签页一起关闭", role: .destructive) { manager.deleteGroup(group.id, mode: .closeTabs) }
            Button("取消", role: .cancel) {}
        } message: { Text($0.name) }
    }
    private func take() -> String { defer { name = "" }; return name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var header: some View {
        HStack(spacing: 2) {
            CutTitle(text: "标签", size: 44)
            Spacer(minLength: 4)
            Button { name = ""; showNewProfile = true } label: { Label("新身份", icon: "plus").font(.system(size: 15, weight: .bold)).frame(minHeight: 46).padding(.horizontal, 6) }
                .accessibilityIdentifier("tabs.newProfile")
            Button { searching.toggle(); if !searching { query = "" } } label: {
                Image(icon: searching ? "xmark" : "magnifyingglass").font(.system(size: 18, weight: .bold)).frame(width: 42, height: 46)
            }.accessibilityLabel(searching ? "收起搜索" : "搜索标签")
            organize
        }.padding(.leading, 20).padding(.trailing, 8).padding(.top, 8).padding(.bottom, 10).frame(maxWidth: 760).frame(maxWidth: .infinity)
    }

    private var organize: some View {
        Menu {
            Button { name = ""; showNewGroup = true } label: { Label("新建标签页组", icon: "plus") }
            if manager.groups.count > 1 { Button { showGroupOrder = true } label: { Label("调整组顺序…", icon: "arrow.up.arrow.down") } }
            if !manager.recentlyClosed.isEmpty {
                Menu {
                    ForEach(manager.recentlyClosed.prefix(15)) { snapshot in
                        Button(snapshot.title.isEmpty ? snapshot.url : snapshot.title) { manager.reopen(snapshot); close() }
                    }
                } label: { Label("最近关闭的标签页", icon: "arrow.uturn.backward") }
            }
            if let active = manager.activeTab { Button { manager.closeOthers(than: active) } label: { Label("关闭同组其他标签页", icon: "xmark.square") } }
            Button(role: .destructive) { manager.closeAll() } label: { Label("关闭「\(manager.currentSpaceTitle)」的 \(manager.visibleTabs.count) 个标签页", icon: "xmark") }
        } label: { Image(icon: "ellipsis.circle").font(.system(size: 21, weight: .bold)).foregroundStyle(Slant.ink).frame(width: 42, height: 46).contentShape(Rectangle()) }
            .accessibilityLabel("整理").accessibilityIdentifier("tabs.organize")
    }

    private var identities: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: -4) {
                ForEach(Array(services.profiles.profiles.enumerated()), id: \.element.id) { index, info in
                    let on = info.id == profile.id
                    Button { services.profiles.switchTo(info.id) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 7) {
                            Text(info.name).font(.custom(Slant.fontName, fixedSize: on ? 36 : 26)).lineLimit(1)
                            if on { Text("\(manager.tabs.count)").font(.system(size: 14, weight: .bold)) }
                        }.foregroundStyle(on || index % 2 == 1 ? Slant.onBlock : Slant.ink)
                            .padding(.horizontal, on ? 40 : 26).frame(minWidth: on ? 150 : 96).frame(height: 78)
                            .background { SlantBox(fill: on ? Slant.red : (index % 2 == 1 ? Slant.block : Slant.gray)) }
                    }.accessibilityLabel(info.name).accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("tabs.profile." + info.name)
                }
            }.padding(.leading, -14).padding(.trailing, 16)
                .animation(Slant.motion(0.18, reduced: reduced), value: profile.id)
        }.frame(maxWidth: 760)
    }

    // MARK: Sections

    private func shown(_ tabs: [BrowserTab]) -> [BrowserTab] {
        let sorted = tabs.filter(\.pinned) + tabs.filter { !$0.pinned }
        guard !query.isEmpty else { return sorted }
        return sorted.filter { $0.title.localizedCaseInsensitiveContains(query) || ($0.url?.absoluteString ?? "").localizedCaseInsensitiveContains(query) }
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let closed = manager.recentlyClosed.first, query.isEmpty {
                        Button { withAnimation(Slant.motion(0.2, reduced: reduced)) { manager.reopen(closed) } } label: {
                            Label("恢复最近关闭 · \(closed.title.isEmpty ? closed.url : closed.title)", icon: "arrow.uturn.backward")
                                .font(.system(size: 14, weight: .semibold)).lineLimit(1).frame(minHeight: 44)
                        }.accessibilityIdentifier("tabs.reopen")
                    }
                    let privateTabs = shown(manager.privateTabs)
                    if !privateTabs.isEmpty { section("无痕", privateTabs, red: true) { manager.newTab(isPrivate: true); close() } }
                    ForEach(manager.groups) { group in
                        section(group.name, shown(manager.tabs(inGroup: group.id)), group: group) { add(to: group.id) }
                    }
                    let loose = shown(manager.tabs(inGroup: nil))
                    if !loose.isEmpty || manager.groups.isEmpty {
                        section(manager.groups.isEmpty ? "打开的" : "未分组", loose) { add(to: nil) }
                    }
                }.padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 24).frame(maxWidth: 760).frame(maxWidth: .infinity)
            }
            // Open on the tab that was just being viewed.
            .onAppear { DispatchQueue.main.async { if manager.tabs.count > 6, let id = manager.activeTabID { proxy.scrollTo(id, anchor: .center) } } }
        }
    }

    private func add(to group: UUID?) {
        let wasEmpty = manager.tabs(inGroup: group).isEmpty
        manager.switchToGroup(group) // opens a first tab by itself when the group is empty
        if !wasEmpty { manager.newTab(isPrivate: false) }
        close()
    }

    private func section(_ title: String, _ tabs: [BrowserTab], group: TabGroupSnapshot? = nil, red: Bool = false, add: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SlantHeading(title: title, red: red) {
                HStack(spacing: 2) {
                    Text("\(tabs.count) 个")
                    if let group {
                        Menu {
                            Button { name = group.name; renaming = group } label: { Label("重命名", icon: "pencil") }
                            Button(role: .destructive) { deleting = group } label: { Label("删除标签页组", icon: "trash") }
                        } label: { Image(icon: "slider.horizontal.3").font(.system(size: 15, weight: .semibold)).foregroundStyle(Slant.ink).frame(width: 40, height: 42).contentShape(Rectangle()) }
                            .accessibilityLabel("编辑标签页组 \(title)")
                    }
                    Button(action: add) { Image(icon: "plus").font(.system(size: 15, weight: .bold)).foregroundStyle(Slant.ink).frame(width: 40, height: 42) }
                        .accessibilityLabel("在\(title)中新建标签页")
                }
            }.padding(.top, 8).padding(.bottom, 2)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 240), spacing: 12)], spacing: 14) {
            ForEach(tabs) { tab in
                SlantTabCard(tab: tab, on: tab.id == manager.activeTabID, select: { manager.select(tab); close() }, remove: { remove(tab) })
                    .id(tab.id)
                    .draggable(tab.id.uuidString)
                    .dropDestination(for: String.self) { items, _ in
                        guard let raw = items.first, let dragged = manager.tabs.first(where: { $0.id.uuidString == raw }), dragged !== tab else { return false }
                        withAnimation(Slant.motion(0.2, reduced: reduced)) { manager.move(dragged, before: tab) }
                        return true
                    }
                    .transition(reduced ? .identity : .asymmetric(insertion: .opacity, removal: .modifier(active: SlantToss(on: true), identity: SlantToss(on: false))))
            }
            }.padding(.top, 10)
        }.padding(.bottom, 14)
    }
    private func remove(_ tab: BrowserTab) { withAnimation(Slant.motion(0.2, reduced: reduced)) { manager.close(tab) } }

    private var footer: some View {
        HStack(spacing: 10) {
            bottomButton("新标签", "plus", Slant.red) { manager.newTab(isPrivate: false); close() }.accessibilityIdentifier("tabs.new")
            bottomButton("无痕标签", "hand.raised", Slant.block) { manager.newTab(isPrivate: true); close() }.accessibilityIdentifier("tabs.private")
            Button("完成", action: close).font(.system(size: 16, weight: .bold)).frame(minWidth: 70, minHeight: 46).accessibilityIdentifier("tabs.done")
        }.padding(.horizontal, 16).padding(.top, 9).padding(.bottom, 7).frame(maxWidth: 760).frame(maxWidth: .infinity).background(Slant.paper)
            .overlay(alignment: .top) { Rectangle().fill(Slant.edge).frame(height: 4) }
    }
    private func bottomButton(_ title: String, _ symbol: String, _ fill: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, icon: symbol).font(.system(size: 15, weight: .bold)).lineLimit(1).foregroundStyle(Color.white)
                .frame(maxWidth: .infinity).frame(height: 46).background { SlantBox(fill: fill, stroke: fill == Slant.block ? Slant.edge : nil, width: 1) }
        }
    }
}

/// Closed cards are flung off to the right.
private struct SlantToss: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View { content.offset(x: on ? 460 : 0, y: on ? -18 : 0).rotationEffect(.degrees(on ? 6 : 0)).opacity(on ? 0.2 : 1) }
}

private struct SlantTabCard: View {
    @ObservedObject var tab: BrowserTab
    let on: Bool
    let select: () -> Void
    let remove: () -> Void

    private var shape: SlantShape { SlantShape(maxLean: 16) }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button(action: select) {
                // The page picture is an overlay of a fixed slot, so it can never reach (or take
                // taps from) a neighbouring card.
                Slant.card.frame(height: 196).frame(maxWidth: .infinity)
                    .overlay(alignment: .top) {
                        if let image = tab.thumbnail, !tab.isHome { Image(uiImage: image).resizable().scaledToFill() } else {
                            Text(tab.isHome ? "新" : String(title.prefix(1)).uppercased()).font(.custom(Slant.fontName, fixedSize: 76))
                                .foregroundStyle(tab.isPrivate ? Slant.red : Slant.gray).frame(maxHeight: .infinity).padding(.bottom, 48)
                        }
                    }
                    .clipped()
                    .overlay(alignment: .bottom) { caption }
                    .clipShape(shape)
                    .overlay { shape.stroke(on ? Slant.red : Slant.edge, lineWidth: on ? 5 : 2) }
                    .contentShape(shape)
            }.accessibilityLabel(title).accessibilityValue(notes).accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("tabs.card")
            Button(action: remove) {
                Image(icon: "xmark").font(.system(size: 12, weight: .black)).foregroundStyle(Slant.onBlock).frame(width: 34, height: 28)
                    .background { SlantBox(fill: Slant.block, stroke: Slant.edge, width: 1) }.frame(width: 48, height: 46).contentShape(Rectangle())
            }.accessibilityLabel("关闭 " + title).accessibilityIdentifier(on ? "tabs.close.current" : "tabs.close")
        }
        .contentShape(.dragPreview, shape)
        .contextMenu { TabContextMenu(tab: tab) }
    }
    private var caption: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 5) {
                if tab.pinned { Image(icon: "pin.fill").font(.system(size: 11)).accessibilityLabel("已固定") }
                if let icon = tab.favicon, !tab.isHome { Image(uiImage: icon).resizable().frame(width: 15, height: 15) }
                else if tab.isPrivate { Image(icon: "hand.raised").font(.system(size: 12, weight: .bold)) }
                Text(title).font(.system(size: 14, weight: .bold)).lineLimit(1)
            }
            Text(notes.isEmpty ? (tab.isHome ? "首页" : SlantText.host(tab.url?.absoluteString ?? "")) : notes)
                .font(.system(size: 12)).foregroundStyle(Slant.onBlockSoft).lineLimit(1)
        }
        .foregroundStyle(Slant.onBlock).padding(.leading, 20).padding(.trailing, 14)
        .frame(maxWidth: .infinity, alignment: .leading).frame(height: 48).background(Slant.block)
    }

    private var title: String { tab.isHome ? "新标签页" : (tab.title.isEmpty ? SlantText.host(tab.url?.absoluteString ?? "") : tab.title) }
    /// What runs or is switched off for this site, so a card explains itself without opening it.
    private var notes: String {
        guard !tab.isHome else { return "" }
        let site = SlantSite(tab: tab)
        var parts: [String] = []
        if !site.scripts { parts.append("脚本关") } else if !tab.injectedScripts.isEmpty { parts.append("脚本 \(tab.injectedScripts.count)") }
        if !tab.isPrivate && !site.extensions { parts.append("扩展关") }
        if AppServices.shared.prefs.adBlockEnabled && !site.blocking { parts.append("拦截关") }
        return parts.joined(separator: " · ")
    }
}
