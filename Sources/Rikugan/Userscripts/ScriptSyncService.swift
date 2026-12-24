import Foundation
import SwiftUI
import Combine

/// Runs the ScriptCat-compatible WebDAV script sync (Core/ScriptCatSync.swift) for the active
/// profile: on launch and when the app returns to the foreground (at most as often as
/// ScriptSyncFrequency allows), a few seconds after local script changes, and on demand. Configuration and sync records live in the profile directory; the password in the Keychain.
@MainActor final class ScriptSyncService: ObservableObject {
    static let shared = ScriptSyncService()

    @Published private(set) var running = false
    /// What the running sync is doing ("正在读取云端文件 12/95"), for the settings page.
    @Published private(set) var progress: String?
    /// Changes after every run so views reload the stored state.
    @Published private(set) var revision = 0

    private var applying = false
    private var pending: Task<Void, Never>?
    private var lastAttempt = Date.distantPast
    /// Counts local script changes, so one made during a run is not marked as synced by it.
    private var changes = 0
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
    }

    /// Local changes that no successful run has covered yet. Survives a relaunch.
    private func unsyncedKey(_ profile: ProfileContext) -> String { "rikugan.scriptSync.unsynced." + profile.id.uuidString }
    private func setUnsynced(_ value: Bool, _ profile: ProfileContext) { UserDefaults.standard.set(value, forKey: unsyncedKey(profile)) }

    /// Local edits, installs, deletions and enable switches start a run a few seconds later.
    private func watch(_ profile: ProfileContext) {
        storeWatch = profile.userscripts.$scripts
            .map { $0.map { "\($0.id)|\($0.enabled)|\($0.source.count)|\($0.updatedAt.timeIntervalSince1970)" } }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self, weak profile] _ in
                guard let self, let profile, !self.applying else { return }
                self.changes += 1
                self.setUnsynced(true, profile)
                self.schedule(after: 4)
            }
        pending?.cancel()
        lastAttempt = .distantPast
        scheduleIfDue(after: 3)
    }

    func appBecameActive() { scheduleIfDue(after: 1) }

    private func scheduleIfDue(after seconds: Double) {
        let config = config()
        guard config.enabled, config.automatic else { return } // skip reading the records when off
        if config.isDue(lastSync: state().lastSyncAt, lastAttempt: lastAttempt, unsynced: UserDefaults.standard.bool(forKey: unsyncedKey(profile))) {
            schedule(after: seconds)
        }
    }

    func schedule(after seconds: Double) {
        let config = config()
        guard config.enabled, config.automatic, !config.url.isEmpty else { return }
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled, let self, self.config().automatic else { return }
            self.lastAttempt = Date()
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
        let seen = changes
        let adapter = UserScriptStoreSyncAdapter(store: profile.userscripts) { [weak self] applying in self?.applying = applying }
        do {
            let cloud = try WebDAVClient(address: config.url, username: config.username, password: password(for: profile))
            let engine = ScriptSyncEngine(cloud: cloud, config: config, local: adapter, state: state)
            engine.progress = { [weak self] text in Task { @MainActor in if self?.running == true { self?.progress = text } } }
            do {
                let report = try await engine.run()
                state = engine.state
                if seen == changes { setUnsynced(false, profile) }
                // An automatic run mentions the same unresolved conflict or skipped script only once.
                let news = state.announceProblems()
                if manual || report.changedLocal || news {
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

    enum Connection: Equatable {
        case ok(scripts: Int)
        case failed(String)
    }

    /// Checks address, credentials and that ScriptCat/sync can be created and listed.
    func checkConnection(_ config: ScriptSyncConfig, password: String) async -> Connection {
        do {
            let cloud = try WebDAVClient(address: config.url, username: config.username, password: password)
            try await cloud.prepare()
            let files = try await cloud.list()
            // A stale "wrong password" from an earlier run no longer applies.
            if !running, state().lastError != nil { _ = editState { $0.lastError = nil } }
            return .ok(scripts: files.filter { $0.name.hasSuffix(".user.js") }.count)
        } catch {
            var message = error.localizedDescription
            if case WebDAVError.status(401, _)? = error as? WebDAVError,
               config.url.localizedCaseInsensitiveContains("jianguoyun") {
                message += "坚果云需要使用「第三方应用密码」，不是登录密码。"
            }
            return .failed(message)
        }
    }

    /// Both versions of every conflicting script, for the conflict page.
    struct ConflictVersion: Identifiable {
        let uuid: String
        let name: String
        let local: String
        let localDate: Date
        let cloud: String
        let cloudDate: Date?
        let diff: LineDiff.Result
        var id: String { uuid }
        var cloudIsNewer: Bool { (cloudDate ?? .distantPast) > localDate }
    }

    func conflictVersions() async throws -> [ConflictVersion] {
        let profile = self.profile
        let config = config(for: profile), state = state(for: profile)
        guard !state.conflicts.isEmpty else { return [] }
        let cloud = try WebDAVClient(address: config.url, username: config.username, password: password(for: profile))
        let listing = Dictionary(try await cloud.list().map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        var result: [ConflictVersion] = []
        for (uuid, name) in state.conflicts.sorted(by: { $0.value.localizedStandardCompare($1.value) == .orderedAscending }) {
            guard let id = state.links[uuid], let script = profile.userscripts.script(id) else { continue }
            let file = uuid + ".user.js"
            let code = try await cloud.read(file)
            let diff = await Task.detached(priority: .userInitiated) { LineDiff.diff(old: script.source, new: code) }.value
            result.append(ConflictVersion(uuid: uuid, name: name, local: script.source, localDate: script.updatedAt,
                                          cloud: code, cloudDate: listing[file]?.modified, diff: diff))
        }
        return result
    }

    /// Keeps one side of a conflict and syncs straight away.
    func resolve(_ uuid: String, keepLocal: Bool) {
        guard editState({ $0.forced[uuid] = keepLocal ? "local" : "cloud"; $0.conflicts[uuid] = nil }) else { return }
        Task { await run(manual: true) }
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
    @State private var connection: ConnectionState = .idle
    @State private var conflicts: [ScriptSyncService.ConflictVersion] = []
    @State private var conflictError: String?
    @State private var confirmReset = false
    @FocusState private var focus: Field?

    private enum Field { case url, user, password }
    enum ConnectionState: Equatable { case idle, checking, ok(Int), failed(String) }

    /// Changing any of these re-checks the connection (after a short pause while typing).
    private var credentials: String { [config.url, config.username, password].joined(separator: "\n") }

    var body: some View {
        List {
            Section {
                SyncStatusRow(enabled: config.enabled, configured: !config.url.isEmpty, state: syncState,
                              running: service.running, progress: service.progress, sync: syncNow)
            }

            if !syncState.conflicts.isEmpty {
                Section {
                    ForEach(syncState.conflicts.sorted { $0.value.localizedStandardCompare($1.value) == .orderedAscending }, id: \.key) { uuid, name in
                        if let version = conflicts.first(where: { $0.uuid == uuid }) {
                            NavigationLink { ConflictResolveView(version: version) } label: { ConflictRow(name: name, version: version) }
                        } else {
                            ConflictRow(name: name, version: nil, failed: conflictError != nil)
                        }
                    }
                } header: {
                    Text("冲突 · 两端都改过代码，点开查看差异")
                } footer: {
                    if let conflictError { Text("无法读取云端版本：" + conflictError).foregroundStyle(.red) }
                }
            }

            Section {
                Toggle("脚本同步", isOn: $config.enabled).tint(.green)
                field("地址", text: $config.url, prompt: "https://dav.jianguoyun.com/dav/", focus: .url)
                    .keyboardType(.URL)
                field("账号", text: $config.username, prompt: "用户名或邮箱", focus: .user)
                HStack(spacing: 12) {
                    Text("密码").frame(width: 44, alignment: .leading)
                    SecureField("密码", text: $password, prompt: Text("密码或应用密码"))
                        .textContentType(.password)
                        .focused($focus, equals: .password)
                }
                if !config.url.isEmpty { connectionRow }
            } header: {
                Text("WebDAV")
            } footer: {
                if case .failed(let message) = connection {
                    Text(message).foregroundStyle(.red)
                } else {
                    Text("与脚本猫「云同步 → WebDAV」填写相同账号，共用 ScriptCat/sync 目录。")
                }
            }

            Section("同步方式") {
                option("同步启用状态", detail: "关闭后手机和电脑各自决定运行哪些脚本", isOn: $config.syncStatus)
                if !config.syncStatus {
                    option("新脚本默认启用", detail: "从电脑同步来的新脚本", isOn: $config.enableNewScripts)
                }
                option("同步删除", detail: config.syncDelete ? "一端删除，另一端也删除" : "本机删除只影响本机，云端保留",
                       isOn: $config.syncDelete)
            }

            Section {
                Picker("自动同步频率", selection: $config.frequency) {
                    ForEach(ScriptSyncFrequency.allCases) { Text($0.title).tag($0) }
                }
                .accessibilityIdentifier("syncFrequency")
            } footer: {
                Text(config.automatic ? "到时间后，在打开或回到 App 时同步。安装、修改、删除或开关脚本后仍会在几秒内同步，不受频率限制。"
                                      : "只在点「立即同步」时同步，修改脚本后也不会自动上传。")
            }

            Section("概况") {
                LabeledContent("已关联", value: "\(syncState.links.count)")
                NavigationLink { SyncExclusionsView() } label: {
                    LabeledContent("不参与同步", value: "\(syncState.localOnly.count + syncState.excludedCloud.count)")
                }
            }

            if !syncState.skippedReasons.isEmpty {
                Section {
                    ForEach(syncState.skippedReasons.sorted { $0.key < $1.key }, id: \.key) { _, reason in
                        Text(reason).font(.subheadline)
                    }
                } header: {
                    HStack {
                        Text("未能安装的云端脚本")
                        Spacer()
                        Button("重试") { edit { $0.skipped = [:]; $0.skippedReasons = [:] }; syncNow() }
                            .font(.footnote.weight(.semibold))
                            .textCase(nil)
                    }
                } footer: {
                    Text("云端文件不受影响；脚本在其他设备更新后会自动再试。")
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollDismissesKeyboard(.interactively)
        .pageTitle("脚本同步")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button(role: .destructive) { confirmReset = true } label: { Label("清除同步记录", icon: "arrow.counterclockwise") }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("更多")
            }
        }
        .onAppear(perform: load)
        .onDisappear(perform: persist)
        .onChange(of: config) { persist() }
        // Saved as it is typed, so an automatic run started meanwhile already uses it.
        .onChange(of: password) { persist() }
        .onChange(of: service.revision) { syncState = service.state() }
        .onReceive(NotificationCenter.default.publisher(for: .rikuganProfileDidChange)) { _ in load() }
        .task(id: credentials) { await checkConnection(debounce: connection != .idle) }
        .task(id: syncState.conflicts.keys.sorted()) { await loadConflicts() }
        .animation(.default, value: config.syncStatus)
        .animation(.default, value: connection)
        .alert("清除同步记录？", isPresented: $confirmReset) {
            Button("取消", role: .cancel) {}
            Button("清除", role: .destructive) { edit { $0 = ScriptSyncState() } }
        } message: {
            Text("只清除本机记录的对应关系，不删除任何脚本或云端文件。下次同步按名称重新配对，以较新的一端为准。")
        }
    }

    @ViewBuilder private var connectionRow: some View {
        HStack(spacing: 8) {
            switch connection {
            case .idle, .checking:
                ProgressView().controlSize(.small)
                Text("正在检查连接…").foregroundStyle(.secondary)
            case .ok(let count):
                Circle().fill(.green).frame(width: 8, height: 8)
                Text("已连接 · 云端 \(count) 个脚本").foregroundStyle(.secondary)
            case .failed:
                Circle().fill(.red).frame(width: 8, height: 8)
                Text("无法连接").foregroundStyle(.red)
                Spacer()
                Button("重试") { Task { await checkConnection(debounce: false) } }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                    .fontWeight(.semibold)
            }
        }
        .font(.subheadline)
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

    private func option(_ title: String, detail: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .tint(.green)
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
    private func syncNow() {
        focus = nil
        persist()
        Task { await service.run(manual: true) }
    }

    private func checkConnection(debounce: Bool) async {
        guard !config.url.isEmpty else { connection = .idle; return }
        if debounce {
            try? await Task.sleep(nanoseconds: 800_000_000)
            if Task.isCancelled { return }
        }
        connection = .checking
        let result = await service.checkConnection(config, password: password)
        if Task.isCancelled { return }
        switch result {
        case .ok(let count): connection = .ok(count); syncState = service.state()
        case .failed(let message): connection = .failed(message)
        }
    }

    private func loadConflicts() async {
        guard !syncState.conflicts.isEmpty else { conflicts = []; return }
        do {
            conflicts = try await service.conflictVersions()
            conflictError = nil
        } catch {
            conflictError = error.localizedDescription
        }
    }
}

/// State of the last sync and the sync action, at the top of the page.
private struct SyncStatusRow: View {
    let enabled: Bool
    let configured: Bool
    let state: ScriptSyncState
    let running: Bool
    let progress: String?
    let sync: () -> Void

    private enum Mood { case off, idle, running, ok, warning, error }

    private var mood: Mood {
        if !enabled { return .off }
        if running { return .running }
        if state.lastError != nil { return .error }
        if !state.conflicts.isEmpty || !state.skippedReasons.isEmpty { return .warning }
        return state.lastSyncAt == nil ? .idle : .ok
    }

    private var title: String {
        switch mood {
        case .off: return "脚本同步已关闭"
        case .idle: return configured ? "尚未同步" : "尚未设置"
        case .running: return "正在同步"
        case .ok: return "已同步"
        case .warning: return state.conflicts.isEmpty ? "\(state.skippedReasons.count) 个脚本未能安装" : "\(state.conflicts.count) 个冲突待处理"
        case .error: return "同步失败"
        }
    }

    private var subtitle: String {
        let time = state.lastSyncAt.map { $0.formatted(.relative(presentation: .named)) }
        switch mood {
        case .off: return "在下方打开后与脚本猫同步"
        case .idle: return configured ? "轻点「同步」开始第一次同步" : "在下方填写 WebDAV 账号"
        case .running: return progress ?? "正在连接…"
        case .error: return state.lastError ?? ""
        case .ok: return [time, state.lastSummary].compactMap { $0 }.joined(separator: " · ")
        case .warning:
            let others = max(0, state.links.count - state.conflicts.count)
            return ["其余 \(others) 个已同步", time].compactMap { $0 }.joined(separator: " · ")
        }
    }

    /// "读取云端文件 12/95" → 12/95.
    private var fraction: Double? {
        guard running, let progress, let match = progress.firstMatch(of: #/(\d+)\s*/\s*(\d+)/#),
              let done = Double(match.1), let total = Double(match.2), total > 0 else { return nil }
        return min(done / total, 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                icon
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.semibold))
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(mood == .error ? Color.red : Color.secondary)
                        .lineLimit(mood == .error ? 3 : 1)
                        .minimumScaleFactor(0.85)
                }
                Spacer(minLength: 8)
                syncButton
            }
            if let fraction {
                ProgressView(value: fraction)
                    .animation(.easeOut(duration: 0.25), value: fraction)
            }
        }
        .padding(.vertical, 6)
        .animation(.default, value: running)
    }

    @ViewBuilder private var icon: some View {
        let (symbol, color): (String, Color) = {
            switch mood {
            case .off: return ("icloud.slash", Color(.systemGray3))
            case .idle: return ("icloud", Color(.systemGray3))
            case .running: return ("arrow.triangle.2.circlepath", .accentColor)
            case .ok: return ("checkmark", .green)
            case .warning: return ("exclamationmark", .orange)
            case .error: return ("xmark", .red)
            }
        }()
        Image(systemName: symbol)
            .font(.system(size: 14, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 30, height: 30)
            .background(mood == .running ? AnyShapeStyle(.tint) : AnyShapeStyle(color), in: Circle())
    }

    private var syncButton: some View {
        Button(action: sync) {
            HStack(spacing: 6) {
                if running {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "arrow.triangle.2.circlepath").font(.footnote.weight(.bold))
                }
                Text(running ? "同步中" : "同步")
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 14)
            .frame(height: 34)
            .foregroundStyle(running || !enabled || !configured ? AnyShapeStyle(.secondary) : AnyShapeStyle(.white))
            .background(running || !enabled || !configured ? AnyShapeStyle(Color(.tertiarySystemFill)) : AnyShapeStyle(.tint), in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(running || !enabled || !configured)
    }
}

private struct ConflictRow: View {
    let name: String
    let version: ScriptSyncService.ConflictVersion?
    var failed = false

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).lineLimit(1)
                if let version {
                    Text("本机 \(ConflictResolveView.stamp(version.localDate)) · 云端 \(version.cloudDate.map(ConflictResolveView.stamp) ?? "未知")")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            if let version {
                Text("+\(version.diff.added) −\(version.diff.removed)")
                    .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
            } else if !failed {
                ProgressView().controlSize(.small)
            }
        }
    }
}

/// Both versions of a conflicting script: the differences first, then one choice.
struct ConflictResolveView: View {
    let version: ScriptSyncService.ConflictVersion
    @Environment(\.dismiss) private var dismiss
    @State private var mode = Mode.diff

    enum Mode: String, CaseIterable, Identifiable {
        case diff = "差异", local = "本机代码", cloud = "云端代码"
        var id: String { rawValue }
    }

    static func stamp(_ date: Date) -> String { date.formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour().minute()) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(version.name).font(.title3.weight(.semibold))
                    Text(times).font(.footnote).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 4)

                Picker("显示", selection: $mode) {
                    ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)

                if mode == .diff {
                    HStack(spacing: 14) {
                        Text("− 本机").foregroundStyle(Color(red: 0.84, green: 0, blue: 0.08))
                        Text("+ 云端").foregroundStyle(Color(red: 0.14, green: 0.54, blue: 0.24))
                        Spacer()
                        Text("+\(version.diff.added) −\(version.diff.removed) 行").monospacedDigit()
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                }

                CodeBlock(lines: lines)
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .pageTitle("解决冲突")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 10) {
                choice("保留本机", "覆盖云端", primary: false) { resolve(keepLocal: true) }
                choice("使用云端", "替换本机", primary: true) { resolve(keepLocal: false) }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 8)
            .background(.bar)
            .overlay(alignment: .top) { Divider() }
        }
    }

    private var times: String {
        let local = "本机 \(Self.stamp(version.localDate)) 修改"
        let cloud = "云端 \(version.cloudDate.map(Self.stamp) ?? "时间未知") 修改"
        return version.cloudIsNewer ? "\(local) · \(cloud)（较新）" : "\(local)（较新） · \(cloud)"
    }

    private var lines: [CodeBlock.Row] {
        switch mode {
        case .diff:
            var rows: [CodeBlock.Row] = []
            for hunk in version.diff.hunks {
                rows.append(.init(kind: .header, number: nil, text: "@@ 第 \(hunk.oldStart) 行 @@"))
                rows += hunk.lines.map { .init(kind: $0.kind == .same ? .plain : $0.kind == .added ? .added : .removed, number: $0.number, text: $0.text) }
            }
            if rows.isEmpty { rows.append(.init(kind: .header, number: nil, text: "两份代码内容相同")) }
            return rows
        case .local:
            return LineDiff.lines(version.local).enumerated().map { .init(kind: .plain, number: $0.offset + 1, text: $0.element) }
        case .cloud:
            return LineDiff.lines(version.cloud).enumerated().map { .init(kind: .plain, number: $0.offset + 1, text: $0.element) }
        }
    }

    private func choice(_ title: String, _ detail: String, primary: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 1) {
                Text(title).font(.body.weight(.semibold))
                Text(detail).font(.caption).opacity(0.75)
            }
            .frame(maxWidth: .infinity, minHeight: 50)
            .foregroundStyle(primary ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .background(primary ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(.tertiarySystemFill)),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func resolve(keepLocal: Bool) {
        ScriptSyncService.shared.resolve(version.uuid, keepLocal: keepLocal)
        dismiss()
    }
}

/// Monospaced lines with numbers; added / removed lines tinted. Scrolls sideways for long lines.
struct CodeBlock: View {
    struct Row: Identifiable {
        enum Kind { case plain, added, removed, header }
        let id = UUID()
        let kind: Kind
        let number: Int?
        let text: String
    }
    let lines: [Row]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(lines) { row in
                    HStack(spacing: 0) {
                        if row.kind == .header {
                            Text(row.text).foregroundStyle(.secondary).padding(.leading, 12)
                        } else {
                            Text(row.number.map(String.init) ?? "")
                                .foregroundStyle(.tertiary)
                                .frame(width: 38, alignment: .trailing)
                                .padding(.trailing, 6)
                            Text(row.kind == .added ? "+" : row.kind == .removed ? "−" : " ")
                                .foregroundStyle(row.kind == .added ? Self.green : Self.red)
                                .frame(width: 14)
                            Text(row.text.isEmpty ? " " : row.text)
                                .padding(.trailing, 12)
                        }
                        Spacer(minLength: 0)
                    }
                    .font(.system(size: 12, design: .monospaced))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(minHeight: 19)
                    .background(background(row.kind))
                }
            }
            .padding(.vertical, 6)
        }
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    static let green = Color(red: 0.14, green: 0.54, blue: 0.24)
    static let red = Color(red: 0.84, green: 0, blue: 0.08)

    private func background(_ kind: Row.Kind) -> Color {
        switch kind {
        case .added: return Color.green.opacity(0.13)
        case .removed: return Color.red.opacity(0.10)
        case .header: return Color(.tertiarySystemFill)
        case .plain: return .clear
        }
    }
}

/// 概况 → 不参与同步: scripts kept out of sync on this device.
struct SyncExclusionsView: View {
    @ObservedObject private var service = ScriptSyncService.shared
    @EnvironmentObject private var services: AppServices

    var body: some View {
        let state = service.state()
        let scripts = services.profile.userscripts.scripts.filter { state.localOnly.contains($0.id) }
        List {
            Section {
                if scripts.isEmpty {
                    Text("所有脚本都参与同步").foregroundStyle(.secondary)
                }
                ForEach(scripts) { script in
                    Text(script.name)
                        .swipeActions {
                            Button("恢复同步") { service.setLocalOnly(script.id, false) }.tint(.green)
                        }
                }
            } header: {
                Text("本机脚本")
            } footer: {
                Text("这些脚本只留在本机，不上传也不接收云端的修改。左滑恢复同步，或在脚本详情中打开「参与脚本同步」。")
            }
            if !state.excludedCloud.isEmpty {
                Section {
                    HStack {
                        Text("本机不接收 \(state.excludedCloud.count) 个")
                        Spacer()
                        Button("重新接收") { _ = service.editState { $0.excludedCloud = [] } }
                            .buttonStyle(.bordered)
                            .buttonBorderShape(.capsule)
                            .controlSize(.small)
                    }
                } header: {
                    Text("云端脚本")
                } footer: {
                    Text("关闭「同步删除」时在本机删掉的脚本，云端仍保留，本机不再下载。")
                }
            }
        }
        .pageTitle("不参与同步")
        .navigationBarTitleDisplayMode(.inline)
        .id(service.revision)
    }
}
