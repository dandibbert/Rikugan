import Foundation
import SwiftUI
import Combine

/// Runs the ScriptCat-compatible WebDAV script sync (Core/ScriptCatSync.swift) for the active
/// profile: on launch, when the app returns to the foreground, after local script changes and on
/// demand. Configuration and sync records live in the profile directory; the password in the Keychain.
@MainActor final class ScriptSyncService: ObservableObject {
    static let shared = ScriptSyncService()

    @Published private(set) var running = false
    /// What the running sync is doing ("正在读取云端文件 12/95"), for the settings page.
    @Published private(set) var progress: String?
    /// Changes after every run so views reload the stored state.
    @Published private(set) var revision = 0

    private var applying = false
    private var pending: Task<Void, Never>?
    private var lastForegroundRun = Date.distantPast
    private var cancellables: Set<AnyCancellable> = []
    private var storeWatch: AnyCancellable?

    private var profile: ProfileContext { AppServices.shared.profile }

    // MARK: Storage

    private func configURL(_ profile: ProfileContext) -> URL { profile.directory.appendingPathComponent("scriptcat-sync-config.json") }
    private func stateURL(_ profile: ProfileContext) -> URL { profile.directory.appendingPathComponent("scriptcat-sync-state.json") }
    private static func passwordAccount(_ id: UUID) -> String { "scriptSync.webdav." + id.uuidString }

    func config(for profile: ProfileContext? = nil) -> ScriptSyncConfig {
        let target = profile ?? self.profile
        return (try? Data(contentsOf: configURL(target))).flatMap { try? JSONDecoder().decode(ScriptSyncConfig.self, from: $0) } ?? ScriptSyncConfig()
    }
    func saveConfig(_ config: ScriptSyncConfig) {
        write(config, to: configURL(profile))
    }
    func state(for profile: ProfileContext? = nil) -> ScriptSyncState {
        let target = profile ?? self.profile
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        return (try? Data(contentsOf: stateURL(target))).flatMap { try? decoder.decode(ScriptSyncState.self, from: $0) } ?? ScriptSyncState()
    }
    private func saveState(_ state: ScriptSyncState, for profile: ProfileContext) {
        write(state, to: stateURL(profile))
    }
    private func write<T: Encodable>(_ value: T, to url: URL) {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        do { try encoder.encode(value).write(to: url, options: .atomic) }
        catch { ToastCenter.shared.show("无法保存脚本同步设置：\(error.localizedDescription)", symbol: "exclamationmark.triangle") }
    }
    func password(for profile: ProfileContext? = nil) -> String { Secrets.get(Self.passwordAccount((profile ?? self.profile).id)) ?? "" }
    func setPassword(_ value: String) {
        if !Secrets.set(value, for: Self.passwordAccount(profile.id)) {
            ToastCenter.shared.show("钥匙串拒绝保存 WebDAV 密码", symbol: "exclamationmark.triangle")
        }
    }

    /// Edits the stored sync records (exclusions, conflict choices) between runs.
    func editState(_ change: (inout ScriptSyncState) -> Void) -> Bool {
        guard !running else { ToastCenter.shared.show("正在同步，请稍后再试", symbol: "arrow.triangle.2.circlepath"); return false }
        var next = state()
        change(&next)
        saveState(next, for: profile)
        revision += 1
        return true
    }
    func isLocalOnly(_ id: UUID) -> Bool { state().localOnly.contains(id) }
    func setLocalOnly(_ id: UUID, _ value: Bool) {
        _ = editState { if value { $0.localOnly.insert(id) } else { $0.localOnly.remove(id) } }
    }
    func setLocalOnly(_ ids: Set<UUID>, _ value: Bool) {
        _ = editState { if value { $0.localOnly.formUnion(ids) } else { $0.localOnly.subtract(ids) } }
    }

    // MARK: Triggers

    func start() {
        guard cancellables.isEmpty else { return }
        AppServices.shared.profiles.$active
            .sink { [weak self] profile in Task { @MainActor in self?.watch(profile) } }
            .store(in: &cancellables)
        schedule(after: 3)
    }

    /// Local edits, installs, deletions and enable switches start a run a few seconds later.
    private func watch(_ profile: ProfileContext) {
        storeWatch = profile.userscripts.$scripts
            .map { $0.map { "\($0.id)|\($0.enabled)|\($0.source.count)|\($0.updatedAt.timeIntervalSince1970)" } }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in
                guard let self, !self.applying else { return }
                self.schedule(after: 4)
            }
        schedule(after: 3)
    }

    func appBecameActive() {
        guard Date().timeIntervalSince(lastForegroundRun) > 60 else { return }
        schedule(after: 1)
    }

    func schedule(after seconds: Double) {
        let config = config()
        guard config.enabled, config.automatic, !config.url.isEmpty else { return }
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.lastForegroundRun = Date()
            await self.run(manual: false)
        }
    }

    // MARK: Running

    func run(manual: Bool) async {
        if running {
            if !manual { schedule(after: 10) } // changes made during a run are picked up afterwards
            return
        }
        let profile = self.profile
        let config = config(for: profile)
        guard config.enabled, !config.url.isEmpty else {
            if manual { ToastCenter.shared.show("请先开启脚本同步并填写 WebDAV 地址", symbol: "exclamationmark.triangle") }
            return
        }
        running = true
        progress = "正在连接 WebDAV…"
        defer { running = false; progress = nil; revision += 1 }
        var state = state(for: profile)
        let adapter = UserScriptStoreSyncAdapter(store: profile.userscripts) { [weak self] applying in self?.applying = applying }
        do {
            let cloud = try WebDAVClient(address: config.url, username: config.username, password: password(for: profile))
            let engine = ScriptSyncEngine(cloud: cloud, config: config, local: adapter, state: state)
            engine.progress = { [weak self] text in Task { @MainActor in if self?.running == true { self?.progress = text } } }
            do {
                let report = try await engine.run()
                state = engine.state
                if manual || report.changedLocal || !report.conflicts.isEmpty || !report.skipped.isEmpty {
                    ToastCenter.shared.show("脚本同步：" + report.summary, symbol: report.conflicts.isEmpty ? "checkmark.icloud" : "exclamationmark.icloud")
                }
            } catch {
                // Keep what did happen (pushed files, installed scripts) so the next run does not redo it.
                state = engine.state
                throw error
            }
        } catch {
            state.lastError = error.localizedDescription
            if manual { ToastCenter.shared.show("脚本同步失败：" + error.localizedDescription, symbol: "exclamationmark.icloud") }
        }
        saveState(state, for: profile)
    }

    /// Checks address, credentials and that ScriptCat/sync can be created and listed.
    func test(_ config: ScriptSyncConfig, password: String) async -> String {
        do {
            let cloud = try WebDAVClient(address: config.url, username: config.username, password: password)
            try await cloud.prepare()
            let files = try await cloud.list()
            let count = files.filter { $0.name.hasSuffix(".user.js") }.count
            let status = files.contains { $0.name == ScriptSyncFormat.statusFile } ? "，以及脚本猫的状态文件" : ""
            // A stale "wrong password" from an earlier run no longer applies.
            if !running, state().lastError != nil { _ = editState { $0.lastError = nil } }
            return "连接成功：\(cloud.directory.path) 中有 \(count) 个脚本\(status)。"
        } catch { return "连接失败：" + error.localizedDescription }
    }
}

/// The profile's UserScriptStore as the sync engine sees it. Installs go through the same
/// dependency download as a normal install; a replaced script keeps its id, values and enabled state.
@MainActor final class UserScriptStoreSyncAdapter: ScriptSyncLocal {
    let store: UserScriptStore
    let setApplying: (Bool) -> Void
    /// One cache per run: scripts arriving together share their downloads.
    let dependencies = DependencyCache()

    init(store: UserScriptStore, setApplying: @escaping (Bool) -> Void) {
        self.store = store; self.setApplying = setApplying
    }

    func syncScripts() async -> [SyncLocalScript] {
        store.scripts.map {
            SyncLocalScript(id: $0.id, name: $0.metadata.name, namespace: $0.metadata.namespace, source: $0.source, enabled: $0.enabled,
                            updatedAt: $0.updatedAt, downloadURL: $0.metadata.downloadURL ?? $0.sourceURL ?? "", updateURL: $0.metadata.updateURL ?? "")
        }
    }

    func syncInstall(source: String, replacing: UUID?, enabled: Bool?, updatedAt: Date) async throws -> UUID {
        let dependencies = try await UserscriptDependencies.fetch(for: MetadataParser.parse(source).metadata, cache: self.dependencies)
        setApplying(true); defer { setApplying(false) }
        let id: UUID
        if let replacing, store.script(replacing) != nil {
            try store.updateSource(replacing, source: source, dependencies: dependencies)
            id = replacing
        } else {
            id = try store.install(source: source, sourceURL: nil, requires: dependencies.requires, resources: dependencies.resources,
                                   enabled: enabled ?? true).id
        }
        // The cloud file's time, so a later first-time comparison does not see this copy as newer.
        if var script = store.script(id) { script.updatedAt = updatedAt; store.update(script) }
        return id
    }

    func syncPrefetchDependencies(for sources: [String], progress: @escaping (Int, Int) -> Void) async {
        var urls: [URL] = []
        for source in sources {
            let meta = MetadataParser.parse(source).metadata
            guard meta.requires.count <= 30, meta.resources.count <= 30 else { continue }
            urls += (meta.requires + meta.resources.map(\.url)).compactMap { URL(string: $0) }.filter { $0.scheme != nil }
        }
        await dependencies.warm(urls) { done, total in progress(done, total) }
    }

    func syncSetEnabled(_ id: UUID, _ enabled: Bool) async {
        setApplying(true); defer { setApplying(false) }
        store.setEnabled(id, enabled)
    }

    func syncDelete(_ id: UUID) async {
        setApplying(true); defer { setApplying(false) }
        store.delete(id)
    }
}

/// 设置 → 用户脚本 → 脚本同步.
struct ScriptSyncSettingsView: View {
    @ObservedObject private var service = ScriptSyncService.shared
    @EnvironmentObject private var services: AppServices
    @State private var config = ScriptSyncConfig()
    @State private var password = ""
    @State private var syncState = ScriptSyncState()
    @State private var loadedProfile: UUID?
    @State private var testing = false
    @State private var testResult: (ok: Bool, text: String)?
    @State private var confirmReset = false
    @FocusState private var focus: Field?
    private enum Field { case url, user, password }

    var body: some View {
        List {
            Section {
                ScriptSyncStatusCard(config: $config, state: syncState, running: service.running, progress: service.progress,
                                     localCount: services.profile.userscripts.scripts.count, testing: testing, testResult: testResult,
                                     canRun: config.enabled && !config.url.isEmpty, sync: syncNow, test: test)
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)

            Section {
                field("地址", text: $config.url, prompt: "https://dav.jianguoyun.com/dav/", focus: .url)
                    .keyboardType(.URL)
                field("账号", text: $config.username, prompt: "用户名或邮箱", focus: .user)
                HStack(spacing: 12) {
                    Text("密码").frame(width: 44, alignment: .leading)
                    SecureField("密码或应用密码", text: $password)
                        .textContentType(.password)
                        .focused($focus, equals: .password)
                        .submitLabel(.done)
                }
            } header: {
                Text("WebDAV 账号")
            } footer: {
                Text("与脚本猫「设置 → 云同步 → WebDAV」填写相同的地址和账号。脚本与脚本猫共用 ScriptCat/sync 目录（不是备份文件）。密码只存在本机钥匙串。")
            }

            Section {
                OptionRow(icon: "power", color: .green, title: "同步启用 / 停用状态",
                          detail: config.syncStatus ? "在任一设备启用或停用脚本，其他设备跟着变。"
                                                    : "两端各自决定运行哪些脚本，只同步代码。",
                          isOn: $config.syncStatus)
                if !config.syncStatus {
                    OptionRow(icon: "plus.circle", color: .teal, title: "云端新脚本默认启用",
                              detail: "关闭时，从电脑同步来的新脚本在本机先保持停用。", isOn: $config.enableNewScripts)
                }
                OptionRow(icon: "trash", color: .red, title: "同步删除",
                          detail: config.syncDelete ? "一端删除脚本，另一端也删除。"
                                                    : "本机删除只影响本机，云端保留且不再下载回来。",
                          isOn: $config.syncDelete)
                OptionRow(icon: "clock.arrow.circlepath", color: .blue, title: "自动同步",
                          detail: "打开 App、回到前台和修改脚本后自动进行。", isOn: $config.automatic)
            } header: {
                Text("同步方式")
            }

            if !syncState.conflicts.isEmpty {
                Section {
                    ForEach(syncState.conflicts.sorted { $0.key < $1.key }, id: \.key) { uuid, name in
                        VStack(alignment: .leading, spacing: 10) {
                            Label { Text(name).font(.body.weight(.medium)) } icon: {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            }
                            HStack(spacing: 10) {
                                Button("保留本机") { resolve(uuid, "local") }
                                Button("使用云端") { resolve(uuid, "cloud") }
                            }
                            .buttonStyle(.bordered).controlSize(.small)
                        }
                        .padding(.vertical, 4)
                    }
                } header: { Text("需要处理的冲突") } footer: { Text("两端在上次同步后都改了代码，选好保留哪一份后会立即同步。") }
            }

            if !syncState.skippedReasons.isEmpty {
                Section {
                    ForEach(syncState.skippedReasons.sorted { $0.key < $1.key }, id: \.key) { _, reason in
                        Label { Text(reason).font(.subheadline) } icon: {
                            Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
                        }
                    }
                    Button("下次同步时重试") { edit { $0.skipped = [:]; $0.skippedReasons = [:] } }
                } header: { Text("未能安装的云端脚本") } footer: { Text("云端文件不受影响；脚本在其他设备更新后会自动再试。") }
            }

            if !syncState.excludedCloud.isEmpty || !syncState.localOnly.isEmpty {
                Section {
                    if !syncState.localOnly.isEmpty {
                        LabeledContent("不参与同步的本机脚本", value: "\(syncState.localOnly.count)")
                        Button("全部恢复参与同步") { edit { $0.localOnly = [] } }
                    }
                    if !syncState.excludedCloud.isEmpty {
                        LabeledContent("本机不接收的云端脚本", value: "\(syncState.excludedCloud.count)")
                        Button("重新接收这些脚本") { edit { $0.excludedCloud = [] } }
                    }
                } header: { Text("排除") } footer: { Text("单个脚本可在脚本详情里关闭「参与脚本同步」。") }
            }

            Section {
                Button("清除同步记录", role: .destructive) { confirmReset = true }
            } footer: {
                Text("只清除本机记录的对应关系，不删除任何脚本或云端文件。下次同步按名称重新配对，以较新的一端为准。")
            }
        }
        .listStyle(.insetGrouped)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("脚本同步")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: load)
        .onDisappear(perform: persist)
        .onChange(of: config) { persist() }
        // Saved as it is typed, so an automatic run started meanwhile (for example when the app
        // comes back from password autofill) already uses it.
        .onChange(of: password) { persist() }
        .onChange(of: service.revision) { syncState = service.state() }
        .onReceive(NotificationCenter.default.publisher(for: .rikuganProfileDidChange)) { _ in load() }
        .animation(.default, value: config.syncStatus)
        .alert("清除同步记录？", isPresented: $confirmReset) {
            Button("取消", role: .cancel) {}
            Button("清除", role: .destructive) { edit { $0 = ScriptSyncState() } }
        }
    }

    private func field(_ title: String, text: Binding<String>, prompt: String, focus field: Field) -> some View {
        HStack(spacing: 12) {
            Text(title).frame(width: 44, alignment: .leading)
            TextField(title, text: text, prompt: Text(prompt))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focus, equals: field)
        }
    }

    private func load() {
        loadedProfile = services.profile.id
        config = service.config()
        password = service.password()
        syncState = service.state()
    }
    private func persist() {
        guard loadedProfile == services.profile.id else { return }
        service.saveConfig(config)
        if password != service.password() { service.setPassword(password) }
    }
    private func edit(_ change: (inout ScriptSyncState) -> Void) {
        if service.editState(change) { syncState = service.state() }
    }
    private func resolve(_ uuid: String, _ side: String) {
        edit { $0.forced[uuid] = side; $0.conflicts[uuid] = nil }
        Task { await service.run(manual: true) }
    }
    private func syncNow() {
        focus = nil
        persist()
        testResult = nil
        Task { await service.run(manual: true) }
    }
    private func test() {
        focus = nil
        persist()
        testing = true; testResult = nil
        let config = config, password = password
        Task {
            let text = await service.test(config, password: password)
            testResult = (text.hasPrefix("连接成功"), text)
            syncState = service.state()
            testing = false
        }
    }
}

/// The top of the sync page: what state sync is in, the numbers that matter, and the two actions.
private struct ScriptSyncStatusCard: View {
    @Binding var config: ScriptSyncConfig
    let state: ScriptSyncState
    let running: Bool
    let progress: String?
    let localCount: Int
    let testing: Bool
    let testResult: (ok: Bool, text: String)?
    let canRun: Bool
    let sync: () -> Void
    let test: () -> Void

    private enum Mood { case off, idle, running, ok, warning, error }

    private var mood: Mood {
        if !config.enabled { return .off }
        if running { return .running }
        if state.lastError != nil { return .error }
        if !state.conflicts.isEmpty || !state.skippedReasons.isEmpty { return .warning }
        return state.lastSyncAt == nil ? .idle : .ok
    }

    private var color: Color {
        switch mood {
        case .off: return .gray
        case .idle, .running: return .accentColor
        case .ok: return .green
        case .warning: return .orange
        case .error: return .red
        }
    }

    private var symbol: String {
        switch mood {
        case .off: return "icloud.slash"
        case .idle, .running: return "arrow.triangle.2.circlepath"
        case .ok: return "checkmark.icloud"
        case .warning: return "exclamationmark.icloud"
        case .error: return "xmark.icloud"
        }
    }

    private var title: String {
        switch mood {
        case .off: return "脚本同步已关闭"
        case .idle: return config.url.isEmpty ? "尚未设置" : "尚未同步"
        case .running: return "正在同步"
        case .ok: return "已同步"
        case .warning: return state.conflicts.isEmpty ? "部分脚本未能安装" : "有 \(state.conflicts.count) 个冲突待处理"
        case .error: return "同步失败"
        }
    }

    private var subtitle: String {
        switch mood {
        case .off: return "打开后与脚本猫通过 WebDAV 同步脚本"
        case .idle: return config.url.isEmpty ? "在下方填写 WebDAV 账号" : "点「立即同步」开始第一次同步"
        case .running: return progress ?? "准备中…"
        case .error: return state.lastError ?? ""
        case .ok, .warning:
            let time = state.lastSyncAt.map { "上次同步 " + $0.formatted(.relative(presentation: .named)) } ?? ""
            return [time, state.lastSummary ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        }
    }

    /// "正在读取云端文件 12/95" → 12/95.
    private var fraction: Double? {
        guard running, let progress, let match = progress.firstMatch(of: #/(\d+)/(\d+)/#),
              let done = Double(match.1), let total = Double(match.2), total > 0 else { return nil }
        return min(done / total, 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(LinearGradient(colors: [color, color.opacity(0.72)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    Image(systemName: symbol)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.white)
                        .rotationEffect(.degrees(running ? 360 : 0))
                        .animation(running ? .linear(duration: 1.2).repeatForever(autoreverses: false) : .default, value: running)
                }
                .frame(width: 52, height: 52)

                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.title3.weight(.semibold))
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(mood == .error ? Color.red : Color.secondary)
                        .lineLimit(3)
                        .textSelection(.enabled)
                        .contentTransition(.numericText())
                }
                Spacer(minLength: 0)
                Toggle("启用脚本同步", isOn: $config.enabled).labelsHidden()
            }

            if let fraction {
                ProgressView(value: fraction)
                    .progressViewStyle(.linear)
                    .tint(color)
                    .animation(.easeOut(duration: 0.25), value: fraction)
            }

            HStack(spacing: 0) {
                stat("\(state.links.count)", "已关联")
                Divider().frame(height: 30)
                stat("\(localCount)", "本机脚本")
                Divider().frame(height: 30)
                stat("\(state.localOnly.count + state.excludedCloud.count)", "已排除")
            }
            .padding(.vertical, 10)
            .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            HStack(spacing: 10) {
                Button(action: sync) {
                    Label(running ? "同步中…" : "立即同步", systemImage: "arrow.triangle.2.circlepath")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(running || !canRun)

                Button(action: test) {
                    Group {
                        if testing { ProgressView() } else { Text("测试连接") }
                    }
                    .frame(minWidth: 72)
                }
                .buttonStyle(.bordered)
                .disabled(testing || config.url.isEmpty)
            }
            .controlSize(.large)

            if let testResult {
                Label {
                    Text(testResult.text).font(.footnote).textSelection(.enabled)
                } icon: {
                    Image(systemName: testResult.ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                        .foregroundStyle(testResult.ok ? .green : .red)
                }
                .transition(.opacity)
            }
        }
        .padding(18)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .animation(.default, value: running)
        .animation(.default, value: testResult?.text)
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.title3.weight(.semibold)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

/// A switch with a coloured icon tile and a one-line explanation, instead of a long section footer.
private struct OptionRow: View {
    let icon: String
    let color: Color
    let title: String
    let detail: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(color.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.vertical, 2)
    }
}
