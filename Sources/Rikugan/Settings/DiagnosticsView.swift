import SwiftUI
import WebKit
import CryptoKit

/// Snapshot of the app's runtime state for the Diagnostics page and its single-file bug-report
/// export. Built from structured state (counters, names, versions, grants). Error messages are
/// free text from extensions / scripts / pages, so by default only their type and location are
/// exported; the redacted text and test notes are an explicit, previewable opt-in.
struct DiagnosticsReport: Codable {
    struct Build: Codable { var appVersion: String; var gitCommit: String; var buildDate: String; var device: String; var os: String; var isSimulator: Bool }
    struct Tabs: Codable { var windows: Int; var tabs: Int; var active: Int; var liveBackground: Int; var suspended: Int; var restoring: Int; var terminated: Int
        var liveWebViews: Int; var registeredWebViews: Int; var groups: Int }
    struct ExtensionInfo: Codable { var id: String; var name: String; var version: String; var enabled: Bool; var manifestVersion: Int
        var background: String?; var backgroundState: String?; var backgroundDetail: String?; var unsupportedCalls: [String: Int]
        var recentErrors: [String] = [] }
    struct ScriptInfo: Codable { var name: String; var version: String; var enabled: Bool; var world: String; var grants: [String] }
    struct DNR: Codable { var probed: Bool; var redirect: Bool; var modifyHeaders: Bool; var redirectCompiles: Bool; var modifyHeadersCompiles: Bool; var convertedRules: Int; var lists: Int; var skipped: [String: [String]] }
    struct Environment: Codable { var appGroup: Bool; var shareExtensionEmbedded: Bool; var webInspector: Bool; var profile: String; var profileCount: Int
        var signing: Signing? }
    /// How this copy was signed (see SigningInfo): identifiers only, no certificate or key data.
    struct Signing: Codable { var bundleID: String; var applicationIdentifier: String?; var teamID: String?; var appGroups: [String]
        var shareExtensionBundleID: String?; var signedEntitlementKeys: [String]; var profileKind: String; var profileAppID: String?
        var profileExpires: Date?; var problems: [String] }
    struct APISummary: Codable { var namespaces: Int; var supported: Int; var partial: Int; var unsupported: Int; var methodsImplemented: Int; var methodsMissing: Int }

    struct Security: Codable { var rejectedPrivilegedCalls: Int; var recent: [SecurityLog.Entry] }

    static let privacyStatement = "Contains: build, OS/device model, signing identifiers (bundle ID, application-identifier, team ID, App Groups, entitlement names, profile type and App ID; no certificate or key data), tab and background-runtime counters, extension and userscript names/versions/grants, feature flags, compatibility-matrix version, DNR skipped-rule summary, error types and source locations, rejected-call log (hosts only), manual test statuses. Not read by the exporter: passwords, cookies, Keychain secrets, page or form contents, userscript source or GM stored values, extension storage, archive contents. Error message text and test notes are included only when includesErrorText is true; that text was redacted automatically, which cannot guarantee it holds no personal data."

    var reportFormat = "rikugan-diagnostics/3"
    var includesErrorText = false
    var generatedAt = Date()
    var privacy = DiagnosticsReport.privacyStatement
    var build: Build
    var environment: Environment
    var tabs: Tabs
    var extensions: [ExtensionInfo]
    var userscripts: [ScriptInfo]
    var chromeAPI: APISummary
    var dnr: DNR
    var errors: [ErrorLog.Entry]
    var backgroundRuntime: BackgroundRuntimeSummary
    var security: Security
    var featureFlags: [String: String]
    var compatibilityMatrixVersion: String
    /// Entered by a person on the Manual Test Checklist page — not CI results.
    var manualTests: ManualTestStore.Export

    @MainActor static func collect(includeErrorText: Bool = false) -> DiagnosticsReport {
        let text: (String) -> String = includeErrorText ? Redactor.redact : Redactor.signature
        let services = AppServices.shared
        let info = Bundle.main.infoDictionary ?? [:]
        #if targetEnvironment(simulator)
        let simulator = true
        #else
        let simulator = false
        #endif
        var system = utsname()
        uname(&system)
        let machine = withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let build = Build(appVersion: services.appVersion, gitCommit: info["RikuganGitCommit"] as? String ?? "unknown",
                          buildDate: info["RikuganBuildDate"] as? String ?? "unknown",
                          device: "\(UIDevice.current.model) (\(machine))", os: "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)",
                          isSimulator: simulator)

        let all = TabRegistry.shared.allTabs
        func count(_ state: TabLifecycleState) -> Int { all.filter { $0.lifecycle == state }.count }
        let windows = TabRegistry.shared.allWindows
        let tabs = Tabs(windows: windows.count, tabs: all.count, active: count(.active), liveBackground: count(.liveBackground),
                        suspended: count(.suspended), restoring: count(.restoring), terminated: count(.terminated),
                        liveWebViews: RikuganWebView.liveCount, registeredWebViews: TabRegistry.shared.liveWebViewCount,
                        groups: windows.reduce(0) { $0 + $1.groups.count })

        let runtime = services.profile.extensions!
        let extensions = runtime.records.map { record -> ExtensionInfo in
            let loaded = runtime.loaded[record.id]
            return ExtensionInfo(id: record.id, name: record.name, version: record.version, enabled: record.enabled,
                                 manifestVersion: loaded?.manifest.manifestVersion ?? 0,
                                 background: loaded?.manifest.backgroundKind,
                                 backgroundState: loaded?.background?.state.rawValue,
                                 backgroundDetail: loaded?.background?.diagnostics,
                                 unsupportedCalls: runtime.unsupportedCalls[record.id] ?? [:],
                                 recentErrors: record.lastErrors.suffix(5).map(text))
        }
        let scripts = services.profile.userscripts.scripts.map {
            ScriptInfo(name: $0.metadata.name, version: $0.metadata.version, enabled: $0.enabled,
                       world: $0.usesPageWorld ? "page" : "isolated", grants: $0.metadata.grants)
        }
        let entries = ChromeAPIMatrix.entries
        let api = APISummary(namespaces: entries.count,
                             supported: entries.filter { $0.level == .supported }.count,
                             partial: entries.filter { $0.level == .partial }.count,
                             unsupported: entries.filter { $0.level == .unsupported }.count,
                             methodsImplemented: entries.reduce(0) { $0 + $1.implemented.count },
                             methodsMissing: entries.reduce(0) { $0 + $1.missing.count })
        let d = runtime.dnrStatus
        let dnr = DNR(probed: d.probed, redirect: d.capabilities.redirect, modifyHeaders: d.capabilities.modifyHeaders,
                      redirectCompiles: d.compiles.redirect, modifyHeadersCompiles: d.compiles.modifyHeaders,
                      convertedRules: d.convertedRules, lists: d.lists, skipped: d.skipped)
        let plugins = Bundle.main.builtInPlugInsURL.flatMap { try? FileManager.default.contentsOfDirectory(atPath: $0.path) } ?? []
        let environment = Environment(
            appGroup: FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.dandibbert.Rikugan") != nil,
            shareExtensionEmbedded: plugins.contains { $0.hasSuffix(".appex") },
            webInspector: services.prefs.webInspectorEnabled,
            profile: services.profile.info.name, profileCount: services.profiles.profiles.count,
            signing: {
                let info = SigningInfo.read()
                return Signing(bundleID: info.bundleID, applicationIdentifier: info.applicationIdentifier, teamID: info.teamID,
                               appGroups: info.appGroups, shareExtensionBundleID: info.shareExtensionBundleID,
                               signedEntitlementKeys: info.signedEntitlements?.keys.sorted() ?? [], profileKind: info.profileKind,
                               profileAppID: info.profileAppID, profileExpires: info.profileExpires, problems: info.problems)
            }())
        let security = Security(rejectedPrivilegedCalls: SecurityLog.shared.totalRejected, recent: Array(SecurityLog.shared.entries.suffix(30)))
        let errors = ErrorLog.shared.entries.map { ErrorLog.Entry(id: $0.id, date: $0.date, source: $0.source, message: text($0.message)) }
        var manual = ManualTestStore.shared.export()
        if !includeErrorText { manual.items = manual.items.map { var item = $0; item.note = item.note.isEmpty ? "" : "（备注未导出）"; return item } }
        else { manual.items = manual.items.map { var item = $0; item.note = Redactor.redact(item.note); return item } }
        var report = DiagnosticsReport(build: build, environment: environment, tabs: tabs, extensions: extensions, userscripts: scripts,
                                 chromeAPI: api, dnr: dnr, errors: errors,
                                 backgroundRuntime: BackgroundRuntimeSummary.collect(), security: security,
                                 featureFlags: featureFlags(services.prefs), compatibilityMatrixVersion: matrixVersion(),
                                 manualTests: manual)
        report.includesErrorText = includeErrorText
        return report
    }

    /// Non-sensitive switches only (no API keys, server URLs, homepage or search templates).
    static func featureFlags(_ p: Preferences) -> [String: String] {
        ["adBlockEnabled": "\(p.adBlockEnabled)", "pageDarkMode": p.pageDarkMode.rawValue, "webFontEnabled": "\(p.webFontEnabled)",
         "mediaSnifferEnabled": "\(p.mediaSnifferEnabled)", "consoleCaptureEnabled": "\(p.consoleCaptureEnabled)",
         "webInspectorEnabled": "\(p.webInspectorEnabled)", "geolocationShim": "\(p.geolocationShim)", "blockPopups": "\(p.blockPopups)",
         "preventAppStoreRedirect": "\(p.preventAppStoreRedirect)", "preventExternalAppRedirect": "\(p.preventExternalAppRedirect)",
         "restoreTabs": "\(p.restoreTabs)", "autofillEnabled": "\(p.autofillEnabled)", "defaultDesktopMode": "\(p.defaultDesktopMode)",
         "translationProvider": p.translationProvider, "maxLiveBackgroundTabs": "\(p.maxLiveBackgroundTabs)",
         "backgroundIdleSeconds": "\(p.backgroundIdleSeconds)", "showDiagnostics": "\(p.showDiagnostics)"]
    }

    /// Content hash of the bundled chrome.* matrix plus the GM matrix size — identifies exactly
    /// which compatibility claims this build ships.
    static func matrixVersion() -> String {
        let data = Bundle.main.url(forResource: "chrome-api-matrix", withExtension: "json").flatMap { try? Data(contentsOf: $0) } ?? Data()
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined().prefix(12)
        return "chrome-api-matrix sha256:\(digest) (\(ChromeAPIMatrix.entries.count) namespaces); GM matrix \(GMCompatibility.table.count) rows"
    }

    func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }
}

struct DiagnosticsView: View {
    @EnvironmentObject private var services: AppServices
    @ObservedObject private var errors = ErrorLog.shared
    @State private var report = DiagnosticsReport.collect()
    @State private var includeErrorText = false
    @State private var signing = SigningInfo.read()
    private let refresh = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        List {
            Section("构建") {
                row("版本", report.build.appVersion)
                row("Git commit", report.build.gitCommit)
                row("构建时间", report.build.buildDate)
                row("设备", report.build.device + (report.build.isSimulator ? "（模拟器）" : ""))
                row("系统", report.build.os)
            }
            Section("环境") {
                row("当前身份", "\(report.environment.profile)（共 \(report.environment.profileCount) 个）")
                row("App Group", report.environment.appGroup ? "可用" : "不可用（未签名或 entitlement 缺失）")
                row("分享扩展", report.environment.shareExtensionEmbedded ? "已嵌入" : "未找到")
                row("网页检查器", report.environment.webInspector ? "开启" : "关闭")
            }
            Section {
                let signing = self.signing
                row("包名", signing.bundleID)
                row("application-identifier", signing.applicationIdentifier ?? "无")
                row("Team", signing.teamID ?? "无")
                row("App Group", signing.appGroups.isEmpty ? "无" : signing.appGroups.joined(separator: ", "))
                row("分享扩展包名", signing.shareExtensionBundleID ?? "未嵌入")
                row("描述文件", [signing.profileName, signing.profileKind].compactMap { $0 }.joined(separator: " · "))
                if let team = signing.profileTeam { row("描述文件团队", team) }
                if let appID = signing.profileAppID { row("描述文件 App ID", appID) }
                if let expires = signing.profileExpires { row("描述文件到期", expires.formatted(date: .abbreviated, time: .omitted)) }
                ForEach(signing.problems, id: \.self) { problem in
                    Label(problem, icon: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
                }
            } header: { Text("签名") } footer: {
                Text(signing.problems.isEmpty ? "签名身份完整。" : "重签名时如果没有把 App ID 换成本 App 的包名，依赖 App 身份的系统功能（文件选择器、更换图标、App Group）会失败。")
            }
            Section("标签页") {
                row("窗口 / 标签页 / 组", "\(report.tabs.windows) / \(report.tabs.tabs) / \(report.tabs.groups)")
                row("活动 / 后台存活", "\(report.tabs.active) / \(report.tabs.liveBackground)")
                row("已挂起 / 恢复中 / 进程终止", "\(report.tabs.suspended) / \(report.tabs.restoring) / \(report.tabs.terminated)")
                row("存活 WKWebView（全部用途）", "\(report.tabs.liveWebViews)")
                row("已注册的标签页 WebView", "\(report.tabs.registeredWebViews)")
            }
            Section {
                row("已安装 / 运行中 / 已挂起（驻留）", "\(report.backgroundRuntime.installedExtensions) / \(report.backgroundRuntime.runningBackgrounds) / \(report.backgroundRuntime.parkedBackgrounds)")
                row("浏览器标签页 WebView / WKWebView 总数", "\(report.backgroundRuntime.liveBrowserWebViews) / \(report.backgroundRuntime.totalWKWebViews)")
                ForEach(report.backgroundRuntime.extensions.filter(\.hasBackground), id: \.id) { ext in
                    Text("\(ext.name)：\(ext.state)\(ext.parked ? "（驻留）" : "") · 唤醒 \(ext.wakeCount) · 冷启动 \(ext.coldStartCount) · 卡住恢复 \(ext.stuckStartRecoveries) · 端口 \(ext.activePorts)")
                        .font(.caption2.monospaced())
                }
                NavigationLink { BackgroundRuntimesView() } label: { Text("后台运行时控制") }
            } header: { Text("扩展后台运行时") } footer: { Text(BackgroundRuntimeSummary.memoryNote) }
            Section("安全") {
                row("被拒绝的特权调用", "\(report.security.rejectedPrivilegedCalls)")
                ForEach(report.security.recent.suffix(5).reversed()) { entry in Text(entry.message).font(.caption2.monospaced()).foregroundStyle(.secondary) }
            }
            Section {
                row("通过 / 失败 / 不适用 / 未测试", "\(report.manualTests.counts["pass"] ?? 0) / \(report.manualTests.counts["fail"] ?? 0) / \(report.manualTests.counts["notApplicable"] ?? 0) / \(report.manualTests.counts["untested"] ?? 0)")
                NavigationLink { ManualTestChecklistView() } label: { Text("人工测试清单") }
            } header: { Text("人工测试（非 CI 结果）") }
            Section("扩展") {
                if report.extensions.isEmpty { Text("未安装扩展").foregroundStyle(.secondary) }
                ForEach(report.extensions, id: \.id) { ext in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(ext.name) \(ext.version)").font(.callout.weight(.medium))
                        Text("MV\(ext.manifestVersion) · \(ext.enabled ? "已启用" : "已停用") · 后台：\(ext.backgroundState ?? "无")").font(.caption)
                        if let detail = ext.backgroundDetail { Text(detail).font(.caption2.monospaced()).foregroundStyle(.secondary) }
                        if !ext.unsupportedCalls.isEmpty {
                            Text("调用了不支持的 API：" + ext.unsupportedCalls.sorted { $0.key < $1.key }.map { "\($0.key)×\($0.value)" }.joined(separator: ", "))
                                .font(.caption2).foregroundStyle(.orange)
                        }
                    }
                }
            }
            Section("用户脚本") {
                if report.userscripts.isEmpty { Text("未安装脚本").foregroundStyle(.secondary) }
                ForEach(Array(report.userscripts.enumerated()), id: \.offset) { _, script in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(script.name) \(script.version)").font(.callout)
                        Text("\(script.enabled ? "已启用" : "已停用") · \(script.world == "page" ? "页面世界" : "隔离世界") · @grant \(script.grants.isEmpty ? "none" : script.grants.joined(separator: " "))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Section("Chrome API / DNR") {
                row("命名空间 ✅/🟡/⛔", "\(report.chromeAPI.supported) / \(report.chromeAPI.partial) / \(report.chromeAPI.unsupported)")
                row("方法 已实现 / 缺失", "\(report.chromeAPI.methodsImplemented) / \(report.chromeAPI.methodsMissing)")
                row("DNR redirect", report.dnr.probed ? (report.dnr.redirect ? "已启用" : (report.dnr.redirectCompiles ? "WebKit 可编译但不执行 → 跳过" : "WebKit 不支持 → 跳过")) : "未探测")
                row("DNR modifyHeaders", report.dnr.probed ? (report.dnr.modifyHeaders ? "已启用" : (report.dnr.modifyHeadersCompiles ? "WebKit 可编译但不执行 → 跳过" : "WebKit 不支持 → 跳过")) : "未探测")
                row("DNR 已转换规则 / 列表", "\(report.dnr.convertedRules) / \(report.dnr.lists)")
                ForEach(report.dnr.skipped.sorted { $0.key < $1.key }, id: \.key) { ext, reasons in
                    Text("\(ext)：跳过 \(reasons.count) 条 — " + Array(Set(reasons)).sorted().prefix(3).joined(separator: "；")).font(.caption2).foregroundStyle(.secondary)
                }
            }
            Section {
                if errors.entries.isEmpty { Text("无").foregroundStyle(.secondary) }
                ForEach(errors.entries.suffix(50).reversed()) { entry in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(entry.date.formatted(date: .omitted, time: .standard)) · \(entry.source)").font(.caption2).foregroundStyle(.secondary)
                        Text(entry.message).font(.caption.monospaced())
                    }
                }
            } header: {
                HStack { Text("最近错误"); Spacer(); Button("清除") { errors.clear() }.font(.caption) }
            }
            Section {
                row("兼容性矩阵版本", report.compatibilityMatrixVersion)
                Toggle("附带错误原文和测试备注", isOn: $includeErrorText)
                NavigationLink {
                    ScrollView {
                        Text((try? String(decoding: DiagnosticsReport.collect(includeErrorText: includeErrorText).json(), as: UTF8.self)) ?? "")
                            .font(.caption.monospaced()).textSelection(.enabled).padding()
                    }
                    .navigationTitle("导出预览").navigationBarTitleDisplayMode(.inline)
                } label: { Text("预览导出内容") }
                Button { export() } label: { Text("导出诊断报告（单个 JSON 文件）") }
            } header: { Text("导出") } footer: {
                Text("""
                包含：构建与 commit、系统与设备型号、标签页与后台运行时计数、扩展和用户脚本的名称 / 版本 / 权限、功能开关、兼容性矩阵版本、DNR 跳过规则摘要、错误类型和出错位置、安全拒绝记录（只含域名）、人工测试状态（人工结果，非 CI）。
                导出程序不读取：密码、Cookie、钥匙串内容、网页与表单内容、脚本源码与 GM 存储值、扩展存储、归档内容。
                错误原文由扩展、脚本或网页产生，可能含有个人信息，默认不导出。打开上面的开关后会附带自动脱敏的原文和测试备注；自动脱敏不能保证完全去除个人信息，请先预览。
                """)
            }
        }
        .navigationTitle("诊断").navigationBarTitleDisplayMode(.inline)
        .onReceive(refresh) { _ in report = DiagnosticsReport.collect() }
    }

    private func row(_ title: String, _ value: String) -> some View {
        LabeledContent(title) { Text(value).font(.callout).multilineTextAlignment(.trailing).textSelection(.enabled) }
    }

    private func export() {
        do {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("Rikugan-diagnostics-\(Int(Date().timeIntervalSince1970)).json")
            try DiagnosticsReport.collect(includeErrorText: includeErrorText).json().write(to: file)
            Presenter.share([file])
        } catch {
            ToastCenter.shared.show("导出失败：\(error.localizedDescription)", symbol: "exclamationmark.triangle")
        }
    }
}
