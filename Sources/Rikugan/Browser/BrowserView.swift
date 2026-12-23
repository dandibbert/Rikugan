import SwiftUI
import WebKit
import UniformTypeIdentifiers

/// Main browser window UI. iPhone: address bar top or bottom + toolbar. iPad: desktop-style tab
/// strip, toolbar with extension buttons and an optional sidebar (spec §4 / §5 / §46).
struct BrowserView: View {
    @EnvironmentObject private var services: AppServices
    @EnvironmentObject private var manager: TabManager
    @EnvironmentObject private var runtime: ExtensionRuntime
    @EnvironmentObject private var scriptInstaller: UserscriptInstallCoordinator
    @EnvironmentObject private var extensionInstaller: ExtensionInstaller
    @EnvironmentObject private var toasts: ToastCenter
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var sheet: BrowserSheet?
    @State private var showTabs = false
    @State private var editing = false
    @State private var showSidebar = false
    @State private var importKind: ImportKind?
    @State private var showQuickActionPicker = false
    @State private var importPreview: ImportPreview?
    @State private var layoutIgnoresKeyboard = false
    // Slanted interface: the panel with the six switches and the "全部功能" page.
    @State private var trayOpen = false
    @State private var everythingOpen = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    struct ImportPreview: Identifiable { let id = UUID(); let archive: RikuganArchive; let source: String }

    enum ImportKind: Identifiable { case extensionPackage, extensionFolder, userscript, font, settings, downloadFolder
        var id: Int { hashValue }
    }

    private var isRegular: Bool { sizeClass == .regular }
    private var bottomAddress: Bool { !isRegular && services.prefs.toolbarPosition == .bottom }

    private var slant: Bool { Theme.slant }
    /// Each interface presents its own tab overview; only the current one may see the request.
    private var classicTabs: Binding<Bool> { Binding(get: { showTabs && !Theme.slant }, set: { showTabs = $0 }) }
    private var slantTabs: Binding<Bool> { Binding(get: { showTabs && Theme.slant }, set: { showTabs = $0 }) }

    private var slantBar: some View {
        SlantBar(editing: $editing, sheet: $sheet, showTabs: $showTabs, trayOpen: $trayOpen, everythingOpen: $everythingOpen,
                 showSidebar: $showSidebar, showCustomize: $showQuickActionPicker, regular: isRegular, onTop: isRegular || !bottomAddress)
    }

    @ViewBuilder private var slantPanel: some View {
        if slant, let tab = manager.activeTab {
            SlantPanel(tab: tab, open: $trayOpen, everythingOpen: $everythingOpen, sheet: $sheet, showTabs: $showTabs, showCustomize: $showQuickActionPicker)
        }
    }

    var body: some View {
        presentations(
            browser
                .slantCover(isPresented: $everythingOpen) { everything }
                .slantCover(isPresented: slantTabs) { SlantTabs { showTabs = false } }
        )
        .environment(\.slant, slant)
        .onChange(of: services.prefs.interfaceStyle) { _, _ in trayOpen = false; everythingOpen = false; showTabs = false }
        .onChange(of: manager.activeTabID) { _, _ in trayOpen = false }
        .animation(.easeInOut(duration: 0.18), value: editing)
    }

    @ViewBuilder private var everything: some View {
        if let tab = manager.activeTab {
            SlantEverything(tab: tab, sheet: $sheet, showTabs: $showTabs, showCustomize: $showQuickActionPicker) { action in
                everythingOpen = false
                // Wait until the sweep has uncovered the page again.
                if let action { DispatchQueue.main.asyncAfter(deadline: .now() + (reduced ? 0.05 : 0.46), execute: action) }
            }
        }
    }

    private var browser: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                if slant {
                    if isRegular || !bottomAddress { slantBar }
                    if isRegular { TabStrip() }
                } else if isRegular {
                    RegularToolbar(editing: $editing, showSidebar: $showSidebar, showTabs: $showTabs, sheet: $sheet, importKind: $importKind)
                    TabStrip()
                    Divider()
                } else if !bottomAddress {
                    AddressBar(editing: $editing, sheet: $sheet).padding(.horizontal, 10).padding(.vertical, 6)
                        .background(.bar)
                }
                HStack(spacing: 0) {
                    if isRegular && showSidebar {
                        SidebarView(sheet: $sheet).frame(width: 300)
                        Divider()
                    }
                    ZStack(alignment: .top) {
                        if let tab = manager.activeTab {
                            // Automated suite runs only: keep web content out of the accessibility
                            // tree so XCUITest snapshots of the native UI stay small and fast.
                            TabContentView(tab: tab).accessibilityHidden(SelfTestRunner.autoRun)
                        } else {
                            Color(.systemBackground)
                        }
                    }
                }
                .overlay { slantPanel }
                if slant {
                    if bottomAddress { slantBar }
                } else if !isRegular {
                    VStack(spacing: 0) {
                        Divider()
                        if bottomAddress {
                            AddressBar(editing: $editing, sheet: $sheet).padding(.horizontal, 10).padding(.top, 6)
                        }
                        CompactToolbar(showTabs: $showTabs, sheet: $sheet, importKind: $importKind, showQuickActionPicker: $showQuickActionPicker)
                    }
                    .background(.bar)
                }
            }
            // A page field's keyboard is WKWebView's business: like Safari, the web view keeps its
            // size and scrolls the field above the keyboard itself, and the bottom bars stay under
            // the keyboard. When SwiftUI also shrank the layout, both adjustments applied and part
            // of the page went blank. Native fields (address bar, find bar, start page search)
            // keep normal avoidance. This follows browser state, not keyboard frames, so it does
            // not flip while the keyboard animates.
            .ignoresSafeArea(layoutIgnoresKeyboard ? .keyboard : [], edges: .bottom)
            .background {
                if let tab = manager.activeTab {
                    KeyboardLayoutProbe(tab: tab, editing: editing, ignoresKeyboard: $layoutIgnoresKeyboard)
                }
            }
            if editing {
                OmniboxOverlay(editing: $editing)
                    .transition(.opacity)
            }
        }
        .background { if slant { Slant.paper.ignoresSafeArea() } }
    }

    /// Toasts, sheets and the notifications that open them (split from `body` for the type checker).
    private func presentations(_ content: some View) -> some View {
        content
        .overlay(alignment: .bottom) { ToastView().padding(.bottom, isRegular ? 24 : 110) }
        .overlay { if let busy = extensionInstaller.busy { BusyOverlay(text: busy) } }
        .overlay { if let url = scriptInstaller.loading { BusyOverlay(text: "正在获取脚本 \(url.lastPathComponent)…") } }
        .sheet(item: $sheet) { item in SheetContent(item: item, importKind: $importKind).environmentObjects(services, manager) }
        .sheet(item: $importPreview) { preview in
            ArchiveImportSheet(archive: preview.archive, source: preview.source).environmentObjects(services, manager)
        }
        .onReceive(NotificationCenter.default.publisher(for: .rikuganImportPreview)) { note in
            guard (note.object as? TabManager) === manager, let box = note.userInfo?["archive"] as? ArchiveBox else { return }
            // With a sheet (Settings) up, the sheet presents the preview itself (SheetContent).
            guard sheet == nil else { return }
            importPreview = ImportPreview(archive: box.archive, source: note.userInfo?["source"] as? String ?? "")
        }
        .fullScreenCover(isPresented: classicTabs) { TabSwitcherView().environmentObjects(services, manager) }
        .sheet(item: $scriptInstaller.pending) { _ in UserscriptInstallSheet().environmentObject(scriptInstaller) }
        .sheet(item: $extensionInstaller.pending) { pending in ExtensionInstallSheet(pending: pending).environmentObject(extensionInstaller) }
        .sheet(item: $runtime.popup) { request in ExtensionPopupSheet(request: request).environmentObject(runtime) }
        .sheet(item: $runtime.permissionRequest) { prompt in PermissionPromptSheet(prompt: prompt) }
        .sheet(isPresented: $showQuickActionPicker) { QuickActionPicker().environmentObject(services) }
        // One picker for the browser and its sheets: FilePicker presents over whatever is on top.
        .onChange(of: importKind) { _, kind in
            guard let kind else { return }
            importKind = nil
            FilePicker.pick(ImportRouter.allowedTypes(kind), folder: kind == .downloadFolder || kind == .extensionFolder) { result in
                ImportRouter.handle(result, kind: kind, manager: manager)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .rikuganOpenSheet)) { note in
            guard (note.object as? TabManager) === manager, let target = note.userInfo?["sheet"] as? BrowserSheet else { return }
            sheet = target
        }
        .onReceive(NotificationCenter.default.publisher(for: .rikuganShowTabs)) { note in
            guard (note.object as? TabManager) === manager else { return }
            showTabs = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .rikuganCloseSheet)) { note in
            guard (note.object as? TabManager) === manager else { return }
            sheet = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: .rikuganShowDownloads)) { _ in
            if TabRegistry.shared.focusedWindow === manager { sheet = .downloads }
        }
        .onReceive(services.$pendingOpen) { items in handlePending(items) }
        .onAppear { if SelfTestRunner.autoRun { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { sheet = .selfTest } } }
    }

    private func handlePending(_ items: [AppServices.PendingOpen]) {
        guard let item = items.first, TabRegistry.shared.focusedWindow === manager || TabRegistry.shared.allWindows.count <= 1 else { return }
        services.pendingOpen.removeFirst()
        switch item.kind {
        case .url(let url):
            if url.scheme == "rikugan", let page = url.host, let target = InternalPages.sheet(for: page) { sheet = target; return }
            manager.newTab(url: url, isPrivate: false)
        case .search(let query):
            let tab = manager.newTab(isPrivate: false)
            tab.loadInput(query)
        case .importFile(let url):
            let ext = url.pathExtension.lowercased()
            if url.lastPathComponent.lowercased().hasSuffix(".user.js") || ext == "js" { scriptInstaller.importFile(url) }
            else if ["zip", "crx"].contains(ext) { extensionInstaller.stage(fileURL: url) }
            else if ["ttf", "otf", "woff", "woff2", "ttc"].contains(ext) {
                if let font = try? services.fonts.importFont(from: url) { toasts.show("已导入字体「\(font.family)」", symbol: "textformat") }
            } else if ext == "json" { ImportExport.importBundle(from: url, into: manager) }
            else { manager.newTab(url: url, isPrivate: false) }
        }
    }
}

/// Handles a file picked for import, whether the picker was shown by the browser or by a sheet.
@MainActor enum ImportRouter {
    static func allowedTypes(_ kind: BrowserView.ImportKind?) -> [UTType] {
        switch kind {
        case .extensionPackage: return [.zip, UTType(filenameExtension: "crx") ?? .data, .data]
        case .extensionFolder: return [.folder]
        case .userscript: return [UTType(filenameExtension: "js") ?? .plainText, .plainText, .sourceCode, .data]
        case .font: return [.font, UTType(filenameExtension: "ttf") ?? .data, UTType(filenameExtension: "otf") ?? .data, UTType(filenameExtension: "ttc") ?? .data, UTType(filenameExtension: "woff2") ?? .data]
        // Archives are JSON; some file providers report them only as generic data.
        case .settings: return [.json, UTType(filenameExtension: "rikugan") ?? .json, .data]
        case .downloadFolder: return [.folder]
        case nil: return [.data]
        }
    }

    static func handle(_ result: Result<[URL], Error>, kind: BrowserView.ImportKind?, manager: TabManager) {
        let services = AppServices.shared
        switch result {
        case .failure(let error):
            if (error as NSError).code == NSUserCancelledError { return }
            if kind == .downloadFolder { DownloadLocation.adopt(result); return }
            ToastCenter.shared.show("无法打开文件：\(error.localizedDescription)", symbol: "exclamationmark.triangle")
            return
        case .success(let urls):
            guard let url = urls.first else { return }
            switch kind {
            case .extensionPackage, .extensionFolder:
                // The permission prompt is presented by the browser window: close any sheet first.
                NotificationCenter.default.post(name: .rikuganCloseSheet, object: manager)
                ExtensionInstaller.shared.stage(fileURL: url)
            case .userscript:
                NotificationCenter.default.post(name: .rikuganCloseSheet, object: manager)
                UserscriptInstallCoordinator.shared.importFile(url)
            case .font:
                do { let list = try services.fonts.importFonts(from: url); ToastCenter.shared.show("已导入字体：" + list.map(\.family).joined(separator: "、"), symbol: "textformat") }
                catch { ToastCenter.shared.show(error.localizedDescription, symbol: "exclamationmark.triangle") }
            case .settings:
                ImportExport.importBundle(from: url, into: manager)
            case .downloadFolder:
                DownloadLocation.adopt(result)
            case nil: break
            }
        }
    }
}

extension View {
    func environmentObjects(_ services: AppServices, _ manager: TabManager) -> some View {
        // Sheets get the theme tint too.
        self.tint(Theme.color)
            .environmentObject(services)
            .environmentObject(manager)
            .environmentObject(services.profile)
            .environmentObject(services.profile.extensions)
            .environmentObject(services.profile.userscripts)
            .environmentObject(services.downloads)
            .environmentObject(services.adBlock)
            .environmentObject(services.fonts)
            .environmentObject(services.autofill)
            .environmentObject(ToastCenter.shared)
            .environmentObject(UserscriptInstallCoordinator.shared)
            .environmentObject(ExtensionInstaller.shared)
    }
}

// MARK: - Tab content

struct TabContentView: View {
    @ObservedObject var tab: BrowserTab
    @EnvironmentObject private var services: AppServices
    @Environment(\.slant) private var slant
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        ZStack(alignment: .top) {
            ZStack {
                if tab.isHome {
                    if slant { SlantHome(tab: tab).zIndex(1).transition(.slantReveal(reduced: reduced)) } else { HomeView(tab: tab) }
                } else {
                    WebViewContainer(webView: tab.ensureWebView()).transition(.identity)
                }
            }
            .animation(slant && !reduced ? Slant.curve(0.24) : nil, value: tab.isHome)
            VStack(spacing: 0) {
                // The slanted address bar carries its own progress line.
                if tab.isLoading && !tab.isHome && !slant {
                    ProgressView(value: max(0.05, tab.progress)).progressViewStyle(.linear).frame(height: 2)
                }
                if let item = tab.storeInstallCandidate {
                    StoreInstallBanner(item: item)
                }
                TranslationBanner(tab: tab)
                Spacer()
            }
            if let error = tab.loadError {
                LoadErrorView(message: error) { tab.reload() }
            }
        }
        .onAppear { tab.activate() }
    }
}

struct LoadErrorView: View {
    let message: String
    let retry: () -> Void
    @Environment(\.slant) private var slant
    var body: some View {
        if slant { SlantError(message: message, retry: retry) } else { classic }
    }
    private var classic: some View {
        VStack(spacing: 14) {
            Image(icon: "wifi.exclamationmark").font(.system(size: 44)).foregroundStyle(.secondary)
            Text("无法打开页面").font(.title3.bold())
            Text(message).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("重新加载", action: retry).buttonStyle(.borderedProminent)
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
    }
}

struct StoreInstallBanner: View {
    let item: WebStoreItem
    @EnvironmentObject private var installer: ExtensionInstaller
    @EnvironmentObject private var runtime: ExtensionRuntime
    var body: some View {
        let installed = runtime.records.contains { $0.id == item.extensionID }
        HStack(alignment: .center, spacing: 12) {
            Image(icon: "puzzlepiece.extension.fill").foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(installed ? "已安装到 Rikugan" : "安装到 Rikugan").font(.subheadline.weight(.semibold))
                Text("商店页面上的“添加 / 获取”按钮在 iPhone 上不可用，请用这里安装").font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
            if installer.busy != nil {
                ProgressView().controlSize(.small)
            } else {
                Button(installed ? "重新安装" : "添加") { installer.stage(store: item) }
                    .buttonStyle(.borderedProminent).controlSize(.small)
                    .accessibilityIdentifier("store-install")
            }
        }
        .pageBanner()
    }
}

extension View {
    /// Shared look for the strips shown between the toolbar and the page.
    func pageBanner() -> some View { modifier(PageBannerModifier()) }
}

private struct PageBannerModifier: ViewModifier {
    @Environment(\.slant) private var slant
    func body(content: Content) -> some View {
        content.font(.subheadline)
            .padding(.horizontal, 14).padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background(slant ? AnyShapeStyle(Slant.paper) : AnyShapeStyle(.regularMaterial))
            .overlay(alignment: .bottom) { if slant { Rectangle().fill(Slant.edge).frame(height: 3) } else { Divider() } }
    }
}

struct TranslationBanner: View {
    @ObservedObject var tab: BrowserTab
    var body: some View {
        switch tab.translation {
        case .idle: EmptyView()
        case .translating(let progress):
            HStack(spacing: 12) {
                ProgressView(value: progress).frame(width: 80)
                Text("正在翻译…")
                Spacer()
                Button("停止") { TranslationCoordinator.stop(tab) }
            }
            .pageBanner()
        case .translated(let showingOriginal):
            HStack(spacing: 12) {
                Image(icon: "character.bubble").foregroundStyle(.tint)
                Text(showingOriginal ? "正在显示原文" : "已翻译为\(TranslationLanguage.name(for: AppServices.shared.prefs.translationTargetLanguage))")
                Spacer()
                Button(showingOriginal ? "显示译文" : "显示原文") { TranslationCoordinator.toggleOriginal(tab) }
                Button { TranslationCoordinator.stop(tab) } label: { Image(icon: "xmark") }
                    .foregroundStyle(.secondary).accessibilityLabel("关闭")
            }
            .pageBanner()
        case .failed(let message):
            HStack(spacing: 12) {
                Image(icon: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(message).lineLimit(2)
                Spacer()
                Button { tab.translation = .idle } label: { Image(icon: "xmark") }
                    .foregroundStyle(.secondary).accessibilityLabel("关闭")
            }
            .pageBanner()
        }
    }
}

struct BusyOverlay: View {
    let text: String
    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text(text).font(.footnote).multilineTextAlignment(.center)
        }
        .padding(24)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }
}

struct ToastView: View {
    @EnvironmentObject private var toasts: ToastCenter
    @Environment(\.slant) private var slant
    var body: some View {
        if let toast = toasts.current {
            HStack(spacing: 10) {
                Image(icon: toast.symbol)
                Text(toast.text).font(.subheadline).lineLimit(3)
                if let title = toast.actionTitle {
                    Button(title) { toast.action?(); toasts.current = nil }.font(.subheadline.bold())
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 11)
            .foregroundStyle(slant ? AnyShapeStyle(Slant.onBlock) : AnyShapeStyle(.primary))
            .padding(.horizontal, slant ? 10 : 0)
            .background {
                if slant { SlantBox(fill: Slant.block, stroke: Slant.edge, shadow: Slant.red, width: 1) }
                else { Capsule().fill(.regularMaterial).shadow(radius: 8, y: 2) }
            }
            .padding(.horizontal, 20)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .id(toast.id)
            .accessibilityIdentifier("toast")
        }
    }
}

// MARK: - Address bar

struct AddressBar: View {
    @EnvironmentObject private var manager: TabManager
    @EnvironmentObject private var runtime: ExtensionRuntime
    @Binding var editing: Bool
    @Binding var sheet: BrowserSheet?

    var body: some View {
        if let tab = manager.activeTab {
            AddressOrFindBar(tab: tab, editing: $editing, sheet: $sheet)
        }
    }
}

/// Decides whether the browser layout ignores the keyboard (see BrowserView): only while web
/// content is showing and no native field of the browser chrome can have the keyboard.
private struct KeyboardLayoutProbe: View {
    @ObservedObject var tab: BrowserTab
    let editing: Bool
    @Binding var ignoresKeyboard: Bool

    private var value: Bool { !editing && !tab.findActive && !tab.isHome }

    var body: some View {
        Color.clear
            .onAppear { ignoresKeyboard = value }
            .onChange(of: value) { _, new in ignoresKeyboard = new }
    }
}

/// The address bar, or the find bar while "find in page" is active.
struct AddressOrFindBar: View {
    @ObservedObject var tab: BrowserTab
    @Binding var editing: Bool
    @Binding var sheet: BrowserSheet?

    var body: some View {
        if tab.findActive {
            FindBarContent(tab: tab)
        } else {
            AddressBarContent(tab: tab, editing: $editing, sheet: $sheet)
        }
    }
}

/// Find in page, styled like the address bar: field, "n / total", previous / next, Done.
struct FindBarContent: View {
    @ObservedObject var tab: BrowserTab
    @State private var query = ""
    @State private var search: Task<Void, Never>?
    @FocusState private var focused: Bool
    @Environment(\.slant) private var slant

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(icon: "magnifyingglass").foregroundStyle(.secondary).font(.subheadline)
                TextField("在页面中查找", text: $query)
                    .focused($focused)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit { step(true) }
                    .accessibilityIdentifier("findField")
                if !query.isEmpty {
                    Text(tab.findResult.count == 0 ? "无结果" : "\(tab.findResult.index + 1) / \(tab.findResult.count)")
                        .font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                        .accessibilityIdentifier("findCount")
                }
            }
            .modifier(FieldFrame(slant: slant))
            Button { step(false) } label: { Image(icon: "chevron.up") }
                .disabled(tab.findResult.count < 2).accessibilityLabel("上一个")
            Button { step(true) } label: { Image(icon: "chevron.down") }
                .disabled(tab.findResult.count < 2).accessibilityLabel("下一个")
            Button("完成") { close() }.fontWeight(.semibold)
        }
        .onAppear { focused = true }
        .onChange(of: tab.loadsFinished) { _, _ in
            // Same query on the page that replaced the old one.
            guard !query.isEmpty else { return }
            search?.cancel()
            search = Task { apply(await tab.webView?.rkTools("findStart", [query])) }
        }
        .onChange(of: query) { _, text in
            search?.cancel()
            search = Task {
                try? await Task.sleep(nanoseconds: 180_000_000)
                guard !Task.isCancelled else { return }
                apply(await tab.webView?.rkTools("findStart", [text]))
            }
        }
    }

    private func step(_ forward: Bool) {
        Task { apply(await tab.webView?.rkTools("findStep", [forward])) }
    }

    private func apply(_ value: Any?) {
        let dict = value as? [String: Any]
        tab.findResult = ((dict?["count"] as? Int) ?? 0, (dict?["index"] as? Int) ?? -1)
    }

    private func close() {
        search?.cancel()
        Task { _ = await tab.webView?.rkTools("findClear") }
        tab.findResult = (0, -1)
        tab.findActive = false
    }
}

/// The box around a text field in the browser chrome.
struct FieldFrame: ViewModifier {
    let slant: Bool
    func body(content: Content) -> some View {
        if slant {
            content.padding(.leading, 20).padding(.trailing, 14).frame(height: 46).background { SlantBox(fill: Slant.card, stroke: Slant.edge) }
        } else {
            content.padding(.horizontal, 12).frame(height: 40)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}

/// What the address bar shows while it is not being edited (Settings → 地址栏显示).
struct AddressLabel: View {
    @ObservedObject var tab: BrowserTab
    @EnvironmentObject private var services: AppServices

    private var domain: String { Omnibox.displayText(for: tab.url) }
    private var pageTitle: String {
        let t = tab.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty || t == tab.url?.host ? domain : t
    }

    var body: some View {
        if tab.isHome {
            Text("搜索或输入网址").foregroundStyle(.secondary).font(.body).lineLimit(1)
        } else {
            switch services.prefs.addressBarDisplay {
            case .domain:
                Text(domain).font(.body).lineLimit(1)
            case .fullURL:
                Text(tab.url?.absoluteString ?? domain).font(.callout).lineLimit(1).truncationMode(.middle)
            case .title:
                Text(pageTitle).font(.body).lineLimit(1)
            case .titleAndDomain:
                VStack(alignment: .leading, spacing: 0) {
                    Text(pageTitle).font(.subheadline.weight(.medium)).lineLimit(1)
                    if pageTitle != domain { Text(domain).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
                }
            }
        }
    }
}

struct AddressBarContent: View {
    @ObservedObject var tab: BrowserTab
    @EnvironmentObject private var runtime: ExtensionRuntime
    @Binding var editing: Bool
    @Binding var sheet: BrowserSheet?

    var body: some View {
        HStack(spacing: 6) {
            if tab.isPrivate { Image(icon: "hand.raised.fill").foregroundStyle(.purple).font(.caption) }
            HStack(spacing: 6) {
                if let url = tab.url, url.scheme == "https", !tab.isHome {
                    Image(icon: tab.hasSecureContent ? "lock.fill" : "lock.open").font(.caption2).foregroundStyle(.secondary)
                }
                AddressLabel(tab: tab)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .modifier(AddressBarGestures(tab: tab, editing: $editing, sheet: $sheet))
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("addressBar")
            if !runtime.toolbarExtensions.isEmpty {
                ExtensionToolbarMenu(tab: tab)
            }
            if tab.isLoading {
                Button { tab.stop() } label: { Image(icon: "xmark") }.accessibilityLabel("停止")
            } else if !tab.isHome {
                Button { tab.reload() } label: { Image(icon: "arrow.clockwise") }.accessibilityLabel("刷新")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Tap = edit; optional double-tap action; horizontal swipe switches tabs (Settings → 工具栏与手势).
struct AddressBarGestures: ViewModifier {
    @ObservedObject var tab: BrowserTab
    @EnvironmentObject private var services: AppServices
    @EnvironmentObject private var manager: TabManager
    @Binding var editing: Bool
    @Binding var sheet: BrowserSheet?
    @State private var showTabs = false
    @State private var showCustomize = false

    func body(content: Content) -> some View {
        let doubleTap = services.prefs.doubleTapAddressBarAction
        let context = ToolbarActionContext(tab: tab, manager: manager, sheet: $sheet, showTabs: $showTabs, showCustomize: $showCustomize)
        Group {
            if doubleTap == .none {
                content.onTapGesture { editing = true }
            } else {
                content
                    .onTapGesture(count: 2) { QuickActions.perform(doubleTap, context) }
                    .onTapGesture { editing = true }
            }
        }
        .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { value in
            guard services.prefs.swipeAddressBarSwitchesTabs, abs(value.translation.width) > 60,
                  abs(value.translation.width) > abs(value.translation.height) * 2 else { return }
            QuickActions.switchTab(manager, by: value.translation.width < 0 ? 1 : -1)
        })
        .onChange(of: showTabs) { _, open in
            // The tab switcher lives in BrowserView; route the request there.
            if open { showTabs = false; NotificationCenter.default.post(name: .rikuganShowTabs, object: manager) }
        }
        .sheet(isPresented: $showCustomize) { QuickActionPicker().environmentObject(services) }
    }
}

/// Extension buttons (spec §17). iPhone: compact menu; iPad: individual buttons in the toolbar.
struct ExtensionToolbarMenu: View {
    @ObservedObject var tab: BrowserTab
    @EnvironmentObject private var runtime: ExtensionRuntime

    var body: some View {
        Menu {
            ForEach(runtime.toolbarExtensions) { ext in
                Button {
                    runtime.performAction(ext, tab: tab)
                } label: {
                    let state = ext.actionState(for: tab.numericID)
                    Label(ext.displayName + (state.badgeText.isEmpty ? "" : "  [\(state.badgeText)]"),
                          uiImage: state.icon ?? ext.icon)
                }
            }
            Divider()
            Button { NotificationCenter.default.post(name: .rikuganOpenSheet, object: tab.manager, userInfo: ["sheet": BrowserSheet.extensions]) } label: {
                Label("管理扩展", icon: "gearshape")
            }
        } label: {
            Image(icon: "puzzlepiece.extension")
        }
        .accessibilityIdentifier("extensionsMenu")
    }
}

struct ExtensionActionButton: View {
    @ObservedObject var ext: LoadedExtension
    @ObservedObject var tab: BrowserTab
    @EnvironmentObject private var runtime: ExtensionRuntime

    var body: some View {
        let state = ext.actionState(for: tab.numericID)
        Button { runtime.performAction(ext, tab: tab) } label: {
            ZStack(alignment: .topTrailing) {
                if let image = state.icon ?? ext.icon {
                    Image(uiImage: image).resizable().scaledToFit().frame(width: 20, height: 20)
                } else {
                    Image(icon: "puzzlepiece.extension")
                }
                if !state.badgeText.isEmpty {
                    Text(state.badgeText).font(.system(size: 9, weight: .bold)).foregroundStyle(Color(state.badgeTextColor))
                        .padding(.horizontal, 3).background(Color(state.badgeColor), in: Capsule()).offset(x: 8, y: -6)
                }
            }
        }
        .opacity(state.enabled ? 1 : 0.4)
        .accessibilityLabel(state.title ?? ext.displayName)
        .contextMenu {
            Button("选项") { runtime.openOptions(ext, from: tab) }
            if ext.record.hostAccess == .onClick { Button("在此网站运行") { runtime.runOnCurrentSite(ext, tab: tab) } }
        }
    }
}

extension Label where Title == Text, Icon == Image {
    init(_ title: String, uiImage: UIImage?) {
        if let uiImage {
            self.init { Text(title) } icon: { Image(uiImage: uiImage.preparingThumbnail(of: CGSize(width: 22, height: 22)) ?? uiImage) }
        } else {
            self.init { Text(title) } icon: { Image(icon: "puzzlepiece.extension") }
        }
    }
}

// MARK: - Compact (iPhone) toolbar

struct CompactToolbar: View {
    @EnvironmentObject private var services: AppServices
    @EnvironmentObject private var manager: TabManager
    @Binding var showTabs: Bool
    @Binding var sheet: BrowserSheet?
    @Binding var importKind: BrowserView.ImportKind?
    @Binding var showQuickActionPicker: Bool

    var body: some View {
        if let tab = manager.activeTab {
            CompactToolbarContent(tab: tab, showTabs: $showTabs, sheet: $sheet, importKind: $importKind, showQuickActionPicker: $showQuickActionPicker)
        }
    }
}

/// Back / forward history of a tab as menu rows.
struct HistoryMenuItems: View {
    @ObservedObject var tab: BrowserTab
    let forward: Bool

    private var historyItems: [WKBackForwardListItem] {
        guard let list = tab.webView?.backForwardList else { return [] }
        return forward ? list.forwardList : Array(list.backList.reversed())
    }

    var body: some View {
        ForEach(Array(historyItems.prefix(15).enumerated()), id: \.offset) { _, item in
            Button(item.title?.isEmpty == false ? item.title! : item.url.absoluteString) { tab.webView?.go(to: item) }
        }
    }
}

struct BackForwardButton: View {
    @ObservedObject var tab: BrowserTab
    let forward: Bool

    var body: some View {
        Menu { HistoryMenuItems(tab: tab, forward: forward) } label: {
            Image(icon: forward ? "chevron.forward" : "chevron.backward")
        } primaryAction: {
            forward ? tab.goForward() : tab.goBack()
        }
        .disabled(forward ? !tab.canGoForward : !tab.canGoBack)
        .accessibilityIdentifier(forward ? "forward" : "back")
    }
}

struct TabsMenuItems: View {
    @EnvironmentObject private var manager: TabManager

    var body: some View {
        Button { manager.newTab() } label: { Label("新标签页", icon: "plus") }
        Button { manager.newTab(isPrivate: true) } label: { Label("新无痕标签页", icon: "hand.raised") }
        if let tab = manager.activeTab {
            Button(role: .destructive) { manager.close(tab) } label: { Label("关闭此标签页", icon: "xmark") }
        }
        if !manager.recentlyClosed.isEmpty {
            Button { manager.reopenLastClosed() } label: { Label("恢复关闭的标签页", icon: "arrow.uturn.backward") }
        }
    }
}

struct TabsButton: View {
    @EnvironmentObject private var manager: TabManager
    @Binding var showTabs: Bool

    var body: some View {
        Menu { TabsMenuItems() } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 5).stroke(lineWidth: 1.6).frame(width: 22, height: 22)
                Text("\(min(manager.visibleTabs.count, 99))").font(.system(size: 11, weight: .semibold))
            }
        } primaryAction: {
            manager.activeTab?.captureThumbnail()
            showTabs = true
        }
        .accessibilityIdentifier("tabsButton")
    }
}

// MARK: - Regular (iPad) toolbar + tab strip

struct RegularToolbar: View {
    @EnvironmentObject private var manager: TabManager
    @EnvironmentObject private var runtime: ExtensionRuntime
    @Binding var editing: Bool
    @Binding var showSidebar: Bool
    @Binding var showTabs: Bool
    @Binding var sheet: BrowserSheet?
    @Binding var importKind: BrowserView.ImportKind?

    var body: some View {
        if let tab = manager.activeTab {
            RegularToolbarContent(tab: tab, editing: $editing, showSidebar: $showSidebar, showTabs: $showTabs, sheet: $sheet, importKind: $importKind)
        }
    }
}

struct RegularToolbarContent: View {
    @ObservedObject var tab: BrowserTab
    @EnvironmentObject private var manager: TabManager
    @EnvironmentObject private var runtime: ExtensionRuntime
    @Environment(\.openWindow) private var openWindow
    @Binding var editing: Bool
    @Binding var showSidebar: Bool
    @Binding var showTabs: Bool
    @Binding var sheet: BrowserSheet?
    @Binding var importKind: BrowserView.ImportKind?

    var body: some View {
        HStack(spacing: 18) {
            Button { withAnimation { showSidebar.toggle() } } label: { Image(icon: "sidebar.left") }
            BackForwardButton(tab: tab, forward: false)
            BackForwardButton(tab: tab, forward: true)
            AddressOrFindBar(tab: tab, editing: $editing, sheet: $sheet).frame(maxWidth: 720)
            ForEach(runtime.toolbarExtensions.prefix(6)) { ext in ExtensionActionButton(ext: ext, tab: tab) }
            Button { PageActions.share(tab) } label: { Image(icon: "square.and.arrow.up") }
            Button { manager.newTab() } label: { Image(icon: "plus") }.accessibilityIdentifier("newTabButton")
            Button { tab.captureThumbnail(); showTabs = true } label: { Image(icon: "square.on.square") }
            PageMenuButton(tab: tab, sheet: $sheet, importKind: $importKind)
        }
        .font(.system(size: 18))
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

struct TabStrip: View {
    @EnvironmentObject private var manager: TabManager
    @Environment(\.slant) private var slant

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(manager.visibleTabs) { tab in
                        TabStripItem(tab: tab, active: tab.id == manager.activeTabID)
                            .id(tab.id)
                            .onTapGesture { manager.select(tab) }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
            }
            .onChange(of: manager.activeTabID) { _, id in withAnimation { proxy.scrollTo(id) } }
        }
        .background(slant ? AnyShapeStyle(Slant.paper) : AnyShapeStyle(.bar))
        .overlay(alignment: .bottom) { if slant { Rectangle().fill(Slant.edge).frame(height: 4) } }
    }
}

struct TabStripItem: View {
    @ObservedObject var tab: BrowserTab
    @EnvironmentObject private var manager: TabManager
    @Environment(\.slant) private var slant
    let active: Bool

    var body: some View {
        HStack(spacing: 6) {
            if let icon = tab.favicon { Image(uiImage: icon).resizable().frame(width: 14, height: 14) }
            else { Image(icon: tab.isPrivate ? "hand.raised" : "globe").font(.caption) }
            Text(tab.isHome ? "起始页" : tab.title).font(.footnote).lineLimit(1)
            Spacer(minLength: 0)
            Button { manager.close(tab) } label: {
                Image(icon: "xmark").font(.caption.weight(.semibold)).foregroundStyle(slant && active ? AnyShapeStyle(Slant.onBlock) : AnyShapeStyle(.secondary))
                    .frame(width: 30, height: 30).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.trailing, -8)
            .accessibilityLabel("关闭标签页")
        }
        .padding(.horizontal, 10)
        .frame(width: 190, height: 30)
        .foregroundStyle(slant && active ? AnyShapeStyle(Slant.onBlock) : AnyShapeStyle(.primary))
        .background {
            if slant { SlantBox(fill: active ? Slant.block : Slant.card, stroke: Slant.edge, width: 1) }
            else { RoundedRectangle(cornerRadius: 8).fill(active ? Color(.systemBackground) : Color(.secondarySystemBackground)) }
        }
        .contextMenu { TabContextMenu(tab: tab) }
    }
}

struct TabContextMenu: View {
    @ObservedObject var tab: BrowserTab
    @EnvironmentObject private var manager: TabManager

    var body: some View {
        Button { manager.duplicate(tab) } label: { Label("复制标签页", icon: "plus.square.on.square") }
        Button { manager.togglePin(tab) } label: { Label(tab.pinned ? "取消固定" : "固定标签页", icon: "pin") }
        if !tab.isPrivate {
            Menu {
                Button("标签页") { manager.move(tab, toGroup: nil) }
                ForEach(manager.groups) { group in Button(group.name) { manager.move(tab, toGroup: group.id) } }
                Button("新建标签页组…") { manager.createGroup(name: "新组 \(manager.groups.count + 1)", moving: tab) }
            } label: { Label("移到标签页组", icon: "square.grid.2x2") }
        }
        if let url = tab.url {
            Button { UIPasteboard.general.url = url } label: { Label("拷贝链接", icon: "doc.on.doc") }
        }
        Button { manager.closeOthers(than: tab) } label: { Label("关闭其他标签页", icon: "xmark.square") }
        Button(role: .destructive) { manager.close(tab) } label: { Label("关闭标签页", icon: "xmark") }
    }
}

// MARK: - Sidebar (iPad)

struct SidebarView: View {
    @EnvironmentObject private var manager: TabManager
    @EnvironmentObject private var profile: ProfileContext
    @Binding var sheet: BrowserSheet?

    var body: some View {
        List {
            Section("标签页组") {
                SidebarRow(title: "标签页", symbol: "square.on.square", count: manager.tabs(inGroup: nil).count,
                           selected: !manager.isPrivateMode && manager.currentGroupID == nil) { manager.switchToGroup(nil) }
                ForEach(manager.groups) { group in
                    SidebarRow(title: group.name, symbol: "square.grid.2x2", count: manager.tabs(inGroup: group.id).count,
                               selected: !manager.isPrivateMode && manager.currentGroupID == group.id) { manager.switchToGroup(group.id) }
                }
                SidebarRow(title: "无痕浏览", symbol: "hand.raised", count: manager.privateTabs.count, selected: manager.isPrivateMode) {
                    manager.switchToPrivate()
                }
                Button { manager.createGroup(name: "新组 \(manager.groups.count + 1)") } label: { Label("新建标签页组", icon: "plus") }
            }
            Section("个人收藏") {
                ForEach(profile.bookmarks.favorites) { node in
                    Button { if let url = node.url.flatMap(URL.init(string:)) { manager.activeTab?.load(url) } } label: {
                        Label(node.title, icon: "star")
                    }
                }
            }
            Section {
                Button { sheet = .bookmarks } label: { Label("书签", icon: "book") }
                Button { sheet = .history } label: { Label("历史记录", icon: "clock") }
                Button { sheet = .downloads } label: { Label("下载", icon: "arrow.down.circle") }
                Button { sheet = .extensions } label: { Label("扩展", icon: "puzzlepiece.extension") }
                Button { sheet = .userscripts } label: { Label("用户脚本", icon: "curlybraces") }
            }
        }
        .listStyle(.sidebar)
    }
}

struct SidebarRow: View {
    let title: String
    let symbol: String
    let count: Int
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Label(title, icon: symbol)
                Spacer()
                Text("\(count)").foregroundStyle(.secondary).font(.footnote)
            }
        }
        .listRowBackground(Rectangle().fill(.tint.opacity(selected ? 0.15 : 0)))
    }
}
