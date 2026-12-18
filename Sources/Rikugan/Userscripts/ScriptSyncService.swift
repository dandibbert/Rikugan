import Foundation
import SwiftUI
import Combine

/// Runs the ScriptCat-compatible WebDAV script sync (Core/ScriptCatSync.swift) for the active
/// profile: on launch, when the app returns to the foreground, after local script changes and on
/// demand. Configuration and sync records live in the profile directory; the password in the Keychain.
@MainActor final class ScriptSyncService: ObservableObject {
    static let shared = ScriptSyncService()

    @Published private(set) var running = false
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
        defer { running = false; revision += 1 }
        var state = state(for: profile)
        let adapter = UserScriptStoreSyncAdapter(store: profile.userscripts) { [weak self] applying in self?.applying = applying }
        do {
            let cloud = try WebDAVClient(address: config.url, username: config.username, password: password(for: profile))
            let engine = ScriptSyncEngine(cloud: cloud, config: config, local: adapter, state: state)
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
            return "连接成功：\(cloud.directory.path) 中有 \(count) 个脚本\(status)。"
        } catch { return "连接失败：" + error.localizedDescription }
    }
}

/// The profile's UserScriptStore as the sync engine sees it. Installs go through the same
/// dependency download as a normal install; a replaced script keeps its id, values and enabled state.
@MainActor final class UserScriptStoreSyncAdapter: ScriptSyncLocal {
    let store: UserScriptStore
    let setApplying: (Bool) -> Void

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
        let dependencies = try await UserscriptDependencies.fetch(for: MetadataParser.parse(source).metadata)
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
    @State private var testResult: String?
    @State private var confirmReset = false

    var body: some View {
        Form {
            Section {
                Toggle("启用脚本同步", isOn: $config.enabled)
                TextField("WebDAV 地址", text: $config.url, prompt: Text("https://dav.jianguoyun.com/dav/"))
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                TextField("用户名", text: $config.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("密码 / 应用密码", text: $password)
            } header: { Text("WebDAV") } footer: {
                Text("填写与脚本猫「设置 → 云同步 → WebDAV」相同的地址和账号。脚本放在其下的 ScriptCat/sync 目录，与脚本猫的「脚本同步」共用，不是备份文件。密码只保存在本机钥匙串。")
            }
            Section {
                Toggle("同步删除", isOn: $config.syncDelete)
                Toggle("同步启用 / 停用状态", isOn: $config.syncStatus)
                if !config.syncStatus { Toggle("从云端新增的脚本默认启用", isOn: $config.enableNewScripts) }
                Toggle("自动同步", isOn: $config.automatic)
            } header: { Text("选项") } footer: {
                Text(config.syncStatus
                     ? "与脚本猫的「同步脚本状态」一致：在任一设备启用或停用脚本，其他设备跟着变。"
                     : "只同步脚本代码：本机的启用 / 停用不上传，也不会被电脑上的状态覆盖，云端的 scriptcat-sync.json 保持原样。适合手机和电脑运行不同脚本。")
                + Text("\n关闭「同步删除」时，本机删除的脚本只从本机移除，云端保留，之后也不会再下载回来。自动同步在打开 App、回到前台和修改脚本后进行。")
            }
            Section {
                Button { test() } label: { HStack { Text("测试连接"); Spacer(); if testing { ProgressView() } } }
                    .disabled(testing || config.url.isEmpty)
                Button {
                    persist(); Task { await service.run(manual: true) }
                } label: { HStack { Text("立即同步"); Spacer(); if service.running { ProgressView() } } }
                    .disabled(service.running || !config.enabled || config.url.isEmpty)
                if let testResult { Text(testResult).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled) }
            }
            Section("状态") {
                LabeledContent("上次同步", value: syncState.lastSyncAt.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "从未")
                if let summary = syncState.lastSummary { LabeledContent("结果", value: summary) }
                LabeledContent("已关联脚本", value: "\(syncState.links.count)")
                if let error = syncState.lastError { Text(error).font(.footnote).foregroundStyle(.red).textSelection(.enabled) }
            }
            if !syncState.conflicts.isEmpty {
                Section {
                    ForEach(syncState.conflicts.sorted { $0.key < $1.key }, id: \.key) { uuid, name in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(name).font(.headline)
                            HStack {
                                Button("保留本机") { resolve(uuid, "local") }.buttonStyle(.bordered)
                                Button("使用云端") { resolve(uuid, "cloud") }.buttonStyle(.bordered)
                            }
                        }
                    }
                } header: { Text("冲突") } footer: { Text("两端在上次同步后都修改了代码。选择保留哪一份后立即同步。") }
            }
            if !syncState.skippedReasons.isEmpty {
                Section {
                    ForEach(syncState.skippedReasons.sorted { $0.key < $1.key }, id: \.key) { _, reason in Text(reason).font(.footnote) }
                    Button("下次同步时重试") { edit { $0.skipped = [:]; $0.skippedReasons = [:] } }
                } header: { Text("未能安装的云端脚本") } footer: { Text("云端文件不受影响；脚本在其他设备更新后会自动再试。") }
            }
            if !syncState.excludedCloud.isEmpty || !syncState.localOnly.isEmpty {
                Section {
                    if !syncState.excludedCloud.isEmpty {
                        LabeledContent("本机不接收的云端脚本", value: "\(syncState.excludedCloud.count)")
                        Button("重新接收这些脚本") { edit { $0.excludedCloud = [] } }
                    }
                    if !syncState.localOnly.isEmpty {
                        LabeledContent("不参与同步的本机脚本", value: "\(syncState.localOnly.count)")
                        Button("全部恢复参与同步") { edit { $0.localOnly = [] } }
                    }
                } header: { Text("排除") } footer: { Text("单个脚本可在脚本详情中关闭「参与脚本同步」。") }
            }
            Section {
                Button("清除同步记录", role: .destructive) { confirmReset = true }
            } footer: { Text("只清除本机记录的对应关系，不删除任何脚本或云端文件。下次同步按名称重新配对，以较新的一端为准。") }
        }
        .navigationTitle("脚本同步")
        .onAppear(perform: load)
        .onDisappear(perform: persist)
        .onChange(of: config) { persist() }
        .onChange(of: service.revision) { syncState = service.state() }
        .onReceive(NotificationCenter.default.publisher(for: .rikuganProfileDidChange)) { _ in load() }
        .alert("清除同步记录？", isPresented: $confirmReset) {
            Button("取消", role: .cancel) {}
            Button("清除", role: .destructive) { edit { $0 = ScriptSyncState() } }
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
    private func test() {
        persist()
        testing = true; testResult = nil
        let config = config, password = password
        Task {
            testResult = await service.test(config, password: password)
            testing = false
        }
    }
}
