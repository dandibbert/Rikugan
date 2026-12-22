import UIKit
import WebKit

@MainActor struct PreparedExtension: Identifiable {
    let id: UUID
    let profileID: UUID
    let relativePath: String
    let webExtension: WKWebExtension
    var updateURL = ""
    var storeID = ""
    var backgroundMode: String?
    var name: String { webExtension.displayName ?? "未命名扩展" }
    var permissions: [String] { webExtension.requestedPermissions.map(\.rawValue).sorted() }
    var patterns: [String] { webExtension.allRequestedMatchPatterns.map(\.string).sorted() }
    var warnings: String {
        (webExtension.errors.map(\.localizedDescription) + (backgroundMode == "document" ? [ExtensionCompatibility.notice] : [])
            + (permissions.contains(where: { $0.hasPrefix("declarativeNetRequest") }) ? [StaticDNR.notice] : [])).joined(separator: "\n")
    }
}

extension BrowserSession {
    func prepareExtension(_ input: URL) async throws -> PreparedExtension {
        guard let model else { throw RikuganError.message("身份已关闭。") }
        let id = UUID()
        let values = try input.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isSymbolicLink != true else { throw RikuganError.message("扩展来源不能是符号链接。") }
        guard values.isDirectory == true || (values.fileSize ?? Int.max) <= 32 * 1024 * 1024 else {
            throw RikuganError.message("扩展安装包不能超过 32 MB。")
        }
        var source = input
        var temporary: URL?
        defer { if let temporary { try? FileManager.default.removeItem(at: temporary) } }
        if input.pathExtension.lowercased() == "crx" {
            let zip = try CRXArchive.zipData(from: Data(contentsOf: input))
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(id.uuidString + ".zip")
            try zip.write(to: temp)
            source = temp
            temporary = temp
        }
        let directory = values.isDirectory == true
        let relative = "Extensions/" + id.uuidString + (directory ? "" : ".zip")
        let destination = model.directory(profileID).appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if directory {
            guard FileManager.default.fileExists(atPath: source.appendingPathComponent("manifest.json").path) else { throw RikuganError.message("所选文件夹的根目录缺少 manifest.json。") }
            let keys: [URLResourceKey] = [.isSymbolicLinkKey, .fileSizeKey]
            guard let enumerator = FileManager.default.enumerator(at: source, includingPropertiesForKeys: keys) else { throw RikuganError.message("不能读取扩展文件夹。") }
            var count = 0, size = 0
            while let file = enumerator.nextObject() as? URL {
                let info = try file.resourceValues(forKeys: Set(keys)); count += 1; size += info.fileSize ?? 0
                guard info.isSymbolicLink != true, count <= 10000, size <= 128 * 1024 * 1024 else { throw RikuganError.message("文件夹含符号链接或超过扩展大小限制。") }
            }
        } else {
            guard (values.fileSize ?? Int.max) <= 32 * 1024 * 1024 else { throw RikuganError.message("扩展 ZIP 不能超过 32 MB。") }
            try ArchiveValidator.validate(Data(contentsOf: source))
        }
        do {
            let preparedResources = try ExtensionCompatibility.prepare(source: source, directory: directory, destination: destination)
            let resourceURL = preparedResources.url
            let manifest = Self.manifestData(at: resourceURL, directory: directory || preparedResources.mode != nil)
            var parsed: ParsedManifest?
            if let manifest {
                parsed = try ExtensionManifest.parse(manifest)
            }
            let webExtension = try await WKWebExtension(resourceBaseURL: resourceURL)
            guard isActive else { throw RikuganError.message("导入期间切换了身份，请在目标身份重新导入。") }
            var prepared = PreparedExtension(id: id, profileID: profileID, relativePath: relative + (preparedResources.mode != nil ? "/runtime" : ""), webExtension: webExtension)
            prepared.updateURL = parsed?.updateURL ?? ""
            prepared.backgroundMode = preparedResources.mode
            return prepared
        } catch { try? FileManager.default.removeItem(at: destination); throw error }
    }
    private static func manifestData(at url: URL, directory: Bool) -> Data? {
        if directory { return try? Data(contentsOf: url.appendingPathComponent("manifest.json")) }
        guard let data = try? Data(contentsOf: url) else { return nil }
        return ZipArchive.extract(data: data, path: "manifest.json")
    }
    func discardExtension(_ prepared: PreparedExtension) {
        guard let model else { return }
        try? FileManager.default.removeItem(at: packageRoot(profile: prepared.profileID, relativePath: prepared.relativePath, model: model))
    }
    func installExtension(_ prepared: PreparedExtension) async throws {
        guard prepared.profileID == profileID, isActive else { throw RikuganError.message("身份已切换，请重新导入扩展。") }
        var record = ExtensionRecord(id: prepared.id, name: prepared.name, version: prepared.webExtension.version ?? "1.0",
                                     detail: prepared.webExtension.displayDescription ?? "", relativePath: prepared.relativePath,
                                     allowedPermissions: prepared.permissions, allowedPatterns: prepared.patterns, requestedPatterns: prepared.patterns)
        record.updateURL = prepared.updateURL
        record.storeID = prepared.storeID
        record.backgroundMode = prepared.backgroundMode
        try await activateExtension(prepared.webExtension, record: record)
        model?.updateProfile(profileID) { $0.extensions.append(record) }
    }
    func loadExtension(_ record: ExtensionRecord) async {
        guard let model else { return }
        do {
            let extensionObject = try await WKWebExtension(resourceBaseURL: model.directory(profileID).appendingPathComponent(record.relativePath))
            guard isActive else { return }
            try await activateExtension(extensionObject, record: record)
        } catch { extensionErrors[record.id] = error.localizedDescription }
    }
    private func activateExtension(_ webExtension: WKWebExtension, record: ExtensionRecord, retryOriginInitialization: Bool = true) async throws {
        if let previous = contexts.removeValue(forKey: record.id) { try? extensionController.unload(previous) }
        removeStaticDNR(record.id)
        let context = WKWebExtensionContext(for: webExtension)
        context.uniqueIdentifier = record.id.uuidString
        context.baseURL = URL(string: "webkit-extension://" + record.id.uuidString.lowercased() + "/")!
        context.isInspectable = true
        context.hasAccessToPrivateData = false
        context.unsupportedAPIs = Set([
            "browser.runtime.sendNativeMessage", "browser.runtime.connectNative",
            "chrome.runtime.sendNativeMessage", "chrome.runtime.connectNative",
            "runtime.sendNativeMessage", "runtime.connectNative"
        ] + StaticDNR.unsupportedAPIs)
        for permission in record.allowedPermissions { context.setPermissionStatus(.grantedExplicitly, for: WKWebExtension.Permission(rawValue: permission)) }
        for pattern in record.allowedPatterns {
            if let match = try? WKWebExtension.MatchPattern(string: pattern) { context.setPermissionStatus(.grantedExplicitly, for: match) }
        }
        for pattern in record.requestedPatterns where !record.allowedPatterns.contains(pattern) {
            if let match = try? WKWebExtension.MatchPattern(string: pattern) { context.setPermissionStatus(.deniedExplicitly, for: match) }
        }
        applySitePermissions(to: context, record: record)
        try extensionController.load(context)
        contexts[record.id] = context; extensionErrors.removeValue(forKey: record.id)
        if ready {
            context.didOpenWindow(self)
            context.didFocusWindow(self)
            for tab in tabs where !tab.isPrivate { context.didOpenTab(tab) }
            if let tab = activeTab, !tab.isPrivate { context.didActivateTab(tab, previousActiveTab: nil) }
        }
        do {
            let (dnrList, count) = try await prepareStaticDNR(record)
            if webExtension.hasBackgroundContent {
                try await ExtensionBackgroundLoader.load(context)
            }
            guard isActive, contexts[record.id] === context else { throw RikuganError.message("扩展加载期间身份或启用状态已改变。") }
            if let dnrList {
                extensionDNRLists[record.id] = dnrList; extensionDNRCounts[record.id] = count
                for tab in tabs { tab.syncExtensionDNR() }
            }
        } catch {
            try? extensionController.unload(context)
            if contexts[record.id] === context { contexts.removeValue(forKey: record.id); removeStaticDNR(record.id) }
            // Older WebKit versions can stall their first origin migration from an
            // empty previous base URL. load/unload has now persisted the stable base
            // URL, so one NEW context can skip that migration. Use public APIs only;
            // never edit WebKit's private state or silently mark a failure successful.
            if retryOriginInitialization, error is ExtensionBackgroundError, isActive {
                NSLog("Rikugan retrying extension with initialized origin: %@", record.id.uuidString)
                try await activateExtension(webExtension, record: record, retryOriginInitialization: false)
                return
            }
            throw error
        }
    }
    func toggleExtension(_ record: ExtensionRecord, enabled: Bool) async {
        model?.updateProfile(profileID) { profile in
            if let index = profile.extensions.firstIndex(where: { $0.id == record.id }) { profile.extensions[index].enabled = enabled }
        }
        if enabled { await loadExtension(record) }
        else {
            if let context = contexts.removeValue(forKey: record.id) { try? extensionController.unload(context) }
            removeStaticDNR(record.id)
        }
        objectWillChange.send()
    }
    func removeExtension(_ record: ExtensionRecord) {
        removeStaticDNR(record.id)
        if let context = contexts.removeValue(forKey: record.id) {
            let types = WKWebExtensionController.allExtensionDataTypes
            extensionController.fetchDataRecord(ofTypes: types, for: context) { [weak self] dataRecord in
                if let dataRecord { self?.extensionController.removeData(ofTypes: types, from: [dataRecord]) {} }
            }
            try? extensionController.unload(context)
        }
        model?.updateProfile(profileID) { $0.extensions.removeAll { $0.id == record.id } }
        if let model { try? FileManager.default.removeItem(at: packageRoot(profile: profileID, relativePath: record.relativePath, model: model)) }
        extensionErrors.removeValue(forKey: record.id)
    }
    func setHostPermission(_ pattern: String, record: ExtensionRecord, allowed: Bool) {
        model?.updateProfile(profileID) { profile in
            guard let index = profile.extensions.firstIndex(where: { $0.id == record.id }) else { return }
            profile.extensions[index].allowedPatterns.removeAll { $0 == pattern }
            if allowed { profile.extensions[index].allowedPatterns.append(pattern) }
        }
        if let match = try? WKWebExtension.MatchPattern(string: pattern) {
            contexts[record.id]?.setPermissionStatus(allowed ? .grantedExplicitly : .deniedExplicitly, for: match)
            if let context = contexts[record.id] { applySitePermissions(to: context, record: record) }
        }
    }
    func performExtension(_ id: UUID, targetTab: BrowserTab? = nil) {
        guard let tab = targetTab ?? activeTab, tabs.contains(where: { $0.id == tab.id }) else { return }
        guard !tab.isPrivate else { model?.message = "本版本不向扩展开放无痕标签。"; return }
        guard let context = contexts[id] else { model?.message = "扩展没有载入，请检查扩展详情里的错误。"; return }
        context.userGesturePerformed(in: tab)
        context.performAction(for: tab)
    }
    func installFromStore(_ input: String) async {
        guard let id = ExtensionCatalog.storeID(from: input) else { model?.message = "没有识别到 32 位扩展 ID。"; return }
        let edge = input.contains("edge.microsoft")
        guard let url = edge ? ExtensionCatalog.edgeDownloadURL(id: id) : ExtensionCatalog.chromeDownloadURL(id: id) else { return }
        model?.working = true
        defer { model?.working = false }
        do {
            var request = URLRequest(url: url)
            request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode), data.count > 16 else {
                throw RikuganError.message("商店没有返回安装包（HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)）。")
            }
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(id + ".crx")
            try data.write(to: temp)
            var prepared = try await prepareExtension(temp)
            prepared.storeID = id
            model?.preparedExtension = prepared
        } catch { model?.message = error.localizedDescription }
    }
    func updateExtension(_ record: ExtensionRecord) async {
        let address = record.updateURL.isEmpty ? (record.storeID.isEmpty ? "" : (ExtensionCatalog.chromeDownloadURL(id: record.storeID)?.absoluteString ?? "")) : record.updateURL
        guard let url = URL(string: address), url.scheme == "https" else { model?.message = "这个扩展没有 HTTPS 更新地址。"; return }
        model?.working = true
        defer { model?.working = false }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw RikuganError.message("更新下载失败。") }
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(record.id.uuidString + ".crx")
            try data.write(to: temp)
            let prepared = try await prepareExtension(temp)
            let version = prepared.webExtension.version ?? record.version
            guard VersionComparator.isNewer(version, than: record.version) else { model?.message = "已是最新版本 \(record.version)。"; discardExtension(prepared); return }
            let added = ChromeAPIMatrix.additions(old: record.allowedPermissions + record.requestedPatterns, new: prepared.permissions + prepared.patterns)
            let install = { [weak self] () async in
                guard let self else { return }
                var updated = record
                updated.version = version
                updated.relativePath = prepared.relativePath
                updated.backgroundMode = prepared.backgroundMode
                updated.allowedPermissions = prepared.permissions
                updated.allowedPatterns = prepared.patterns.filter {
                    record.allowedPatterns.contains($0) || !record.requestedPatterns.contains($0)
                }
                updated.requestedPatterns = prepared.patterns
                do {
                    try await self.activateExtension(prepared.webExtension, record: updated)
                    self.model?.updateProfile(self.profileID) { profile in
                        if let index = profile.extensions.firstIndex(where: { $0.id == record.id }) { profile.extensions[index] = updated }
                    }
                    self.discardInstalledFiles(record)
                } catch {
                    self.discardExtension(prepared)
                    await self.loadExtension(record)
                    self.model?.message = "扩展更新失败，保留原版本：\(error.localizedDescription)"
                }
            }
            if added.isEmpty { await install() }
            else {
                BrowserPresentation.confirm(title: "更新需要新权限", message: added.map(ChromeAPIMatrix.describe).joined(separator: "\n")) { allowed in
                    if allowed { Task { await install() } } else { self.discardExtension(prepared) }
                }
            }
        } catch { model?.message = error.localizedDescription }
    }
    private func discardInstalledFiles(_ record: ExtensionRecord) {
        guard let model else { return }
        try? FileManager.default.removeItem(at: packageRoot(profile: profileID, relativePath: record.relativePath, model: model))
    }
    private func packageRoot(profile: UUID, relativePath: String, model: AppModel) -> URL {
        let path = model.directory(profile).appendingPathComponent(relativePath)
        return path.lastPathComponent == "runtime" ? path.deletingLastPathComponent() : path
    }
    func openOptions(_ id: UUID) {
        guard let context = contexts[id], let url = context.optionsPageURL else { model?.message = "这个扩展没有选项页面。"; return }
        addTab(url: url, configuration: context.webViewConfiguration)
    }
    private func saveOptionalPermissions(context: WKWebExtensionContext, permissions: [String] = [], patterns: [String] = []) {
        model?.updateProfile(profileID) { profile in
            guard let index = profile.extensions.firstIndex(where: { $0.id.uuidString == context.uniqueIdentifier }) else { return }
            profile.extensions[index].allowedPermissions = Array(Set(profile.extensions[index].allowedPermissions + permissions)).sorted()
            profile.extensions[index].allowedPatterns = Array(Set(profile.extensions[index].allowedPatterns + patterns)).sorted()
            profile.extensions[index].requestedPatterns = Array(Set(profile.extensions[index].requestedPatterns + patterns)).sorted()
        }
    }
}

extension BrowserSession: WKWebExtensionControllerDelegate, WKWebExtensionWindow {
    func tabs(for context: WKWebExtensionContext) -> [any WKWebExtensionTab] { tabs.filter { !$0.isPrivate } }
    func activeTab(for context: WKWebExtensionContext) -> (any WKWebExtensionTab)? { activeTab?.isPrivate == false ? activeTab : nil }
    func isPrivate(for context: WKWebExtensionContext) -> Bool { false }
    func frame(for context: WKWebExtensionContext) -> CGRect { activeTab?.existingWebView?.window?.bounds ?? BrowserPresentation.presenter?.view.bounds ?? .zero }
    func screenFrame(for context: WKWebExtensionContext) -> CGRect { activeTab?.existingWebView?.window?.windowScene?.screen.bounds ?? UIScreen.main.bounds }
    func webExtensionController(_ controller: WKWebExtensionController, openWindowsFor context: WKWebExtensionContext) -> [any WKWebExtensionWindow] { [self] }
    func webExtensionController(_ controller: WKWebExtensionController, focusedWindowFor context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { self }
    func webExtensionController(_ controller: WKWebExtensionController, openNewTabUsing configuration: WKWebExtension.TabConfiguration,
                                for context: WKWebExtensionContext, completionHandler: @escaping ((any WKWebExtensionTab)?, Error?) -> Void) {
        guard isActive else { completionHandler(nil, RikuganError.message("身份未激活。")); return }
        let tab = addTab(url: configuration.url, activate: configuration.shouldBeActive, configuration: context.webViewConfiguration)
        completionHandler(tab, nil)
    }
    func webExtensionController(_ controller: WKWebExtensionController, openOptionsPageFor context: WKWebExtensionContext,
                                completionHandler: @escaping (Error?) -> Void) {
        guard let url = context.optionsPageURL else { completionHandler(RikuganError.message("扩展没有选项页。")); return }
        addTab(url: url, configuration: context.webViewConfiguration); completionHandler(nil)
    }
    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissions permissions: Set<WKWebExtension.Permission>,
                                in tab: (any WKWebExtensionTab)?, for context: WKWebExtensionContext,
                                completionHandler: @escaping (Set<WKWebExtension.Permission>, Date?) -> Void) {
        guard isActive else { completionHandler([], nil); return }
        BrowserPresentation.confirm(title: context.webExtension.displayName ?? "扩展授权", message: "申请额外权限：\n" + permissions.map(\.rawValue).sorted().joined(separator: "\n"), from: (tab as? BrowserTab)?.existingWebView) { [weak self] allowed in
            if allowed { self?.saveOptionalPermissions(context: context, permissions: permissions.map(\.rawValue)) }
            completionHandler(allowed ? permissions : [], nil)
        }
    }
    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissionMatchPatterns patterns: Set<WKWebExtension.MatchPattern>,
                                in tab: (any WKWebExtensionTab)?, for context: WKWebExtensionContext,
                                completionHandler: @escaping (Set<WKWebExtension.MatchPattern>, Date?) -> Void) {
        guard isActive else { completionHandler([], nil); return }
        BrowserPresentation.confirm(title: context.webExtension.displayName ?? "网站授权", message: "允许读取和更改以下网站的数据？\n" + patterns.map(\.string).sorted().joined(separator: "\n"), from: (tab as? BrowserTab)?.existingWebView) { [weak self] allowed in
            if allowed { self?.saveOptionalPermissions(context: context, patterns: patterns.map(\.string)) }
            completionHandler(allowed ? patterns : [], nil)
        }
    }
    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissionToAccess urls: Set<URL>,
                                in tab: (any WKWebExtensionTab)?, for context: WKWebExtensionContext,
                                completionHandler: @escaping (Set<URL>, Date?) -> Void) {
        guard isActive else { completionHandler([], nil); return }
        BrowserPresentation.confirm(title: context.webExtension.displayName ?? "网站授权", message: urls.map(\.absoluteString).sorted().joined(separator: "\n"), from: (tab as? BrowserTab)?.existingWebView) { allowed in completionHandler(allowed ? urls : [], nil) }
    }
    func webExtensionController(_ controller: WKWebExtensionController, didUpdate action: WKWebExtension.Action, forExtensionContext context: WKWebExtensionContext) { objectWillChange.send() }
    func webExtensionController(_ controller: WKWebExtensionController, presentActionPopup action: WKWebExtension.Action,
                                for context: WKWebExtensionContext, completionHandler: @escaping (Error?) -> Void) {
        guard isActive, let presenter = BrowserPresentation.presenter(for: activeTab?.existingWebView), let content = action.popupViewController else { completionHandler(RikuganError.message("无法显示扩展弹窗。")); return }
        let popup = PopupPresenter(action: action, content: content)
        popupPresenter = popup
        presenter.present(popup.navigation, animated: true) { completionHandler(nil) }
    }
}

@MainActor final class PopupPresenter: NSObject, UIAdaptivePresentationControllerDelegate {
    let action: WKWebExtension.Action
    let navigation: UINavigationController
    init(action: WKWebExtension.Action, content: UIViewController) {
        self.action = action; navigation = UINavigationController(rootViewController: content)
        super.init()
        content.title = action.label
        content.navigationItem.rightBarButtonItem = UIBarButtonItem(title: "完成", primaryAction: UIAction { [weak self] _ in self?.dismiss() })
        navigation.modalPresentationStyle = .pageSheet
        navigation.sheetPresentationController?.detents = [.medium(), .large()]
        navigation.presentationController?.delegate = self
    }
    func dismiss() { navigation.dismiss(animated: true); action.closePopup() }
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { action.closePopup() }
}

extension BrowserTab: WKWebExtensionTab {
    func window(for context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { isPrivate ? nil : session }
    func indexInWindow(for context: WKWebExtensionContext) -> Int { session?.tabs.filter { !$0.isPrivate }.firstIndex(where: { $0.id == id }) ?? 0 }
    func webView(for context: WKWebExtensionContext) -> WKWebView? { isPrivate ? nil : existingWebView }
    func title(for context: WKWebExtensionContext) -> String? { isPrivate ? nil : pageTitle }
    func url(for context: WKWebExtensionContext) -> URL? { isPrivate ? nil : (existingWebView?.url ?? URL(string: address)) }
    func pendingURL(for context: WKWebExtensionContext) -> URL? { isLoading ? URL(string: address) : nil }
    func isLoadingComplete(for context: WKWebExtensionContext) -> Bool { !isLoading }
    func isSelected(for context: WKWebExtensionContext) -> Bool { session?.selectedID == id }
    func size(for context: WKWebExtensionContext) -> CGSize { existingWebView?.bounds.size ?? .zero }
    func zoomFactor(for context: WKWebExtensionContext) -> Double { Double(existingWebView?.pageZoom ?? 1) }
    func setZoomFactor(_ zoomFactor: Double, for context: WKWebExtensionContext, completionHandler: @escaping (Error?) -> Void) { webView.pageZoom = min(5, max(0.25, zoomFactor)); completionHandler(nil) }
    func activate(for context: WKWebExtensionContext, completionHandler: @escaping (Error?) -> Void) { session?.select(self); completionHandler(nil) }
    func setSelected(_ selected: Bool, for context: WKWebExtensionContext, completionHandler: @escaping (Error?) -> Void) { if selected { session?.select(self) }; completionHandler(nil) }
    func loadURL(_ url: URL, for context: WKWebExtensionContext, completionHandler: @escaping (Error?) -> Void) { navigate(url); completionHandler(nil) }
    func reload(fromOrigin: Bool, for context: WKWebExtensionContext, completionHandler: @escaping (Error?) -> Void) { if fromOrigin { webView.reloadFromOrigin() } else { webView.reload() }; completionHandler(nil) }
    func goBack(for context: WKWebExtensionContext, completionHandler: @escaping (Error?) -> Void) { webView.goBack(); completionHandler(nil) }
    func goForward(for context: WKWebExtensionContext, completionHandler: @escaping (Error?) -> Void) { webView.goForward(); completionHandler(nil) }
    func close(for context: WKWebExtensionContext, completionHandler: @escaping (Error?) -> Void) { session?.close(self); completionHandler(nil) }
    func duplicate(using configuration: WKWebExtension.TabConfiguration, for context: WKWebExtensionContext,
                   completionHandler: @escaping ((any WKWebExtensionTab)?, Error?) -> Void) {
        completionHandler(session?.addTab(url: existingWebView?.url ?? URL(string: address), activate: configuration.shouldBeActive, isPrivate: isPrivate, groupID: groupID), nil)
    }
    func takeSnapshot(using configuration: WKSnapshotConfiguration, for context: WKWebExtensionContext,
                      completionHandler: @escaping (UIImage?, Error?) -> Void) { webView.takeSnapshot(with: configuration, completionHandler: completionHandler) }
    func shouldGrantPermissionsOnUserGesture(for context: WKWebExtensionContext) -> Bool { true }
    func shouldBypassPermissions(for context: WKWebExtensionContext) -> Bool { false }
}
