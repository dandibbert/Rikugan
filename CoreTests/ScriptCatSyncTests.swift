import XCTest
@testable import RikuganCore

/// In-memory stand-in for the WebDAV ScriptCat/sync directory. Every write gets a fresh etag.
private final class MemoryCloud: ScriptSyncCloud {
    var files: [String: (text: String, etag: String, modified: Date)] = [:]
    private var counter = 0
    func put(_ name: String, _ text: String, modified: Date = Date()) {
        counter += 1
        files[name] = (text, "\"e\(counter)\"", modified)
    }
    func prepare() async throws {}
    func list() async throws -> [CloudFile] { files.map { CloudFile(name: $0.key, etag: $0.value.etag, modified: $0.value.modified) } }
    func read(_ name: String) async throws -> String {
        guard let file = files[name] else { throw WebDAVError.status(404, "下载") }
        return file.text
    }
    func write(_ name: String, _ text: String) async throws { put(name, text) }
    func delete(_ name: String) async throws { files[name] = nil }
    func json(_ name: String) -> [String: Any]? {
        guard let text = files[name]?.text else { return nil }
        return (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
    }
    func statusEntry(_ uuid: String) -> [String: Any]? {
        ((json(ScriptSyncFormat.statusFile)?["status"] as? [String: Any])?["scripts"] as? [String: Any])?[uuid] as? [String: Any]
    }
}

/// Mirrors UserScriptStore: same name + namespace replaces, replacing keeps enabled state.
private final class MemoryLocal: ScriptSyncLocal {
    var scripts: [SyncLocalScript] = []
    func syncScripts() async -> [SyncLocalScript] { scripts }
    func syncInstall(source: String, replacing: UUID?, enabled: Bool?, updatedAt: Date) async throws -> UUID {
        let meta = MetadataParser.parse(source).metadata
        if let replacing, let index = scripts.firstIndex(where: { $0.id == replacing }) {
            scripts[index].source = source; scripts[index].updatedAt = updatedAt
            return replacing
        }
        let script = SyncLocalScript(id: UUID(), name: meta.name, namespace: meta.namespace, source: source,
                                     enabled: enabled ?? true, updatedAt: updatedAt, downloadURL: "", updateURL: "")
        scripts.append(script)
        return script.id
    }
    func syncSetEnabled(_ id: UUID, _ enabled: Bool) async {
        if let index = scripts.firstIndex(where: { $0.id == id }) { scripts[index].enabled = enabled }
    }
    func syncDelete(_ id: UUID) async { scripts.removeAll { $0.id == id } }
    func add(_ source: String, updatedAt: Date = Date()) -> SyncLocalScript {
        let meta = MetadataParser.parse(source).metadata
        let script = SyncLocalScript(id: UUID(), name: meta.name, namespace: meta.namespace, source: source,
                                     enabled: true, updatedAt: updatedAt, downloadURL: "", updateURL: "")
        scripts.append(script)
        return script
    }
    func edit(_ name: String, _ source: String) {
        if let index = scripts.firstIndex(where: { $0.name == name }) { scripts[index].source = source }
    }
    func named(_ name: String) -> SyncLocalScript? { scripts.first { $0.name == name } }
}

final class ScriptCatSyncTests: XCTestCase {
    private func source(_ name: String, body: String = "console.log(1);") -> String {
        """
        // ==UserScript==
        // @name \(name)
        // @namespace https://example.com
        // @version 1
        // @match https://example.com/*
        // @grant none
        // ==/UserScript==
        \(body)
        """
    }
    private func run(_ cloud: MemoryCloud, _ local: MemoryLocal, _ state: inout ScriptSyncState,
                     _ configure: (inout ScriptSyncConfig) -> Void = { _ in }) async throws -> ScriptSyncReport {
        var config = ScriptSyncConfig(); config.enabled = true; config.url = "https://dav.example.com/"
        configure(&config)
        let engine = ScriptSyncEngine(cloud: cloud, config: config, local: local, state: state)
        let report = try await engine.run()
        state = engine.state
        return report
    }
    private func cloudScript(_ cloud: MemoryCloud, uuid: String, _ text: String, enable: Bool? = nil) {
        cloud.put(uuid + ".user.js", text)
        cloud.put(uuid + ".meta.json", "{\"uuid\":\"\(uuid)\"}")
        guard let enable else { return }
        var document = cloud.json(ScriptSyncFormat.statusFile) ?? ["version": "1.0.0", "status": ["scripts": [String: Any]()]]
        var status = document["status"] as? [String: Any] ?? [:]
        var scripts = status["scripts"] as? [String: Any] ?? [:]
        scripts[uuid] = ["enable": enable, "sort": 0, "updatetime": 1_000]
        status["scripts"] = scripts; document["status"] = status
        cloud.put(ScriptSyncFormat.statusFile, String(decoding: try! JSONSerialization.data(withJSONObject: document), as: UTF8.self))
    }

    func testFormatMatchesScriptCat() {
        XCTAssertEqual(ScriptSyncFormat.metaJSON(uuid: "a", fields: ["downloadUrl": "https://x/y.user.js", "origin": "https://x/y.user.js"]),
                       "{\"uuid\":\"a\",\"origin\":\"https://x/y.user.js\",\"downloadUrl\":\"https://x/y.user.js\"}")
        XCTAssertEqual(ScriptSyncFormat.tombstone(uuid: "a"), "{\"uuid\":\"a\",\"isDeleted\":true}")
        XCTAssertEqual(ScriptSyncFormat.parseMeta("{\"uuid\":\"a\",\"isDeleted\":true}")?.isDeleted, true)
        XCTAssertEqual(ScriptSyncFormat.md5("abc"), "900150983cd24fb0d6963f7d28e17f72")
    }

    func testConfigDecodesOlderFiles() throws {
        let config = try JSONDecoder().decode(ScriptSyncConfig.self, from: Data("{\"enabled\":true,\"url\":\"https://a/\"}".utf8))
        XCTAssertTrue(config.enabled)
        XCTAssertTrue(config.syncStatus)
        XCTAssertEqual(try JSONDecoder().decode(ScriptSyncState.self, from: Data("{}".utf8)), ScriptSyncState())
    }

    func testPropfindListingSkipsDirectoryAndDecodesNames() {
        let xml = """
        <?xml version="1.0"?><d:multistatus xmlns:d="DAV:">
        <d:response><d:href>/dav/ScriptCat/sync/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat></d:response>
        <d:response><d:href>/dav/ScriptCat/sync/ab%2Dc.user.js</d:href><d:propstat><d:prop><d:resourcetype/><d:getetag>"123"</d:getetag>
        <d:getlastmodified>Wed, 16 Dec 2026 08:00:00 GMT</d:getlastmodified></d:prop></d:propstat></d:response>
        </d:multistatus>
        """
        let files = WebDAVListing.parse(Data(xml.utf8))
        XCTAssertEqual(files.map(\.name), ["ab-c.user.js"])
        XCTAssertEqual(files.first?.etag, "\"123\"")
        XCTAssertEqual(files.first?.modified, Date(timeIntervalSince1970: 1_797_408_000))
    }

    func testPullsCloudScriptsWithStatusAndPushesLocalOnes() async throws {
        let cloud = MemoryCloud(), local = MemoryLocal()
        var state = ScriptSyncState()
        cloudScript(cloud, uuid: "c1", source("From computer"), enable: false)
        let phone = local.add(source("From phone"))
        let report = try await run(cloud, local, &state)
        XCTAssertEqual(report.pulled, ["From computer"])
        XCTAssertEqual(report.pushed, ["From phone"])
        XCTAssertEqual(local.named("From computer")?.enabled, false)
        let phoneUUID = phone.id.uuidString.lowercased()
        XCTAssertEqual(cloud.files[phoneUUID + ".user.js"]?.text, source("From phone"))
        XCTAssertEqual(cloud.files[phoneUUID + ".meta.json"]?.text, "{\"uuid\":\"\(phoneUUID)\"}")
        XCTAssertEqual(cloud.statusEntry(phoneUUID)?["enable"] as? Bool, true)
        XCTAssertEqual(cloud.statusEntry("c1")?["enable"] as? Bool, false)
        let again = try await run(cloud, local, &state)
        XCTAssertEqual(again.summary, "已是最新")
    }

    func testEditsFlowBothWaysAndConflictsAreNotOverwritten() async throws {
        let cloud = MemoryCloud(), local = MemoryLocal()
        var state = ScriptSyncState()
        cloudScript(cloud, uuid: "c1", source("Shared"))
        _ = try await run(cloud, local, &state)
        cloud.put("c1.user.js", source("Shared", body: "computer();"))
        _ = try await run(cloud, local, &state)
        XCTAssertTrue(local.named("Shared")!.source.contains("computer();"))
        local.edit("Shared", source("Shared", body: "phone();"))
        let pushed = try await run(cloud, local, &state)
        XCTAssertEqual(pushed.pushed, ["Shared"])
        XCTAssertTrue(cloud.files["c1.user.js"]!.text.contains("phone();"))
        // Both sides edit: reported, nothing overwritten.
        cloud.put("c1.user.js", source("Shared", body: "computer2();"))
        local.edit("Shared", source("Shared", body: "phone2();"))
        let conflict = try await run(cloud, local, &state)
        XCTAssertEqual(conflict.conflicts, ["Shared"])
        XCTAssertTrue(cloud.files["c1.user.js"]!.text.contains("computer2();"))
        XCTAssertTrue(local.named("Shared")!.source.contains("phone2();"))
        // The user keeps the cloud copy.
        state.forced["c1"] = "cloud"
        _ = try await run(cloud, local, &state)
        XCTAssertTrue(local.named("Shared")!.source.contains("computer2();"))
    }

    func testStatusSyncOffLeavesBothSidesAlone() async throws {
        let cloud = MemoryCloud(), local = MemoryLocal()
        var state = ScriptSyncState()
        cloudScript(cloud, uuid: "c1", source("Desktop only"), enable: true)
        let before = cloud.files[ScriptSyncFormat.statusFile]!.text
        _ = try await run(cloud, local, &state) { $0.syncStatus = false }
        XCTAssertEqual(local.named("Desktop only")?.enabled, false, "new scripts default to disabled when status is not synced")
        await local.syncSetEnabled(local.named("Desktop only")!.id, true)
        _ = local.add(source("Phone script"))
        _ = try await run(cloud, local, &state) { $0.syncStatus = false }
        XCTAssertEqual(cloud.files[ScriptSyncFormat.statusFile]!.text, before, "status file stays as the computer wrote it")
        cloudScript(cloud, uuid: "c1", source("Desktop only"), enable: false)
        _ = try await run(cloud, local, &state) { $0.syncStatus = false }
        XCTAssertEqual(local.named("Desktop only")?.enabled, true, "the computer disabling it does not disable it here")
    }

    func testStatusSyncThreeWayMerge() async throws {
        let cloud = MemoryCloud(), local = MemoryLocal()
        var state = ScriptSyncState()
        cloudScript(cloud, uuid: "c1", source("S"), enable: true)
        _ = try await run(cloud, local, &state)
        cloudScript(cloud, uuid: "c1", source("S"), enable: false)
        let applied = try await run(cloud, local, &state)
        XCTAssertEqual(applied.statusApplied, ["S"])
        XCTAssertEqual(local.named("S")?.enabled, false)
        await local.syncSetEnabled(local.named("S")!.id, true)
        _ = try await run(cloud, local, &state)
        XCTAssertEqual(cloud.statusEntry("c1")?["enable"] as? Bool, true)
        XCTAssertGreaterThan(cloud.statusEntry("c1")?["updatetime"] as? Int ?? 0, 1_000)
    }

    func testDeletionsWithAndWithoutSyncDelete() async throws {
        let cloud = MemoryCloud(), local = MemoryLocal()
        var state = ScriptSyncState()
        cloudScript(cloud, uuid: "a", source("A"))
        cloudScript(cloud, uuid: "b", source("B"))
        _ = try await run(cloud, local, &state)
        // Deleted here with 同步删除 on: the cloud gets ScriptCat's tombstone.
        await local.syncDelete(local.named("A")!.id)
        _ = try await run(cloud, local, &state)
        XCTAssertNil(cloud.files["a.user.js"])
        XCTAssertEqual(cloud.files["a.meta.json"]?.text, "{\"uuid\":\"a\",\"isDeleted\":true}")
        // Deleted here with it off: the cloud is untouched and it is not downloaded again.
        await local.syncDelete(local.named("B")!.id)
        _ = try await run(cloud, local, &state) { $0.syncDelete = false }
        _ = try await run(cloud, local, &state) { $0.syncDelete = false }
        XCTAssertNotNil(cloud.files["b.user.js"])
        XCTAssertTrue(local.scripts.isEmpty)
        // Deleted on the computer: removed here.
        cloudScript(cloud, uuid: "c", source("C"))
        _ = try await run(cloud, local, &state)
        cloud.files["c.user.js"] = nil
        cloud.put("c.meta.json", ScriptSyncFormat.tombstone(uuid: "c"))
        let report = try await run(cloud, local, &state)
        XCTAssertEqual(report.deletedLocal, ["C"])
        XCTAssertTrue(local.scripts.isEmpty)
    }

    func testInvalidCloudScriptIsSkippedOnceAndSameNameIsPaired() async throws {
        let cloud = MemoryCloud(), local = MemoryLocal()
        var state = ScriptSyncState()
        cloudScript(cloud, uuid: "x", "console.log('no metadata block');")
        let first = try await run(cloud, local, &state)
        XCTAssertEqual(first.skipped.count, 1)
        XCTAssertNotNil(state.skippedReasons["x"])
        let second = try await run(cloud, local, &state)
        XCTAssertTrue(second.skipped.isEmpty)
        // Installed on both sides under different ids: paired, not duplicated.
        let twin = local.add(source("Twin"), updatedAt: Date(timeIntervalSince1970: 0))
        cloudScript(cloud, uuid: "twin", source("Twin"))
        _ = try await run(cloud, local, &state)
        XCTAssertEqual(state.links["twin"], twin.id)
        XCTAssertEqual(cloud.files.keys.filter { $0.hasSuffix(".user.js") }.count, 2)
        XCTAssertEqual(local.scripts.count, 1)
    }

    func testLocalOnlyScriptsAreLeftAlone() async throws {
        let cloud = MemoryCloud(), local = MemoryLocal()
        var state = ScriptSyncState()
        let script = local.add(source("Private"))
        state.localOnly = [script.id]
        _ = try await run(cloud, local, &state)
        XCTAssertTrue(cloud.files.keys.filter { $0.hasSuffix(".user.js") }.isEmpty)
    }
}

final class LineDiffTests: XCTestCase {
    func testMergedOrderAndNumbers() {
        let old = "a\nb\nc\nd"
        let new = "a\nB\nc\nd\ne"
        let merged = LineDiff.merged(old: old, new: new)
        XCTAssertEqual(merged.map(\.kind), [.same, .removed, .added, .same, .same, .added])
        XCTAssertEqual(merged[1], LineDiff.Line(kind: .removed, number: 2, text: "b"))
        XCTAssertEqual(merged[2], LineDiff.Line(kind: .added, number: 2, text: "B"))
        XCTAssertEqual(merged[5], LineDiff.Line(kind: .added, number: 5, text: "e"))
    }

    func testHunksKeepContextAndMergeNearbyChanges() {
        let old = (1...30).map { "line \($0)" }.joined(separator: "\n")
        var lines = (1...30).map { "line \($0)" }
        lines[4] = "changed 5"; lines[6] = "changed 7"; lines[25] = "changed 26"
        let result = LineDiff.diff(old: old, new: lines.joined(separator: "\n"), context: 2)
        XCTAssertEqual(result.added, 3)
        XCTAssertEqual(result.removed, 3)
        XCTAssertEqual(result.hunks.count, 2)
        XCTAssertEqual(result.hunks[0].oldStart, 3)
        XCTAssertEqual(result.hunks[1].oldStart, 24)
    }

    func testIdenticalTextsHaveNoHunks() {
        XCTAssertEqual(LineDiff.diff(old: "x\ny", new: "x\ny"), LineDiff.Result(hunks: [], added: 0, removed: 0))
    }
}

final class ScriptSyncFrequencyTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func config(_ frequency: ScriptSyncFrequency) -> ScriptSyncConfig {
        var c = ScriptSyncConfig(); c.enabled = true; c.url = "https://dav.example.com/"; c.frequency = frequency
        return c
    }
    private func due(_ c: ScriptSyncConfig, synced minutes: Double?, attempt: Double = 10_000, unsynced: Bool = false) -> Bool {
        c.isDue(lastSync: minutes.map { now.addingTimeInterval(-$0 * 60) }, lastAttempt: now.addingTimeInterval(-attempt * 60), unsynced: unsynced, now: now)
    }

    func testIntervalLimitsReturnsToTheApp() {
        XCTAssertFalse(due(config(.hourly), synced: 59))
        XCTAssertTrue(due(config(.hourly), synced: 60))
        XCTAssertFalse(due(config(.daily), synced: 600))
        XCTAssertTrue(due(config(.everyReturn), synced: 2))
        XCTAssertTrue(due(config(.daily), synced: nil))
        XCTAssertTrue(due(config(.daily), synced: -5), "a clock set back must not block sync")
    }

    func testUnsyncedChangesDoNotWaitButRetriesAreSpaced() {
        XCTAssertTrue(due(config(.daily), synced: 5, unsynced: true))
        XCTAssertFalse(due(config(.everyReturn), synced: nil, attempt: 0.5, unsynced: true))
    }

    func testManualNeverRunsByItself() {
        XCTAssertFalse(due(config(.manual), synced: nil, unsynced: true))
        var off = config(.everyReturn); off.enabled = false
        XCTAssertFalse(due(off, synced: nil))
    }

    func testOlderConfigurationsBecomeHourlyOrStayManual() throws {
        func decode(_ json: String) throws -> ScriptSyncConfig { try JSONDecoder().decode(ScriptSyncConfig.self, from: Data(json.utf8)) }
        XCTAssertEqual(try decode(#"{"enabled":true,"automatic":true}"#).frequency, .hourly)
        XCTAssertEqual(try decode(#"{"enabled":true,"automatic":false}"#).frequency, .manual)
        XCTAssertEqual(try decode(#"{"intervalMinutes":7}"#).frequency, .hourly)
        let saved = try JSONDecoder().decode(ScriptSyncConfig.self, from: JSONEncoder().encode(config(.daily)))
        XCTAssertEqual(saved.frequency, .daily)
    }

    func testProblemsAreAnnouncedOnce() {
        var state = ScriptSyncState()
        XCTAssertFalse(state.announceProblems())
        state.conflicts = ["a": "A"]
        XCTAssertTrue(state.announceProblems())
        XCTAssertFalse(state.announceProblems())
        state.skippedReasons = ["b": "B"]
        XCTAssertTrue(state.announceProblems())
        state.conflicts = [:]
        XCTAssertFalse(state.announceProblems())
        state.conflicts = ["a": "A"]
        XCTAssertTrue(state.announceProblems())
    }
}
