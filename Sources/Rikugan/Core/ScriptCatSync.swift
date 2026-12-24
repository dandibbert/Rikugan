import Foundation
import CryptoKit

// Script sync compatible with ScriptCat's 「云同步 / 脚本同步」 (not its backup ZIP).
//
// ScriptCat keeps one directory, `<WebDAV root>/ScriptCat/sync/`, holding
//   <uuid>.user.js        the raw script source
//   <uuid>.meta.json      {"uuid","origin","downloadUrl","checkUpdateUrl"} or a {"uuid","isDeleted":true} tombstone
//   scriptcat-sync.json   {"version","status":{"scripts":{uuid:{"enable","sort","updatetime"}}}}
// Rikugan reads and writes exactly that layout, so the same folder can be shared with ScriptCat
// on a computer. Direction is decided from the etag seen at the last sync plus the MD5 of the
// content both sides last agreed on; when both changed it is a conflict and nothing is overwritten.

/// How often opening or returning to the app may start a sync (raw value: minutes).
enum ScriptSyncFrequency: Int, CaseIterable, Identifiable {
    case everyReturn = 0, quarterHour = 15, hourly = 60, daily = 1440, manual = -1
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .everyReturn: return "每次回到 App"
        case .quarterHour: return "最多每 15 分钟"
        case .hourly: return "最多每小时"
        case .daily: return "最多每天"
        case .manual: return "仅手动"
        }
    }
}

struct ScriptSyncConfig: Codable, Equatable {
    var enabled = false
    /// WebDAV root, the same address entered in ScriptCat (ScriptCat/sync is appended).
    var url = ""
    var username = ""
    /// Propagate deletions in both directions (ScriptCat 「同步删除」).
    var syncDelete = true
    /// Read and write enable/disable state in scriptcat-sync.json (ScriptCat 「同步脚本状态」).
    /// Off when this device runs a different set of scripts than the computer.
    var syncStatus = true
    /// Only while `syncStatus` is off: the state a script gets when it first arrives from the cloud.
    var enableNewScripts = false
    /// Run on launch, when returning to the app and after local script changes.
    var automatic = true
    /// Minutes that must pass before opening or returning to the app syncs again.
    var intervalMinutes = ScriptSyncFrequency.hourly.rawValue

    var frequency: ScriptSyncFrequency {
        get { automatic ? (ScriptSyncFrequency(rawValue: intervalMinutes) ?? .hourly) : .manual }
        set {
            automatic = newValue != .manual
            if newValue != .manual { intervalMinutes = newValue.rawValue }
        }
    }

    /// Whether opening / returning to the app should sync now. Local changes that never reached the
    /// cloud (`unsynced`) do not wait for the interval; no run starts within a minute of the last try.
    func isDue(lastSync: Date?, lastAttempt: Date, unsynced: Bool, now: Date = Date()) -> Bool {
        guard enabled, automatic, !url.isEmpty else { return false }
        let sinceAttempt = now.timeIntervalSince(lastAttempt)
        if sinceAttempt >= 0, sinceAttempt < 60 { return false }
        guard !unsynced, let lastSync else { return true }
        let elapsed = now.timeIntervalSince(lastSync)
        return elapsed < 0 || elapsed >= Double(frequency.rawValue * 60)
    }

    init() {}
    // Tolerant decoding, so a field added later does not reset the user's configuration.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ScriptSyncConfig.defaults
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
        url = try c.decodeIfPresent(String.self, forKey: .url) ?? d.url
        username = try c.decodeIfPresent(String.self, forKey: .username) ?? d.username
        syncDelete = try c.decodeIfPresent(Bool.self, forKey: .syncDelete) ?? d.syncDelete
        syncStatus = try c.decodeIfPresent(Bool.self, forKey: .syncStatus) ?? d.syncStatus
        enableNewScripts = try c.decodeIfPresent(Bool.self, forKey: .enableNewScripts) ?? d.enableNewScripts
        automatic = try c.decodeIfPresent(Bool.self, forKey: .automatic) ?? d.automatic
        intervalMinutes = try c.decodeIfPresent(Int.self, forKey: .intervalMinutes) ?? d.intervalMinutes
    }
    private static let defaults = ScriptSyncConfig()
}

struct ScriptSyncState: Codable, Equatable {
    /// cloud uuid (file stem) -> local script id
    var links: [String: UUID] = [:]
    /// file name -> etag seen at the last successful sync
    var digests: [String: String] = [:]
    /// file name -> MD5 of the content both sides agreed on at the last sync
    var baselines: [String: String] = [:]
    /// cloud uuid -> enabled value both sides agreed on at the last sync
    var statusBaseline: [String: Bool] = [:]
    /// cloud uuid -> last meta.json fields, so a push keeps the computer's origin URLs
    var remoteMeta: [String: [String: String]] = [:]
    /// cloud uuids this device chose not to have (deleted here while 「同步删除」 was off)
    var excludedCloud: Set<String> = []
    /// local scripts that do not take part in sync
    var localOnly: Set<UUID> = []
    /// cloud uuid -> etag of a version that cannot be installed here (not retried until it changes)
    var skipped: [String: String] = [:]
    /// cloud uuid -> readable reason a cloud script is not installed
    var skippedReasons: [String: String] = [:]
    /// cloud uuid -> "local" | "cloud": the user's choice for a conflict, applied on the next run
    var forced: [String: String] = [:]
    /// cloud uuid -> script name, for conflicts found in the last run
    var conflicts: [String: String] = [:]
    /// Conflicts and skipped scripts the user was already told about (cloud uuids)
    var announced: Set<String> = []
    var lastSyncAt: Date?
    var lastError: String?
    var lastSummary: String?

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        links = try c.decodeIfPresent([String: UUID].self, forKey: .links) ?? [:]
        digests = try c.decodeIfPresent([String: String].self, forKey: .digests) ?? [:]
        baselines = try c.decodeIfPresent([String: String].self, forKey: .baselines) ?? [:]
        statusBaseline = try c.decodeIfPresent([String: Bool].self, forKey: .statusBaseline) ?? [:]
        remoteMeta = try c.decodeIfPresent([String: [String: String]].self, forKey: .remoteMeta) ?? [:]
        excludedCloud = try c.decodeIfPresent(Set<String>.self, forKey: .excludedCloud) ?? []
        localOnly = try c.decodeIfPresent(Set<UUID>.self, forKey: .localOnly) ?? []
        skipped = try c.decodeIfPresent([String: String].self, forKey: .skipped) ?? [:]
        skippedReasons = try c.decodeIfPresent([String: String].self, forKey: .skippedReasons) ?? [:]
        forced = try c.decodeIfPresent([String: String].self, forKey: .forced) ?? [:]
        conflicts = try c.decodeIfPresent([String: String].self, forKey: .conflicts) ?? [:]
        announced = try c.decodeIfPresent(Set<String>.self, forKey: .announced) ?? []
        lastSyncAt = try c.decodeIfPresent(Date.self, forKey: .lastSyncAt)
        lastError = try c.decodeIfPresent(String.self, forKey: .lastError)
        lastSummary = try c.decodeIfPresent(String.self, forKey: .lastSummary)
    }
}

extension ScriptSyncState {
    /// True when there is a conflict or skipped script not announced yet. One that went away and
    /// comes back counts as new.
    mutating func announceProblems() -> Bool {
        let current = Set(conflicts.keys).union(skippedReasons.keys)
        defer { announced = current }
        return !current.isSubset(of: announced)
    }
}

struct ScriptSyncReport: Equatable {
    var pulled: [String] = []
    var pushed: [String] = []
    var deletedLocal: [String] = []
    var deletedCloud: [String] = []
    var statusApplied: [String] = []
    var conflicts: [String] = []
    var skipped: [String] = []
    var changedLocal: Bool { !pulled.isEmpty || !deletedLocal.isEmpty || !statusApplied.isEmpty }
    var summary: String {
        var parts: [String] = []
        if !pulled.isEmpty { parts.append("下载 \(pulled.count)") }
        if !pushed.isEmpty { parts.append("上传 \(pushed.count)") }
        if !deletedLocal.isEmpty { parts.append("本机删除 \(deletedLocal.count)") }
        if !deletedCloud.isEmpty { parts.append("云端删除 \(deletedCloud.count)") }
        if !statusApplied.isEmpty { parts.append("状态更新 \(statusApplied.count)") }
        if !conflicts.isEmpty { parts.append("冲突 \(conflicts.count)") }
        if !skipped.isEmpty { parts.append("跳过 \(skipped.count)") }
        return parts.isEmpty ? "已是最新" : parts.joined(separator: " · ")
    }
}

// MARK: - Cloud directory

struct CloudFile: Equatable {
    var name: String
    var etag: String
    var modified: Date
}

/// The few operations the sync needs: WebDAV in the app, in memory in tests.
protocol ScriptSyncCloud: AnyObject {
    func prepare() async throws
    func list() async throws -> [CloudFile]
    func read(_ name: String) async throws -> String
    func write(_ name: String, _ text: String) async throws
    func delete(_ name: String) async throws
}

enum WebDAVError: LocalizedError, Equatable {
    case status(Int, String)
    case invalidURL
    var errorDescription: String? {
        switch self {
        case .invalidURL: return "WebDAV 地址无效，需要 https://（局域网地址也可用 http://）。"
        case .status(401, _): return "WebDAV 账号或密码错误（HTTP 401）。"
        case .status(403, let op): return "WebDAV 服务器拒绝了\(op)（HTTP 403），请检查目录权限。"
        case .status(let code, let op): return "WebDAV \(op)失败（HTTP \(code)）。"
        }
    }
}

final class WebDAVClient: ScriptSyncCloud {
    let root: URL
    let directory: URL
    private let authorization: String?
    private let session: URLSession

    /// `address` is the WebDAV root; files go into `<root>/ScriptCat/sync/` exactly as ScriptCat does.
    init(address: String, username: String, password: String) throws {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.hasSuffix("/") { text += "/" }
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme), url.host != nil else {
            throw WebDAVError.invalidURL
        }
        root = url
        directory = url.appendingPathComponent("ScriptCat", isDirectory: true).appendingPathComponent("sync", isDirectory: true)
        authorization = username.isEmpty && password.isEmpty ? nil : "Basic " + Data("\(username):\(password)".utf8).base64EncodedString()
        // No cookies (ScriptCat omits them too, #1297), no caching of directory listings.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 120
        session = URLSession(configuration: configuration)
    }

    private func request(_ url: URL, method: String, body: Data? = nil, headers: [String: String] = [:]) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        if let authorization { request.setValue(authorization, forHTTPHeaderField: "Authorization") }
        request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With") // Nextcloud, as ScriptCat sends
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        return request
    }
    private func send(_ request: URLRequest, _ operation: String, accept: Set<Int> = []) async throws -> (Data, Int) {
        let (data, response) = try await session.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) || accept.contains(code) else { throw WebDAVError.status(code, operation) }
        return (data, code)
    }
    private func file(_ name: String) -> URL { directory.appendingPathComponent(name, isDirectory: false) }

    func prepare() async throws {
        // Credentials first, so a wrong password is reported as such rather than as a failed MKCOL.
        _ = try await send(request(root, method: "PROPFIND", headers: ["Depth": "0"]), "连接")
        for url in [root.appendingPathComponent("ScriptCat", isDirectory: true), directory] {
            // 405: already exists. Some servers answer 409 / 30x for an existing folder; listing tells.
            _ = try await send(request(url, method: "MKCOL"), "创建目录", accept: [405, 409, 301, 302])
        }
    }
    func list() async throws -> [CloudFile] {
        let body = Data("<?xml version=\"1.0\" encoding=\"utf-8\"?><d:propfind xmlns:d=\"DAV:\"><d:prop><d:resourcetype/><d:getetag/><d:getlastmodified/></d:prop></d:propfind>".utf8)
        let (data, code) = try await send(request(directory, method: "PROPFIND", body: body,
                                                  headers: ["Depth": "1", "Content-Type": "application/xml; charset=utf-8"]), "读取目录", accept: [404])
        if code == 404 { return [] }
        return WebDAVListing.parse(data)
    }
    func read(_ name: String) async throws -> String {
        let (data, _) = try await send(request(file(name), method: "GET"), "下载 \(name) ")
        return String(decoding: data, as: UTF8.self)
    }
    func write(_ name: String, _ text: String) async throws {
        let type = name.hasSuffix(".json") ? "application/json; charset=utf-8" : "application/javascript; charset=utf-8"
        _ = try await send(request(file(name), method: "PUT", body: Data(text.utf8), headers: ["Content-Type": type]), "上传 \(name) ")
    }
    func delete(_ name: String) async throws {
        _ = try await send(request(file(name), method: "DELETE"), "删除 \(name) ", accept: [404])
    }
}

/// Parses a Depth: 1 PROPFIND multistatus into the files of the directory.
enum WebDAVListing {
    static func parse(_ data: Data) -> [CloudFile] {
        let delegate = Delegate()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = delegate
        parser.parse()
        return delegate.files
    }
    static func date(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: text)
    }
    private final class Delegate: NSObject, XMLParserDelegate {
        var files: [CloudFile] = []
        private var href = "", etag = "", modified = "", isCollection = false, text = ""
        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String] = [:]) {
            let name = elementName.lowercased()
            if name == "response" { href = ""; etag = ""; modified = ""; isCollection = false }
            if name == "collection" { isCollection = true }
            text = ""
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            switch elementName.lowercased() {
            case "href": href = value
            case "getetag": etag = value
            case "getlastmodified": modified = value
            case "response":
                guard !isCollection else { break }
                let path = href.removingPercentEncoding ?? href
                guard let name = path.split(separator: "/").last.map(String.init), !name.isEmpty else { break }
                files.append(CloudFile(name: name, etag: etag, modified: WebDAVListing.date(modified) ?? .distantPast))
            default: break
            }
            text = ""
        }
    }
}

// MARK: - Format helpers

enum ScriptSyncFormat {
    static let statusFile = "scriptcat-sync.json"
    static func md5(_ text: String) -> String {
        Insecure.MD5.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    static func jsonString(_ value: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
    }
    /// Same field order as ScriptCat's JSON.stringify; absent fields are omitted as undefined is.
    static func metaJSON(uuid: String, fields: [String: String]) -> String {
        var parts = ["\"uuid\":" + jsonString(uuid)]
        for key in ["origin", "downloadUrl", "checkUpdateUrl"] {
            if let value = fields[key], !value.isEmpty { parts.append("\"\(key)\":" + jsonString(value)) }
        }
        return "{" + parts.joined(separator: ",") + "}"
    }
    static func tombstone(uuid: String) -> String { "{\"uuid\":" + jsonString(uuid) + ",\"isDeleted\":true}" }

    struct Meta { var isDeleted = false; var fields: [String: String] = [:] }
    static func parseMeta(_ text: String) -> Meta? {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else { return nil }
        var meta = Meta()
        meta.isDeleted = object["isDeleted"] as? Bool ?? false
        for key in ["origin", "downloadUrl", "checkUpdateUrl"] { if let value = object[key] as? String { meta.fields[key] = value } }
        return meta
    }
}

// MARK: - Engine

/// A local script as the sync sees it.
struct SyncLocalScript: Equatable {
    var id: UUID
    var name: String
    var namespace: String
    var source: String
    var enabled: Bool
    var updatedAt: Date
    var downloadURL: String
    var updateURL: String
}

/// What the engine needs from the profile's script store.
protocol ScriptSyncLocal: AnyObject {
    func syncScripts() async -> [SyncLocalScript]
    /// Validates and installs `source` (downloading @require / @resource). Replaces `replacing`, keeping
    /// its stored values and enabled state, when given. Returns the local id.
    func syncInstall(source: String, replacing: UUID?, enabled: Bool?, updatedAt: Date) async throws -> UUID
    func syncSetEnabled(_ id: UUID, _ enabled: Bool) async
    func syncDelete(_ id: UUID) async
    /// Called once before installing, with every script source about to be installed, so the
    /// store can download their @require / @resource files in parallel instead of one by one.
    func syncPrefetchDependencies(for sources: [String], progress: @escaping (Int, Int) -> Void) async
}

extension ScriptSyncLocal {
    func syncPrefetchDependencies(for sources: [String], progress: @escaping (Int, Int) -> Void) async {}
}

final class ScriptSyncEngine {
    let cloud: ScriptSyncCloud
    let config: ScriptSyncConfig
    let local: ScriptSyncLocal
    private(set) var state: ScriptSyncState
    var now: () -> Date = { Date() }
    /// Progress text for the UI ("正在读取云端 12/95"). Called from the engine's task.
    var progress: ((String) -> Void)?
    /// Cloud files read in parallel before the run proper; WebDAV round trips are the slow part.
    private var cache: [String: String] = [:]
    static let parallelReads = 6
    private(set) var report = ScriptSyncReport()
    private var written: Set<String> = []
    private var pulledStatus: [String: Bool] = [:]
    private var scripts: [SyncLocalScript] = []

    init(cloud: ScriptSyncCloud, config: ScriptSyncConfig, local: ScriptSyncLocal, state: ScriptSyncState) {
        self.cloud = cloud; self.config = config; self.local = local; self.state = state
    }

    private func localScript(_ id: UUID) -> SyncLocalScript? { scripts.first { $0.id == id } }
    private func scriptFile(_ uuid: String) -> String { uuid + ".user.js" }
    private func metaFile(_ uuid: String) -> String { uuid + ".meta.json" }
    private func reloadScripts() async { scripts = await local.syncScripts() }

    private func fetch(_ name: String) async throws -> String {
        if let text = cache[name] { return text }
        return try await cloud.read(name)
    }

    /// Reads `names` with a few requests in flight at once. Failures are left to the normal read,
    /// which reports them.
    private func prefetch(_ names: [String]) async {
        guard !names.isEmpty else { return }
        let cloud = self.cloud
        var results: [String: String] = [:]
        var done = 0
        await withTaskGroup(of: (String, String?).self) { group in
            var pending = names.makeIterator()
            for _ in 0..<Self.parallelReads {
                guard let name = pending.next() else { break }
                group.addTask { (name, try? await cloud.read(name)) }
            }
            while let result = await group.next() {
                if let text = result.1 { results[result.0] = text }
                done += 1
                progress?("正在读取云端文件 \(done)/\(names.count)")
                if let name = pending.next() { group.addTask { (name, try? await cloud.read(name)) } }
            }
        }
        cache.merge(results) { _, new in new }
    }

    func run() async throws -> ScriptSyncReport {
        report = ScriptSyncReport(); written = []; pulledStatus = [:]
        await reloadScripts()
        try await cloud.prepare()
        let listing = try await cloud.list()
        let files = Dictionary(listing.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        var cloudUUIDs = Set<String>()
        for file in listing {
            if file.name.hasSuffix(".user.js") { cloudUUIDs.insert(String(file.name.dropLast(8))) }
            else if file.name.hasSuffix(".meta.json") { cloudUUIDs.insert(String(file.name.dropLast(10))) }
        }
        state.conflicts = [:]
        cache = [:]
        // Everything this run will read: new or changed scripts and their meta.json, plus the status file.
        var toRead: [String] = config.syncStatus && files[ScriptSyncFormat.statusFile] != nil ? [ScriptSyncFormat.statusFile] : []
        for uuid in cloudUUIDs.sorted() where !state.excludedCloud.contains(uuid) {
            if let id = state.links[uuid], state.localOnly.contains(id) { continue }
            let js = files[scriptFile(uuid)], meta = files[metaFile(uuid)]
            if let js, meta != nil {
                if js.etag.isEmpty || state.digests[js.name] != js.etag || state.links[uuid] == nil { toRead += [js.name, metaFile(uuid)] }
            } else if let meta, state.links[uuid] != nil, state.digests[meta.name] != meta.etag {
                toRead.append(meta.name)
            }
        }
        await prefetch(toRead)
        // Dependencies of every script about to be installed, downloaded together.
        let incoming = toRead.filter { $0.hasSuffix(".user.js") }.compactMap { cache[$0] }
            .filter { MetadataParser.parse($0).firstError == nil }
        if !incoming.isEmpty {
            await local.syncPrefetchDependencies(for: incoming) { [progress] done, total in
                progress?("正在下载脚本依赖 \(done)/\(total)")
            }
        }
        var position = 0
        let total = cloudUUIDs.count
        // Read first: scripts arriving from the cloud are installed in their synced state.
        var statusDocument: [String: Any]?
        var statusWarning: String?
        if config.syncStatus {
            do { statusDocument = try await readStatus(files) } catch { statusWarning = error.localizedDescription }
        }

        for uuid in cloudUUIDs.sorted() {
            position += 1
            if position % 5 == 0 || position == total { progress?("正在同步 \(position)/\(total)") }
            if state.excludedCloud.contains(uuid) { continue }
            let js = files[scriptFile(uuid)], meta = files[metaFile(uuid)]
            let linkedID = state.links[uuid]
            // 「不参与同步」: keep the pair, so turning it back on resumes where it left off.
            if let linkedID, state.localOnly.contains(linkedID) { continue }
            let linked = linkedID.flatMap { localScript($0) }
            if let js {
                guard let meta else { continue } // ScriptCat writes .user.js first; wait for its meta.json
                if let linked {
                    try await syncLinked(uuid, linked, js: js, meta: meta)
                } else if linkedID != nil {
                    try await deletedHere(uuid, js: js)
                } else {
                    try await arrived(uuid, js: js, meta: meta, status: statusDocument.flatMap { Self.status($0, uuid) })
                }
            } else if let meta {
                guard let linked else {
                    if linkedID != nil { state.links[uuid] = nil; dropRecords(uuid, keepMeta: true) } // gone on both sides
                    continue
                }
                guard state.digests[meta.name] != meta.etag else { continue }
                guard let parsed = ScriptSyncFormat.parseMeta(try await fetch(meta.name)) else { continue }
                state.digests[meta.name] = meta.etag
                if parsed.isDeleted {
                    state.links[uuid] = nil
                    if config.syncDelete {
                        await local.syncDelete(linked.id)
                        report.deletedLocal.append(linked.name)
                        dropRecords(uuid, keepMeta: true)
                    } else {
                        // Deleted elsewhere, kept here: stop syncing it so it is not uploaded again.
                        state.localOnly.insert(linked.id)
                    }
                } else {
                    try await push(uuid, linked) // a meta.json without its script is a half-finished write
                }
            }
        }
        await reloadScripts()
        // Linked scripts whose cloud files vanished entirely (removed by hand, or by ScriptCat without a tombstone).
        for (uuid, id) in state.links where !cloudUUIDs.contains(uuid) && !state.localOnly.contains(id) {
            if let script = localScript(id) {
                state.baselines[scriptFile(uuid)] = nil
                try await push(uuid, script)
            } else { state.links[uuid] = nil; dropRecords(uuid) }
        }
        // Local scripts the cloud has never seen.
        let linkedIDs = Set(state.links.values)
        for script in scripts where !linkedIDs.contains(script.id) && !state.localOnly.contains(script.id) {
            var uuid = script.id.uuidString.lowercased()
            if cloudUUIDs.contains(uuid) || state.excludedCloud.contains(uuid) { uuid = UUID().uuidString.lowercased() }
            state.links[uuid] = script.id
            try await push(uuid, script)
        }

        if config.syncStatus, var document = statusDocument {
            if await reconcileStatus(&document) {
                try await cloud.write(ScriptSyncFormat.statusFile, Self.serialize(document))
                written.insert(ScriptSyncFormat.statusFile)
            }
        } else if !config.syncStatus {
            state.statusBaseline = [:]
        }

        // Record the etags of what this run wrote. Files not written keep the etag listed at the
        // start, so a change another device made in between is still noticed next time.
        if !written.isEmpty {
            for file in try await cloud.list() where written.contains(file.name) { state.digests[file.name] = file.etag }
        }
        state.lastSyncAt = now()
        state.lastError = statusWarning
        state.lastSummary = report.summary
        return report
    }

    // A script both sides know.
    private func syncLinked(_ uuid: String, _ script: SyncLocalScript, js: CloudFile, meta: CloudFile) async throws {
        let name = scriptFile(uuid)
        let localMD5 = ScriptSyncFormat.md5(script.source)
        let baseline = state.baselines[name]
        if let forced = state.forced.removeValue(forKey: uuid) {
            if forced == "local" { try await push(uuid, script) }
            else { try await pull(uuid, js: js, meta: meta, replacing: script) }
            return
        }
        if !js.etag.isEmpty, state.skipped[uuid] == js.etag { return }
        let cloudChanged = js.etag.isEmpty || state.digests[name] != js.etag
        if !cloudChanged, let baseline {
            if baseline != localMD5 { try await push(uuid, script) }
            return
        }
        let code = try await fetch(name)
        let cloudMD5 = ScriptSyncFormat.md5(code)
        if cloudMD5 == localMD5 {
            state.baselines[name] = localMD5; state.digests[name] = js.etag
            if state.digests[meta.name] == nil { state.digests[meta.name] = meta.etag }
            return
        }
        if let baseline {
            if baseline == localMD5 { try await pull(uuid, js: js, meta: meta, replacing: script, code: code); return }
            if baseline == cloudMD5 { try await push(uuid, script); return } // etag moved without a content change
            state.conflicts[uuid] = script.name
            report.conflicts.append(script.name)
            return
        }
        // First sync of a pair (matched by name, or after a reset): the newer side wins, as ScriptCat does without a baseline.
        if Int(script.updatedAt.timeIntervalSince1970) > Int(js.modified.timeIntervalSince1970) { try await push(uuid, script) }
        else { try await pull(uuid, js: js, meta: meta, replacing: script, code: code) }
    }

    // A cloud script this device does not have.
    private func arrived(_ uuid: String, js: CloudFile, meta: CloudFile, status: [String: Any]?) async throws {
        let linkedIDs = Set(state.links.values)
        let unlinked = scripts.filter { !linkedIDs.contains($0.id) && !state.localOnly.contains($0.id) }
        if !js.etag.isEmpty, state.skipped[uuid] == js.etag, unlinked.isEmpty { return }
        let code = try await fetch(js.name)
        let metadata = MetadataParser.parse(code).metadata
        // Installed on both sides independently: pair them instead of creating a duplicate.
        if let match = unlinked.first(where: { $0.name == metadata.name && $0.namespace == metadata.namespace }) {
            state.links[uuid] = match.id
            state.baselines[js.name] = nil
            try await syncLinked(uuid, match, js: js, meta: meta)
            return
        }
        if !js.etag.isEmpty, state.skipped[uuid] == js.etag { return }
        let enabled = config.syncStatus ? (status?["enable"] as? Bool ?? true) : config.enableNewScripts
        if let id = try await pull(uuid, js: js, meta: meta, replacing: nil, code: code, enabled: enabled) {
            state.links[uuid] = id
            if config.syncStatus { pulledStatus[uuid] = enabled; state.statusBaseline[uuid] = enabled }
        }
    }

    // Linked earlier and missing locally now: deleted on this device.
    private func deletedHere(_ uuid: String, js: CloudFile) async throws {
        state.links[uuid] = nil
        var cloudUnchanged = !js.etag.isEmpty && state.digests[js.name] == js.etag
        if !cloudUnchanged, let baseline = state.baselines[js.name] { // servers without etags: compare content
            cloudUnchanged = ScriptSyncFormat.md5(try await fetch(js.name)) == baseline
        }
        guard cloudUnchanged else { // edited elsewhere after the last sync: that version comes back rather than being lost
            dropRecords(uuid)
            return
        }
        if config.syncDelete {
            try await cloud.delete(js.name)
            try await cloud.write(metaFile(uuid), ScriptSyncFormat.tombstone(uuid: uuid))
            written.insert(metaFile(uuid))
            report.deletedCloud.append(uuid)
            dropRecords(uuid, keepMeta: true)
        } else {
            state.excludedCloud.insert(uuid)
            dropRecords(uuid)
        }
    }

    @discardableResult
    private func pull(_ uuid: String, js: CloudFile, meta: CloudFile, replacing: SyncLocalScript?,
                      code: String? = nil, enabled: Bool? = nil) async throws -> UUID? {
        let source: String
        if let code { source = code } else { source = try await fetch(js.name) }
        if let metaText = try? await fetch(meta.name), let parsed = ScriptSyncFormat.parseMeta(metaText), !parsed.isDeleted {
            state.remoteMeta[uuid] = parsed.fields
        }
        let parsed = MetadataParser.parse(source)
        let name = parsed.metadata.name.isEmpty ? uuid : parsed.metadata.name
        if let error = parsed.firstError {
            // Not a script this app can install. Leave both copies alone and do not retry this version.
            state.skipped[uuid] = js.etag
            state.skippedReasons[uuid] = name + "：" + error
            report.skipped.append(name)
            return nil
        }
        do {
            let id = try await local.syncInstall(source: source, replacing: replacing?.id, enabled: enabled, updatedAt: js.modified)
            state.baselines[js.name] = ScriptSyncFormat.md5(source)
            state.digests[js.name] = js.etag
            state.digests[meta.name] = meta.etag
            state.skipped[uuid] = nil; state.skippedReasons[uuid] = nil
            report.pulled.append(name)
            return id
        } catch {
            // Usually a @require / @resource download failure: report it and try again next run.
            state.skippedReasons[uuid] = name + "：" + error.localizedDescription
            report.skipped.append(name)
            return nil
        }
    }

    private func push(_ uuid: String, _ script: SyncLocalScript) async throws {
        var fields = state.remoteMeta[uuid] ?? [:]
        if !script.downloadURL.isEmpty {
            fields["downloadUrl"] = script.downloadURL
            if fields["origin"]?.isEmpty ?? true { fields["origin"] = script.downloadURL }
        }
        if !script.updateURL.isEmpty { fields["checkUpdateUrl"] = script.updateURL }
        try await cloud.write(scriptFile(uuid), script.source)
        written.insert(scriptFile(uuid))
        try await cloud.write(metaFile(uuid), ScriptSyncFormat.metaJSON(uuid: uuid, fields: fields))
        written.insert(metaFile(uuid))
        state.remoteMeta[uuid] = fields
        state.baselines[scriptFile(uuid)] = ScriptSyncFormat.md5(script.source)
        state.skipped[uuid] = nil; state.skippedReasons[uuid] = nil
        report.pushed.append(script.name)
    }

    private func dropRecords(_ uuid: String, keepMeta: Bool = false) {
        state.baselines[scriptFile(uuid)] = nil; state.digests[scriptFile(uuid)] = nil
        if !keepMeta { state.digests[metaFile(uuid)] = nil }
        state.statusBaseline[uuid] = nil; state.remoteMeta[uuid] = nil
        state.skipped[uuid] = nil; state.skippedReasons[uuid] = nil
    }

    // MARK: scriptcat-sync.json

    private func readStatus(_ files: [String: CloudFile]) async throws -> [String: Any] {
        guard files[ScriptSyncFormat.statusFile] != nil else {
            return ["version": "0.0.0", "status": ["scripts": [String: Any]()]]
        }
        let text = try await fetch(ScriptSyncFormat.statusFile)
        guard let object = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else {
            throw RikuganError("云端 scriptcat-sync.json 不是有效 JSON。为免覆盖其他设备的状态，本次没有同步启用状态。")
        }
        return object
    }
    static func status(_ document: [String: Any], _ uuid: String) -> [String: Any]? {
        ((document["status"] as? [String: Any])?["scripts"] as? [String: Any])?[uuid] as? [String: Any]
    }
    static func serialize(_ document: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: document, options: [.sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }

    /// Three-way merge of enable flags against the value both sides agreed on last time.
    /// Entries of scripts this device does not have are kept as they are. Returns whether the document changed.
    private func reconcileStatus(_ document: inout [String: Any]) async -> Bool {
        var status = document["status"] as? [String: Any] ?? [:]
        var entries = status["scripts"] as? [String: Any] ?? [:]
        var changed = false
        let order = scripts.map(\.id)
        let stamp = Int(now().timeIntervalSince1970 * 1000)
        for (uuid, id) in state.links.sorted(by: { $0.key < $1.key }) {
            guard let script = localScript(id), !state.localOnly.contains(id) else { continue }
            let entry = entries[uuid] as? [String: Any]
            if let cloudEnabled = entry?["enable"] as? Bool {
                if cloudEnabled == script.enabled { state.statusBaseline[uuid] = cloudEnabled; continue }
                if pulledStatus[uuid] != nil { continue }
                let baseline = state.statusBaseline[uuid]
                let localChanged = baseline != nil && baseline != script.enabled
                if !localChanged {
                    await local.syncSetEnabled(id, cloudEnabled)
                    state.statusBaseline[uuid] = cloudEnabled
                    report.statusApplied.append(script.name)
                    continue
                }
            }
            // No entry yet, or changed here since the last sync: this device's value wins.
            var next = entry ?? [:]
            next["enable"] = script.enabled
            if next["sort"] == nil { next["sort"] = order.firstIndex(of: id) ?? 0 }
            next["updatetime"] = stamp
            entries[uuid] = next
            changed = true
            state.statusBaseline[uuid] = script.enabled
        }
        status["scripts"] = entries
        document["status"] = status
        return changed
    }
}
