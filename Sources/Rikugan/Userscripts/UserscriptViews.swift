import SwiftUI

/// Settings → Userscripts (spec §10).
struct UserscriptManagerView: View {
    @EnvironmentObject private var store: UserScriptStore
    @EnvironmentObject private var installer: UserscriptInstallCoordinator
    @Binding var importKind: BrowserView.ImportKind?
    @State private var showURLPrompt = false
    @State private var urlText = ""
    @State private var editorTarget: EditorTarget?
    @State private var checking = false
    @Environment(\.dismiss) private var dismiss

    struct EditorTarget: Identifiable { let id = UUID(); let script: InstalledUserScript?; let source: String }

    static let template = """
    // ==UserScript==
    // @name         新脚本
    // @namespace    https://rikugan.local/
    // @version      1.0
    // @description  描述
    // @match        https://*/*
    // @grant        none
    // @run-at       document-end
    // ==/UserScript==

    (function () {
        'use strict';

    })();
    """

    // MARK: Finding and filtering

    enum Filter: String, CaseIterable, Identifiable {
        case all = "全部", enabled = "已启用", disabled = "已停用"
        var id: String { rawValue }
    }
    enum Sort: String, CaseIterable, Identifiable {
        case order = "注入顺序", name = "名称", updated = "最近更新", installed = "最近安装"
        var id: String { rawValue }
    }

    @ObservedObject private var sync = ScriptSyncService.shared
    @State private var query = ""
    @State private var filter = Filter.all
    @State private var sort = Sort.order
    @State private var selection = Set<UUID>()
    @State private var editMode = EditMode.inactive
    @State private var confirmDelete = false

    private var selecting: Bool { editMode.isEditing }

    private func count(_ filter: Filter) -> Int {
        switch filter {
        case .all: return store.scripts.count
        case .enabled: return store.scripts.filter(\.enabled).count
        case .disabled: return store.scripts.filter { !$0.enabled }.count
        }
    }

    private var visible: [InstalledUserScript] {
        let terms = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        var list = store.scripts.filter { script in
            switch filter {
            case .all: break
            case .enabled: if !script.enabled { return false }
            case .disabled: if script.enabled { return false }
            }
            guard !terms.isEmpty else { return true }
            let meta = script.metadata
            let haystack = ([meta.name, meta.namespace, meta.description, meta.author] + meta.matches + meta.includes)
                .joined(separator: "\n").lowercased()
            return terms.allSatisfy { haystack.contains($0) }
        }
        switch sort {
        case .order: break
        case .name: list.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .updated: list.sort { $0.updatedAt > $1.updatedAt }
        case .installed: list.sort { $0.installedAt > $1.installedAt }
        }
        return list
    }

    /// Dragging only makes sense on the full list in injection order.
    private var canReorder: Bool { sort == .order && filter == .all && query.isEmpty }
    private func move(_ source: IndexSet, _ destination: Int) { store.move(from: source, to: destination) }

    private var headerText: String {
        if selecting { return selection.isEmpty ? "选择脚本" : "已选择 \(selection.count) 个" }
        let count = query.isEmpty && filter == .all ? "\(store.scripts.count) 个脚本" : "\(visible.count) 个"
        let config = sync.config()
        if config.enabled, let last = sync.state().lastSyncAt {
            return count + " · " + last.formatted(.relative(presentation: .named)) + "已同步"
        }
        return count
    }

    var body: some View {
        let visible = self.visible
        List(selection: $selection) {
            if store.scripts.isEmpty {
                ContentUnavailableView {
                    Label("还没有用户脚本", systemImage: "curlybraces")
                } description: {
                    Text("打开任何 .user.js 链接即可安装，也可以用右上角的 + 新建或导入。")
                }
                .listRowBackground(Color.clear)
            } else {
                Section {
                    Picker("筛选", selection: $filter) {
                        ForEach(Filter.allCases) { Text("\($0.rawValue) \(count($0))").tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .selectionDisabled()
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }

                Section {
                    if visible.isEmpty {
                        Group {
                            if query.isEmpty {
                                ContentUnavailableView("没有\(filter.rawValue)的脚本", systemImage: "curlybraces")
                            } else {
                                ContentUnavailableView.search(text: query)
                            }
                        }
                        .listRowBackground(Color.clear)
                    }
                    ForEach(visible) { script in
                        UserscriptRow(script: script, selecting: selecting) {
                            UserscriptDetailView(scriptID: script.id, editorTarget: $editorTarget)
                        }
                        .tag(script.id)
                        .swipeActions(edge: .leading) {
                            Button(script.enabled ? "停用" : "启用") { store.setEnabled(script.id, !script.enabled) }
                                .tint(script.enabled ? .gray : .green)
                        }
                        .swipeActions {
                            Button("删除", role: .destructive) { store.delete(script.id) }
                            Button("编辑") { editorTarget = EditorTarget(script: script, source: script.source) }.tint(.blue)
                        }
                        .contextMenu {
                            Button { store.setEnabled(script.id, !script.enabled) } label: {
                                Label(script.enabled ? "停用" : "启用", icon: script.enabled ? "pause.circle" : "play.circle")
                            }
                            Button { editorTarget = EditorTarget(script: script, source: script.source) } label: { Label("编辑代码", icon: "pencil") }
                            Button(role: .destructive) { store.delete(script.id) } label: { Label("删除", icon: "trash") }
                        }
                    }
                    .onMove(perform: canReorder ? move : nil)
                } header: {
                    HStack {
                        Text(headerText)
                        Spacer()
                        Menu {
                            Picker("排序", selection: $sort) {
                                ForEach(Sort.allCases) { Text($0.rawValue).tag($0) }
                            }
                        } label: {
                            HStack(spacing: 3) {
                                Text(sort.rawValue)
                                Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                            }
                        }
                    }
                    .textCase(nil)
                } footer: {
                    if selecting && !canReorder && !visible.isEmpty {
                        Text("按注入顺序显示全部脚本时可以拖动排序。")
                    }
                }
            }

            if !selecting {
                Section {
                    NavigationLink { ScriptSyncSettingsView() } label: { Label("脚本同步", icon: "arrow.triangle.2.circlepath") }
                    Button {
                        checking = true
                        Task {
                            let result = await UserscriptUpdater.checkAll(store)
                            checking = false
                            ToastCenter.shared.show("已更新 \(result.updated) 个脚本" + (result.failed > 0 ? "，\(result.failed) 个检查失败" : ""), symbol: "arrow.triangle.2.circlepath")
                        }
                    } label: {
                        HStack {
                            Label("检查全部更新", icon: "arrow.down.circle")
                            Spacer()
                            if checking { ProgressView() }
                        }
                    }
                    .disabled(checking || store.scripts.isEmpty)
                    NavigationLink { CompatibilityView() } label: { Label("GM API 兼容性", icon: "checklist") }
                }
            }
        }
        .listStyle(.insetGrouped)
        .environment(\.editMode, $editMode)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索名称、描述或网站")
        .navigationTitle("用户脚本")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if !store.scripts.isEmpty {
                    Button(selecting ? "完成" : "选择") {
                        withAnimation {
                            editMode = selecting ? .inactive : .active
                            selection = []
                        }
                    }
                    .fontWeight(selecting ? .semibold : .regular)
                }
                if !selecting { addMenu }
            }
            if selecting {
                ToolbarItemGroup(placement: .bottomBar) { batchBar(visible) }
            }
        }
        .toolbar(selecting ? .visible : .hidden, for: .bottomBar)
        .onChange(of: store.scripts.map(\.id)) { selection.formIntersection(Set(store.scripts.map(\.id))) }
        .confirmationDialog("删除 \(selection.count) 个脚本？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                store.delete(selection)
                selection = []
            }
        } message: {
            Text("脚本及其保存的数据会从本机移除。开启了同步删除时，云端也会删除。")
        }
        .alert("从网址安装", isPresented: $showURLPrompt) {
            TextField("https://…/script.user.js", text: $urlText).textInputAutocapitalization(.never).keyboardType(.URL)
            Button("取消", role: .cancel) {}
            Button("获取") { if let url = URL(string: urlText) { installer.beginInstall(from: url, tab: nil) }; urlText = "" }
        }
        .sheet(item: $editorTarget) { target in ScriptEditorSheet(target: target).environmentObject(store) }
    }

    private var addMenu: some View {
        Menu {
            Button { editorTarget = EditorTarget(script: nil, source: Self.template) } label: { Label("新建脚本", icon: "square.and.pencil") }
            Button {
                if let text = UIPasteboard.general.string { installer.present(source: text, sourceURL: nil) }
            } label: { Label("从剪贴板粘贴", icon: "doc.on.clipboard") }
            Button { showURLPrompt = true } label: { Label("从网址安装…", icon: "link") }
            Button { importKind = .userscript } label: { Label("从“文件”导入…", icon: "folder") }
        } label: {
            Image(systemName: "plus")
        }
        .accessibilityLabel("添加脚本")
    }

    @ViewBuilder private func batchBar(_ visible: [InstalledUserScript]) -> some View {
        let visibleIDs = Set(visible.map(\.id))
        let allSelected = !visibleIDs.isEmpty && visibleIDs.isSubset(of: selection)
        Button(allSelected ? "取消全选" : "全选") {
            if allSelected { selection.subtract(visibleIDs) } else { selection.formUnion(visibleIDs) }
        }
        Spacer()
        Button("启用") { store.setEnabled(selection, true) }.disabled(selection.isEmpty)
        Spacer().frame(width: 28)
        Button("停用") { store.setEnabled(selection, false) }.disabled(selection.isEmpty)
        Spacer()
        Menu {
            Button { sync.setLocalOnly(selection, true) } label: { Label("不参与同步", icon: "icloud.slash") }
            Button { sync.setLocalOnly(selection, false) } label: { Label("参与同步", icon: "icloud") }
            Divider()
            Button(role: .destructive) { confirmDelete = true } label: { Label("删除 \(selection.count) 个", icon: "trash") }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .disabled(selection.isEmpty)
    }
}

/// One script in the list: icon (or its first letter), name, what it does, and its switch.
/// Opens the detail page without a disclosure chevron, so the switch has the row's right edge.
struct UserscriptRow<Destination: View>: View {
    let script: InstalledUserScript
    var selecting = false
    @ViewBuilder let destination: () -> Destination
    @EnvironmentObject private var store: UserScriptStore

    var body: some View {
        ZStack {
            if !selecting {
                NavigationLink { destination() } label: { EmptyView() }.opacity(0)
            }
            HStack(spacing: 12) {
                ScriptMonogram(script: script)
                    .opacity(script.enabled ? 1 : 0.55)
                VStack(alignment: .leading, spacing: 2) {
                    Text(script.name)
                        .foregroundStyle(script.enabled ? .primary : .secondary)
                        .lineLimit(1)
                    Text(summary)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if !selecting {
                    Toggle("启用", isOn: Binding(get: { script.enabled }, set: { store.setEnabled(script.id, $0) }))
                        .labelsHidden()
                        .tint(.green)
                }
            }
        }
        .padding(.vertical, 3)
    }

    private var summary: String {
        let description = script.metadata.description.trimmingCharacters(in: .whitespacesAndNewlines)
        if !description.isEmpty { return description }
        let all = script.metadata.matches + script.metadata.includes
        if all.isEmpty { return "不匹配任何网站" }
        return all.prefix(2).joined(separator: ", ") + (all.count > 2 ? " 等 \(all.count) 条" : "")
    }
}

/// The script's @icon, or its first character on a neutral tile.
struct ScriptMonogram: View {
    let script: InstalledUserScript
    var size: CGFloat = 30

    var body: some View {
        Group {
            if let icon = script.metadata.icon, let url = URL(string: icon) {
                AsyncImage(url: url) { image in image.resizable().scaledToFit() } placeholder: { letter }
            } else {
                letter
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.23, style: .continuous))
    }

    private var letter: some View {
        Text(script.name.first.map { String($0).uppercased() } ?? "?")
            .font(.system(size: size * 0.47, weight: .semibold))
            .foregroundStyle(.secondary)
            .frame(width: size, height: size)
            .background(Color(.tertiarySystemFill))
    }
}

struct ScriptIcon: View {
    let url: String?
    var size: CGFloat = 32
    var body: some View {
        AsyncImage(url: url.flatMap(URL.init(string:))) { image in
            image.resizable().scaledToFit()
        } placeholder: {
            Image(icon: "curlybraces.square.fill").resizable().scaledToFit().foregroundStyle(.orange)
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
    }
}

struct UserscriptDetailView: View {
    let scriptID: UUID
    @ObservedObject private var sync = ScriptSyncService.shared
    @Binding var editorTarget: UserscriptManagerView.EditorTarget?
    @EnvironmentObject private var store: UserScriptStore
    @State private var status: String?
    @State private var busy = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let script = store.script(scriptID) {
            Form {
                Section {
                    ItemHeader(title: script.name, subtitle: script.metadata.description) {
                        ScriptIcon(url: script.metadata.icon, size: 44)
                    }
                    Toggle("启用", isOn: Binding(get: { script.enabled }, set: { store.setEnabled(script.id, $0) }))
                    Toggle("参与脚本同步", isOn: Binding(get: { !sync.isLocalOnly(script.id) }, set: { sync.setLocalOnly(script.id, !$0) }))
                }
                Section {
                    LabeledContent("版本", value: script.metadata.version)
                    if !script.metadata.author.isEmpty { LabeledContent("作者", value: script.metadata.author) }
                    LabeledContent("运行时机", value: script.metadata.runAt.rawValue)
                    LabeledContent("运行环境", value: script.usesPageWorld ? "页面环境" : "隔离环境")
                    LabeledContent("上次更新", value: script.updatedAt.formatted(date: .abbreviated, time: .shortened))
                    if let checked = script.lastUpdateCheck { LabeledContent("上次检查", value: checked.formatted(date: .abbreviated, time: .shortened)) }
                } footer: {
                    if !script.metadata.unavailableInPageWorld.isEmpty {
                        Text("此脚本以 @inject-into page 运行在页面环境，出于安全以下 API 不可用：" + script.metadata.unavailableInPageWorld.joined(separator: "、"))
                    } else {
                        Text(script.usesPageWorld ? "页面环境：unsafeWindow 就是网页窗口，没有特权 GM API。" : "隔离环境：可使用特权 GM API；unsafeWindow 看不到网页的 JS 全局变量。")
                    }
                }
                Section("来源") {
                    let links: [(String, String)] = [
                        ("安装来源", script.sourceURL ?? ""),
                        ("主页", script.metadata.homepage ?? ""),
                        ("更新地址", script.metadata.updateURL ?? ""),
                        ("下载地址", script.metadata.downloadURL ?? ""),
                    ].filter { !$0.1.isEmpty }
                    if links.isEmpty { Text("未记录（从文件、剪贴板或编辑器导入）").foregroundStyle(.secondary) }
                    ForEach(links, id: \.0) { title, link in LinkRow(title: title, value: link) { openInNewTab($0) } }
                }
                Section("匹配网站") {
                    ForEach(script.metadata.matches, id: \.self) { PatternRow(kind: "match", value: $0) }
                    ForEach(script.metadata.includes, id: \.self) { PatternRow(kind: "include", value: $0) }
                    ForEach(script.metadata.excludes + script.metadata.excludeMatches, id: \.self) { PatternRow(kind: "exclude", value: $0) }
                    if (script.metadata.matches + script.metadata.includes).isEmpty { Text("不匹配任何网站").foregroundStyle(.secondary) }
                }
                Section("权限") {
                    if script.metadata.grants.isEmpty || script.metadata.grantsNone { Text("无（@grant none）").foregroundStyle(.secondary) }
                    ForEach(script.metadata.grants.filter { $0 != "none" }, id: \.self) { grant in
                        LabeledContent {
                            if !GMCompatibility.supportedGrants.contains(grant) { Text("不支持").foregroundStyle(.red) }
                        } label: { Text(grant).font(.body.monospaced()) }
                    }
                    ForEach(script.metadata.connects, id: \.self) { PatternRow(kind: "connect", value: $0) }
                    if !script.metadata.requires.isEmpty { LabeledContent("@require 依赖", value: "\(script.metadata.requires.count) 个") }
                    if !script.metadata.resources.isEmpty { LabeledContent("@resource 资源", value: "\(script.metadata.resources.count) 个") }
                }
                Section {
                    Button("编辑脚本") { editorTarget = .init(script: script, source: script.source) }
                    Button {
                        busy = true
                        Task {
                            let outcome = await UserscriptUpdater.check(script, in: store)
                            busy = false
                            switch outcome {
                            case .upToDate: status = "已是最新版本"
                            case .updated(let version): status = "已更新到 \(version)"
                            case .noUpdateURL: status = "脚本没有 @updateURL / @downloadURL"
                            case .failed(let message): status = "检查失败：\(message)"
                            }
                        }
                    } label: { HStack { Text("检查更新"); Spacer(); if busy { ProgressView() } } }
                    .disabled(busy)
                    Button("重新安装") {
                        Task {
                            let outcome = await UserscriptUpdater.check(script, in: store, force: true)
                            if case .failed(let m) = outcome { status = "重新安装失败：\(m)" } else if case .noUpdateURL = outcome { status = "脚本没有下载地址" } else { status = "已重新安装" }
                        }
                    }
                    Button("导出 .user.js") { export(script) }
                } footer: {
                    if let status { Text(status) }
                }
                Section {
                    Button("清除脚本存储（\(store.values(for: script.id).count) 项）", role: .destructive) {
                        store.replaceValues([:], for: script.id); status = "已清除脚本存储"
                    }
                    Button("删除脚本", role: .destructive) { store.delete(script.id); dismiss() }
                }
            }
            .navigationTitle(script.name)
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func export(_ script: InstalledUserScript) {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(AppPaths.sanitize(script.name) + ".user.js")
        try? script.source.write(to: file, atomically: true, encoding: .utf8)
        Presenter.share([file])
    }
}

/// Script editor with line numbers, find, save and metadata diagnostics.
struct ScriptEditorSheet: View {
    let target: UserscriptManagerView.EditorTarget
    @EnvironmentObject private var store: UserScriptStore
    @Environment(\.dismiss) private var dismiss
    @State private var source = ""
    @State private var error: String?
    @State private var saving = false

    private var diagnostics: MetadataParser.Result { MetadataParser.parse(source) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !diagnostics.issues.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(diagnostics.issues) { issue in
                                Label("第 \(issue.line) 行：\(issue.message)", icon: issue.severity == .error ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                                    .font(.caption)
                                    .foregroundStyle(issue.severity == .error ? .red : .orange)
                                    .padding(.horizontal, 8).padding(.vertical, 5)
                                    .background(Color(.secondarySystemBackground), in: Capsule())
                            }
                        }
                        .padding(8)
                    }
                    Divider()
                }
                CodeEditorView(text: $source, highlightLines: Set(diagnostics.issues.filter { $0.severity == .error }.map(\.line)))
                    .ignoresSafeArea(.keyboard, edges: .bottom)
            }
            .navigationTitle(target.script?.name ?? "新脚本")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if saving { ProgressView() } else { Button("保存") { save() }.disabled(diagnostics.hasErrors) }
                }
            }
            .alert("无法保存", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("好") {} } message: { Text(error ?? "") }
        }
        .onAppear { source = target.source }
        .interactiveDismissDisabled(source != target.source)
    }

    /// Downloads @require / @resource first; the new source is saved together with them, or not
    /// at all (the editor stays open with the error).
    private func save() {
        let text = source
        saving = true
        Task {
            defer { saving = false }
            do {
                let meta = MetadataParser.parse(text).metadata
                let deps = try await UserscriptDependencies.fetch(for: meta)
                if let script = target.script {
                    try store.updateSource(script.id, source: text, dependencies: deps)
                } else {
                    try store.install(source: text, sourceURL: nil, requires: deps.requires, resources: deps.resources)
                }
                dismiss()
            } catch {
                self.error = "脚本未保存：\(error.localizedDescription)"
            }
        }
    }
}

/// Install confirmation page shown when opening a `.user.js` (spec §6.1).
struct UserscriptInstallSheet: View {
    @EnvironmentObject private var installer: UserscriptInstallCoordinator

    /// What confirming does to the script it replaces; its data is kept in every case.
    static func replaceNote(new meta: UserScriptMetadata, existing: InstalledUserScript) -> String {
        let renamed = existing.metadata.name != meta.name ? "（原名「\(existing.metadata.name)」）" : ""
        let action: String
        switch MetadataParser.compareVersions(meta.version, existing.metadata.version) {
        case .orderedDescending: action = "将更新已安装的脚本\(renamed)：v\(existing.metadata.version) → v\(meta.version)"
        case .orderedAscending: action = "将把已安装的脚本\(renamed)降级：v\(existing.metadata.version) → v\(meta.version)"
        case .orderedSame: action = "将以 v\(meta.version) 覆盖已安装的同版本脚本\(renamed)"
        }
        return action + "。已保存的数据、启用状态和排序会保留。"
    }
    @State private var installing = false
    @State private var error: String?
    @State private var showSource = false

    var body: some View {
        NavigationStack {
            if let pending = installer.pending {
                let meta = pending.result.metadata
                Form {
                    Section {
                        ItemHeader(title: meta.name.isEmpty ? "未命名脚本" : meta.name,
                                   subtitle: "版本 \(meta.version)" + (meta.author.isEmpty ? "" : " · \(meta.author)")) {
                            ScriptIcon(url: meta.icon, size: 44)
                        }
                        if !meta.description.isEmpty { Text(meta.description).foregroundStyle(.secondary) }
                        if let url = pending.sourceURL { LinkRow(title: "来源", value: url.absoluteString) }
                    } footer: {
                        if let existing = pending.existing {
                            Text(Self.replaceNote(new: meta, existing: existing))
                        }
                    }
                    if !pending.result.issues.isEmpty {
                        Section("检查结果") {
                            ForEach(pending.result.issues) { issue in
                                Text("第 \(issue.line) 行：\(issue.message)").foregroundStyle(issue.severity == .error ? .red : .orange)
                            }
                        }
                    }
                    Section("将在以下网站运行") {
                        ForEach(meta.matches, id: \.self) { PatternRow(kind: "match", value: $0) }
                        ForEach(meta.includes, id: \.self) { PatternRow(kind: "include", value: $0) }
                        if meta.matches.isEmpty && meta.includes.isEmpty { Text("无").foregroundStyle(.secondary) }
                    }
                    Section("请求的权限") {
                        if meta.grantsNone { Text("无（@grant none）").foregroundStyle(.secondary) }
                        ForEach(meta.grants.filter { $0 != "none" }, id: \.self) { Text($0).font(.body.monospaced()) }
                        ForEach(meta.connects, id: \.self) { PatternRow(kind: "connect", value: $0) }
                        if !meta.requires.isEmpty { LabeledContent("外部依赖（@require）", value: "\(meta.requires.count) 个") }
                    }
                    Section {
                        Button { showSource = true } label: { Text("查看源代码") }
                    }
                    if let error { Section { Text(error).foregroundStyle(.red) } }
                }
                .navigationTitle("安装用户脚本")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { installer.pending = nil } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(installing ? "安装中…" : (pending.existing == nil ? "安装" : "更新")) {
                            installing = true
                            Task {
                                do { try await installer.confirm() } catch { self.error = error.localizedDescription }
                                installing = false
                            }
                        }
                        .disabled(pending.result.hasErrors || installing)
                        .accessibilityIdentifier("installUserscript")
                    }
                }
                .sheet(isPresented: $showSource) {
                    NavigationStack {
                        ScrollView { Text(pending.source).font(.footnote.monospaced()).textSelection(.enabled).padding().frame(maxWidth: .infinity, alignment: .leading) }
                            .navigationTitle("源代码").navigationBarTitleDisplayMode(.inline)
                            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showSource = false } } }
                    }
                }
            }
        }
    }
}


extension UserscriptDetailView {
    /// Opens a link in a new tab of the focused window and closes the settings sheet.
    @MainActor func openInNewTab(_ url: URL) {
        guard let manager = TabRegistry.shared.focusedWindow ?? TabRegistry.shared.allWindows.first else { return }
        manager.newTab(url: url)
        NotificationCenter.default.post(name: .rikuganCloseSheet, object: manager)
    }
}


/// "@match https://example.com/*" as a quiet two-part row.
struct PatternRow: View {
    let kind: String
    let value: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("@" + kind).font(.footnote).foregroundStyle(.secondary).frame(width: 64, alignment: .leading)
            Text(value).font(.callout.monospaced()).foregroundStyle(kind == "exclude" ? .secondary : .primary).textSelection(.enabled)
        }
    }
}
