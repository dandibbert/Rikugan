#if DEBUG
import SwiftUI

/// `-RikuganDesignPreview <screen>` (Debug builds only): opens one settings screen with sample
/// data so CI can screenshot it (BrowserUITests.testDesignScreenshots). `-RikuganDesignDark`
/// renders it in dark mode.
@MainActor enum DesignPreview {
    static var screen: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-RikuganDesignPreview"), index + 1 < args.count else { return nil }
        return args[index + 1]
    }
    static var dark: Bool { ProcessInfo.processInfo.arguments.contains("-RikuganDesignDark") }

    static let samples: [(name: String, description: String, match: String, enabled: Bool)] = [
        ("AO3 全文翻译 + 总结", "AO3 作品页整章翻译并生成摘要", "https://archiveofourown.org/*", true),
        ("通用悬浮导航脚本 (AI 增强版)", "页面右侧悬浮回到顶部、下一页、目录", "*://*/*", false),
        ("ChatGPT · Fish Audio 朗读", "用 Fish Audio 朗读 ChatGPT 回复", "https://chatgpt.com/*", true),
        ("ChatGPT 防自动跳转", "阻止 ChatGPT 自动切换到新对话", "https://chatgpt.com/*", true),
        ("gemini-chatgpt-ui", "把 Gemini 界面改成 ChatGPT 风格", "https://gemini.google.com/*", false),
        ("Abema 区域限制", "解除 Abema 的地区播放限制", "https://abema.tv/*", false),
        ("Advanced String Replacer", "按规则替换任意网页上的文字", "*://*/*", false),
        ("Pagetual", "自动翻页：滚动到底部时加载下一页", "*://*/*", true),
        ("bv2av", "把 B 站 BV 号链接转换为 av 号", "*://*.bilibili.com/*", false),
        ("Make Bilibili Great Than Ever Before", "B 站界面增强与净化", "https://www.bilibili.com/*", true),
        ("知乎增强", "屏蔽登录弹窗、展开全文、净化首页", "https://www.zhihu.com/*", true),
        ("Picviewer CE+", "图片放大查看、批量查看与下载", "*://*/*", false),
        ("YouTube 双语字幕", "", "https://www.youtube.com/*", true),
        ("GitHub 中文化", "GitHub 界面翻译为中文", "https://github.com/*", false),
    ]

    /// `-RikuganInterface slant|classic` picks the interface for a UI test, so a test never
    /// depends on what an earlier one left in the settings.
    static func applyInterface() {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-RikuganInterface"), index + 1 < args.count, let style = InterfaceStyle(rawValue: args[index + 1]) else { return }
        AppServices.shared.prefs.interfaceStyle = style
    }

    /// `-RikuganPanelSample`: a script for example.com whose first command shows its state in its
    /// own title, the way real scripts do (unregister, register again).
    static func seedPanelSample() {
        guard ProcessInfo.processInfo.arguments.contains("-RikuganPanelSample") else { return }
        AppServices.shared.prefs.panelLayout = .default
        let store = AppServices.shared.profile.userscripts
        guard !store.scripts.contains(where: { $0.name == "网页小工具" }) else { return }
        let source = """
        // ==UserScript==
        // @name         网页小工具
        // @namespace    https://rikugan.local/panel
        // @version      1.0
        // @match        *://example.com/*
        // @grant        GM_registerMenuCommand
        // @grant        GM_unregisterMenuCommand
        // ==/UserScript==
        let on = false, id;
        function show() {
          id = GM_registerMenuCommand(on ? "自动翻页：开" : "自动翻页：关", () => { GM_unregisterMenuCommand(id); on = !on; show(); });
        }
        show();
        GM_registerMenuCommand("跳到下一章", () => {});
        GM_registerMenuCommand("打开脚本设置", () => {});
        """
        _ = try? store.install(source: source, sourceURL: nil, requires: [:], resources: [:], enabled: true)
        let other = source.components(separatedBy: "\n").prefix(8).joined(separator: "\n").replacingOccurrences(of: "网页小工具", with: "图片放大").replacingOccurrences(of: "/panel", with: "/zoom")
        _ = try? store.install(source: other, sourceURL: nil, requires: [:], resources: [:], enabled: false)
    }

    static func seedIfNeeded() {
        guard screen != nil else { return }
        let store = AppServices.shared.profile.userscripts
        if store.scripts.isEmpty {
            for (index, sample) in samples.enumerated() {
                var lines = ["// ==UserScript==", "// @name         \(sample.name)",
                             "// @namespace    https://rikugan.local/preview/\(index)", "// @version      1.\(index).0"]
                if !sample.description.isEmpty { lines.append("// @description  \(sample.description)") }
                lines += ["// @match        \(sample.match)", "// @grant        none", "// ==/UserScript=="]
                let source = lines.joined(separator: "\n")
                _ = try? store.install(source: source, sourceURL: nil, requires: [:], resources: [:], enabled: sample.enabled)
            }
        }
        let sync = ScriptSyncService.shared
        var config = ScriptSyncConfig()
        config.enabled = true
        config.url = "https://dav.jianguoyun.com/dav/"
        config.username = "preview@example.com"
        config.automatic = false
        sync.saveConfig(config)
        let ids = store.scripts.map(\.id)
        _ = sync.editState { state in
            state = ScriptSyncState()
            for (index, id) in ids.enumerated() where index != 1 { state.links["preview-\(index)"] = id }
            if let id = ids.dropFirst().first { state.localOnly = [id] }
            state.lastSyncAt = Date().addingTimeInterval(-180)
            state.lastSummary = "拉取 2 个，推送 1 个"
        }
    }

    static let conflictLocal = """
    // ==UserScript==
    // @name         AO3 全文翻译 + 总结
    // @version      2.3.1
    // @match        https://archiveofourown.org/works/*
    // @grant        GM_xmlhttpRequest
    // ==/UserScript==

    const MAX_CHARS = 6000;
    const MODEL = "gpt-4o-mini";

    async function translate(chapter) {
      const parts = split(chapter, 4000);
      const out = [];
      for (const part of parts) out.push(await ask(part));
      return out.join("\\n");
    }

    function summary(text) {
      return ask(`总结：${text}`);
    }
    """

    static let conflictCloud = """
    // ==UserScript==
    // @name         AO3 全文翻译 + 总结
    // @version      2.3.1
    // @match        https://archiveofourown.org/*
    // @grant        GM_xmlhttpRequest
    // ==/UserScript==

    const MAX_CHARS = 6000;
    const MODEL = "gpt-4.1-mini";
    const TIMEOUT = 45_000;

    async function translate(chapter) {
      const parts = split(chapter, MAX_CHARS);
      if (!parts.length) return "";
      const out = [];
      for (const part of parts) out.push(await ask(part));
      return out.join("\\n");
    }

    function summary(text) {
      return ask(`用三句话总结：${text}`, {
        timeout: TIMEOUT,
      });
    }
    """
}

struct DesignPreviewRoot: View {
    let screen: String
    @EnvironmentObject private var services: AppServices
    @State private var importKind: BrowserView.ImportKind?

    var body: some View {
        NavigationStack {
            switch screen {
            case "sync": ScriptSyncSettingsView()
            case "conflict":
                ConflictResolveView(version: .init(
                    uuid: "preview", name: "AO3 全文翻译 + 总结",
                    local: DesignPreview.conflictLocal, localDate: Date().addingTimeInterval(-12 * 3600),
                    cloud: DesignPreview.conflictCloud, cloudDate: Date().addingTimeInterval(-1800),
                    diff: LineDiff.diff(old: DesignPreview.conflictLocal, new: DesignPreview.conflictCloud)))
            default: UserscriptManagerView(importKind: $importKind)
            }
        }
        .tint(Theme.color)
        .preferredColorScheme(DesignPreview.dark ? .dark : nil)
        .environmentObject(services.profile)
        .environmentObject(services.profile.userscripts)
        .environmentObject(UserscriptInstallCoordinator.shared)
        .environmentObject(ToastCenter.shared)
        .onAppear { Theme.applyToWindows() }
    }
}
#endif
