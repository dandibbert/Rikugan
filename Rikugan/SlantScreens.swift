import SwiftUI

// MARK: - Tabs and identities

extension TabsView {
    private func matches(_ tab: BrowserTab) -> Bool {
        query.isEmpty || tab.pageTitle.localizedCaseInsensitiveContains(query) || tab.address.localizedCaseInsensitiveContains(query)
    }
    private var privateTabs: [BrowserTab] { session.tabs.filter { $0.isPrivate && matches($0) } }
    private func members(_ id: UUID?) -> [BrowserTab] { session.tabs.filter { !$0.isPrivate && $0.groupID == id && matches($0) } }

    var slantBody: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                CutTitle(text: "标签", size: embedded ? 34 : 44)
                Spacer(minLength: 4)
                Button { addingProfile = true } label: { Label("新身份", systemImage: "plus").font(.system(size: 15, weight: .bold)).frame(minHeight: 46).padding(.horizontal, 6) }
                    .accessibilityIdentifier("tabs.newProfile")
                Button { searching.toggle(); if !searching { query = "" } } label: { Image(systemName: searching ? "xmark" : "magnifyingglass").font(.system(size: 18, weight: .bold)).frame(width: 42, height: 46) }
                    .accessibilityLabel(searching ? "收起搜索" : "搜索标签")
                organizeMenu
            }.padding(.leading, 20).padding(.trailing, 8).padding(.top, 8).padding(.bottom, 10)
            if searching {
                TextField("搜索标签", text: $query).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .padding(.horizontal, 20).frame(height: 44).background { SlantBox(fill: Slant.card, stroke: Slant.edge) }
                    .padding(.horizontal, 18).padding(.bottom, 10)
            }
            identities
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let closed = model.profile.closedTabs.first, query.isEmpty {
                        Button { withAnimation(Slant.motion(0.2, reduced: reduced)) { session.reopenClosed() } } label: {
                            Label("恢复最近关闭 · \(closed.title)", systemImage: "arrow.uturn.backward").font(.system(size: 14, weight: .semibold)).lineLimit(1).frame(minHeight: 44)
                        }
                    }
                    if !privateTabs.isEmpty { section("无痕", privateTabs, red: true) }
                    ForEach(model.profile.tabGroups) { group in
                        section(group.name, members(group.id))
                    }
                    if !members(nil).isEmpty || model.profile.tabGroups.isEmpty { section(model.profile.tabGroups.isEmpty ? "打开的" : "未分组", members(nil)) }
                }.padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 24).frame(maxWidth: 760).frame(maxWidth: .infinity)
            }
            footer
        }
        .buttonStyle(SlantPress()).foregroundStyle(Slant.ink)
        .background(Slant.paper.ignoresSafeArea())
        .alert("新建身份空间", isPresented: $addingProfile) {
            TextField("例如：工作、小号", text: $profileName)
            Button("取消", role: .cancel) {}
            Button("创建") {
                let name = profileName.trimmingCharacters(in: .whitespacesAndNewlines); profileName = ""
                guard !name.isEmpty else { return }
                model.keepsTabsOpen = !embedded; model.addProfile(name)
            }
        }
    }
    private var organizeMenu: some View {
        Menu {
            Button("新建标签组", systemImage: "folder.badge.plus") { naming = true }
            if let openWindow { Button("新窗口", systemImage: "macwindow.badge.plus") { openWindow() } }
            if let current = session.activeTab { Button("关闭其他", systemImage: "xmark.square") { session.closeOthers(keeping: current) } }
            Button("关闭全部", systemImage: "trash", role: .destructive) { session.closeAllTabs() }
            ForEach(model.profile.tabGroups) { group in
                Menu(group.name) {
                    Button("重命名") { renameGroup(group) }
                    Button("删除标签组", role: .destructive) { deletingGroup = group }
                }
            }
        } label: { Image(systemName: "ellipsis").font(.system(size: 19, weight: .bold)).frame(width: 42, height: 46) }
            .accessibilityLabel("整理").accessibilityIdentifier("tabs.organize")
    }
    private var identities: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: -4) {
                ForEach(Array(model.state.profiles.enumerated()), id: \.element.id) { index, profile in
                    let on = profile.id == model.state.activeProfileID
                    Button {
                        guard !on else { return }
                        model.keepsTabsOpen = !embedded; model.activate(profile.id)
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 7) {
                            Text(profile.name).font(.custom(Slant.fontName, fixedSize: on ? 36 : 26)).lineLimit(1)
                            Text("\(on ? session.tabs.count : profile.tabs.count)").font(.system(size: 14, weight: .bold))
                        }.foregroundStyle(on || index % 2 == 1 ? Slant.onBlock : Slant.ink)
                            .padding(.horizontal, on ? 40 : 26).frame(minWidth: on ? 150 : 96).frame(height: embedded ? 62 : 78)
                            .background { SlantBox(fill: on ? Slant.red : (index % 2 == 1 ? Slant.block : Slant.gray)) }
                    }.accessibilityLabel(profile.name).accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("tabs.profile." + profile.name)
                }
            }.padding(.leading, -14).padding(.trailing, 16)
                .animation(Slant.motion(0.18, reduced: reduced), value: model.state.activeProfileID)
        }
    }
    private func section(_ title: String, _ tabs: [BrowserTab], red: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SlantHeading(title: title, red: red) { Text("\(tabs.count) 个") }.padding(.top, 8).padding(.bottom, 2)
            ForEach(tabs) { tab in
                SlantTabCard(tab: tab, session: session, select: { session.select(tab); close() }, remove: { remove(tab) })
                    .transition(reduced ? .identity : .asymmetric(insertion: .opacity, removal: .modifier(active: SlantToss(on: true), identity: SlantToss(on: false))))
            }
        }.padding(.bottom, 10)
    }
    private func remove(_ tab: BrowserTab) { withAnimation(Slant.motion(0.2, reduced: reduced)) { session.close(tab) } }
    private var footer: some View {
        HStack(spacing: 10) {
            bottomButton("新标签", "plus", Slant.red) { session.addTab(); close() }.accessibilityIdentifier("tabs.new")
            bottomButton("无痕标签", "eyeglasses", Slant.block) { session.addTab(isPrivate: true); close() }.accessibilityIdentifier("tabs.private")
            if !embedded { Button("完成") { close() }.font(.system(size: 16, weight: .bold)).frame(minWidth: 70, minHeight: 46).accessibilityIdentifier("tabs.done") }
        }.padding(.horizontal, 16).padding(.top, 9).padding(.bottom, 7).background(Slant.paper)
            .overlay(alignment: .top) { Rectangle().fill(Slant.edge).frame(height: 4) }
    }
    private func bottomButton(_ title: String, _ symbol: String, _ fill: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).font(.system(size: 15, weight: .bold)).lineLimit(1).foregroundStyle(Color.white)
                .frame(maxWidth: .infinity).frame(height: 46).background { SlantBox(fill: fill, stroke: fill == Slant.block ? Slant.edge : nil, width: 1) }
        }
    }
}

/// Closed cards are flung off to the right.
private struct SlantToss: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View { content.offset(x: on ? 460 : 0, y: on ? -18 : 0).rotationEffect(.degrees(on ? 6 : 0)).opacity(on ? 0.2 : 1) }
}

struct SlantTabCard: View {
    @ObservedObject var tab: BrowserTab
    @ObservedObject var session: BrowserSession
    @EnvironmentObject var model: AppModel
    var select: () -> Void
    var remove: () -> Void
    private var on: Bool { tab.id == session.selectedID }
    var body: some View {
        HStack(spacing: 0) {
            Button(action: select) {
                HStack(spacing: 10) {
                    if let icon = session.favicons[tab.id] { Image(uiImage: icon).resizable().frame(width: 20, height: 20) }
                    else { Image(systemName: tab.isHome ? "house" : (tab.isPrivate ? "eyeglasses" : "globe")).font(.system(size: 16, weight: .semibold)).frame(width: 20) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tab.pageTitle).font(.system(size: 16, weight: .bold)).lineLimit(1)
                        Text(tab.isHome ? "首页" : SlantText.host(tab.address)).font(.system(size: 13)).foregroundStyle(on ? Slant.onBlockSoft : Slant.soft).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if tab.isSuspended { Image(systemName: "moon.zzz").font(.system(size: 13)).accessibilityLabel("已休眠，打开时恢复") }
                    Text(notes).font(.system(size: 12)).foregroundStyle(on ? Slant.onBlockSoft : Slant.soft).lineLimit(1)
                }.padding(.leading, 22).frame(maxWidth: .infinity, minHeight: 62)
            }.accessibilityAddTraits(on ? .isSelected : [])
            Button(action: remove) { Image(systemName: "xmark").font(.system(size: 14, weight: .black)).frame(width: 48, height: 62) }
                .accessibilityLabel("关闭 " + tab.pageTitle).accessibilityIdentifier(on ? "tabs.close.current" : "tabs.close")
        }
        .foregroundStyle(on ? Slant.onBlock : Slant.ink)
        .background { SlantBox(fill: on ? Slant.block : Slant.card, stroke: Slant.edge, shadow: on ? Slant.red : nil) }
        .padding(.top, 10).padding(.trailing, 8).padding(.bottom, on ? 6 : 0)
        .contextMenu {
            Button("关闭") { remove() }
            Button("关闭其他") { session.closeOthers(keeping: tab) }
            Button("复制链接") { UIPasteboard.general.string = tab.address }
            if !tab.isPrivate {
                Menu("移到标签组") {
                    Button("未分组") { session.move(tab, to: nil); session.objectWillChange.send() }
                    ForEach(model.profile.tabGroups) { group in Button(group.name) { session.move(tab, to: group.id); session.objectWillChange.send() } }
                }
            }
        }
    }
    /// What is switched off for this site, so a card explains itself without opening it.
    private var notes: String {
        guard !tab.isHome else { return "" }
        var parts: [String] = []
        if let url = URL(string: tab.address), tab.userscriptsAllowed {
            let count = model.profile.scripts.filter { $0.enabled && $0.matchesURL(url) }.count
            if count > 0 { parts.append("脚本 \(count)") }
        } else { parts.append("脚本关") }
        if !tab.isPrivate && !tab.extensionsAllowed { parts.append("扩展关") }
        if !tab.blockingAllowed { parts.append("拦截关") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Scripts, extensions and blocking

extension AddonsView {
    var slantList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("只对身份「\(model.profile.name)」生效").font(.system(size: 14)).foregroundStyle(Slant.soft)
                    Spacer()
                    addMenu
                }.padding(.top, 12).padding(.bottom, 12)
                scriptsSection.padding(.bottom, 22)
                extensionsSection.padding(.bottom, 22)
                blockingSection.padding(.bottom, 22)
                SlantHeading(title: "添加")
                option("从文件导入", "扩展 ZIP / CRX / 文件夹，或 .user.js", "square.and.arrow.down") { importFile = true }.accessibilityIdentifier("addons.import")
                option("从网址导入用户脚本", "先看源码和权限，再决定安装", "link") { enterURL = true }
                option("从 Chrome / Edge 商店安装", "粘贴商店链接或扩展 ID", "bag") { storePrompt = true }
                option("新建用户脚本", "从模板开始写", "square.and.pencil") { later { model.scriptDraft = ScriptDraft(source: ScriptEditor.template) } }
                option("安装功能自检示例", "只匹配 example.com 和本机测试站点", "checkmark.seal") { confirmDemo = true }.accessibilityIdentifier("addons.demo")
                Text("安装、启停或删除后，请刷新已打开的网页。扩展能否运行取决于 iOS 的 WebKit 扩展 API，不保证桌面 Chrome 的全部扩展可用。")
                    .font(.footnote).foregroundStyle(Slant.soft).padding(.top, 14)
            }.padding(.horizontal, 20).padding(.bottom, 30).frame(maxWidth: 760).frame(maxWidth: .infinity)
        }
        .buttonStyle(SlantPress()).foregroundStyle(Slant.ink)
        .pageTitle("扩展与脚本")
    }
    private var addMenu: some View {
        Menu {
            Button("从文件导入", systemImage: "square.and.arrow.down") { importFile = true }
            Button("从网址导入用户脚本", systemImage: "link") { enterURL = true }
            Button("从 Chrome / Edge 商店安装", systemImage: "bag") { storePrompt = true }
            Button("新建用户脚本", systemImage: "square.and.pencil") { later { model.scriptDraft = ScriptDraft(source: ScriptEditor.template) } }
        } label: {
            Label("添加", systemImage: "plus").font(.system(size: 15, weight: .bold)).foregroundStyle(Slant.onBlock)
                .padding(.horizontal, 20).frame(height: 44).background { SlantBox(fill: Slant.block, stroke: Slant.edge, width: 1) }
        }
    }
    private func count(_ on: Int, _ total: Int) -> some View { Text("\(on) / \(total) 已启用") }

    @ViewBuilder private var scriptsSection: some View {
        let scripts = model.profile.scripts
        VStack(alignment: .leading, spacing: 0) {
            SlantHeading(title: "脚本") { count(scripts.filter(\.enabled).count, scripts.count) }
            if scripts.isEmpty { empty("还没有脚本。导入 .user.js，或自己写一个。") }
            ForEach(scripts) { script in
                HStack(spacing: 10) {
                    Button { later { model.scriptDraft = ScriptDraft(source: script.source, existingID: script.id) } } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(script.name).font(.system(size: 16, weight: .bold)).lineLimit(1)
                            Text((script.matches + script.includes).joined(separator: "，")).font(.system(size: 13)).foregroundStyle(Slant.soft).lineLimit(1)
                        }.frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                    }
                    Toggle("启用 " + script.name, isOn: Binding(get: { script.enabled }, set: { setScript(script, enabled: $0) })).toggleStyle(SlantToggleStyle(showsLabel: false))
                }.modifier(SlantRule()).contextMenu { scriptMenu(script) }
            }
        }
    }
    @ViewBuilder private var extensionsSection: some View {
        let records = model.profile.extensions
        VStack(alignment: .leading, spacing: 0) {
            SlantHeading(title: "扩展", red: true) { count(records.filter(\.enabled).count, records.count) }
            if records.isEmpty { empty("还没有扩展。从文件或商店添加。") }
            ForEach(records) { record in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        NavigationLink { ExtensionDetails(recordID: record.id, session: session, onClose: { later {} }) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(record.name).font(.system(size: 16, weight: .bold)).lineLimit(1)
                                Text("版本 \(record.version) · 详情与权限").font(.system(size: 13)).foregroundStyle(Slant.soft).lineLimit(1)
                            }.frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                        }
                        Button { later { session.performExtension(record.id) } } label: {
                            Text("打开").font(.system(size: 14, weight: .bold)).padding(.horizontal, 16).frame(height: 36).background { SlantBox(fill: Slant.gray) }.frame(minHeight: 44)
                        }.disabled(!record.enabled || session.contexts[record.id] == nil)
                            .accessibilityLabel("打开 " + record.name).accessibilityIdentifier("extension.run.\(record.name)")
                        Toggle("启用 " + record.name, isOn: Binding(get: { record.enabled }, set: { enabled in
                            toggling.insert(record.id)
                            Task { await session.toggleExtension(record, enabled: enabled); toggling.remove(record.id) }
                        })).toggleStyle(SlantToggleStyle(showsLabel: false)).disabled(toggling.contains(record.id))
                    }
                    if let error = session.extensionErrors[record.id] { Text(error).font(.footnote).foregroundStyle(Slant.red).textSelection(.enabled).padding(.bottom, 8) }
                }.modifier(SlantRule())
            }
        }
    }
    @ViewBuilder private var blockingSection: some View {
        let settings = model.profile.settings
        let on = [settings.contentBlocking, settings.builtInRules].filter { $0 }.count + settings.subscriptions.filter(\.enabled).count
        VStack(alignment: .leading, spacing: 0) {
            SlantHeading(title: "拦截") { count(on, 2 + settings.subscriptions.count) }
            blockRow("内容拦截", "总开关", settings.contentBlocking) { $0.contentBlocking = $1 }
            blockRow("内置规则", "常见广告与跟踪", settings.builtInRules) { $0.builtInRules = $1 }
            ForEach(settings.subscriptions) { item in
                blockRow(item.name, item.url, item.enabled) { settings, value in
                    if let index = settings.subscriptions.firstIndex(where: { $0.id == item.id }) { settings.subscriptions[index].enabled = value }
                }
            }
            NavigationLink { ContentBlockingView() } label: {
                HStack { Text("自己的规则与订阅").font(.system(size: 16, weight: .bold)); Spacer(); Text("\(settings.customRules.count) 条").font(.system(size: 13)).foregroundStyle(Slant.soft); Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)) }
                    .frame(minHeight: 54).contentShape(Rectangle())
            }.modifier(SlantRule())
        }
    }
    private func blockRow(_ title: String, _ detail: String, _ on: Bool, change: @escaping (inout BrowserSettings, Bool) -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 16, weight: .bold)).lineLimit(1)
                Text(detail).font(.system(size: 13)).foregroundStyle(Slant.soft).lineLimit(1)
            }.frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            Toggle("启用 " + title, isOn: Binding(get: { on }, set: { value in
                model.updateProfile(session.profileID) { change(&$0.settings, value) }
                Task { await BlockListCoordinator.rebuild(session, announce: true) }
            })).toggleStyle(SlantToggleStyle(showsLabel: false))
        }.modifier(SlantRule())
    }
    private func empty(_ text: String) -> some View { Text(text).font(.subheadline).foregroundStyle(Slant.soft).padding(.vertical, 16) }
    private func option(_ title: String, _ detail: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.system(size: 18, weight: .semibold)).frame(width: 26)
                VStack(alignment: .leading, spacing: 2) { Text(title).font(.system(size: 16, weight: .bold)); Text(detail).font(.system(size: 13)).foregroundStyle(Slant.soft) }
                Spacer(minLength: 0)
            }.frame(minHeight: 56)
        }.modifier(SlantRule())
    }
}

struct SlantRule: ViewModifier {
    func body(content: Content) -> some View { content.overlay(alignment: .bottom) { Rectangle().fill(Slant.gray).frame(height: 2) } }
}
