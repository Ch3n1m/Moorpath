import XCTest
@testable import FileManagerCore

final class CoreTests: XCTestCase {
    func testAddressParsingAndPortInheritance() throws {
        let site = try Site(host:"deploy@web-01",initialPath:"").validated()
        XCTAssertEqual(site.host,"web-01"); XCTAssertEqual(site.user,"deploy")
        XCTAssertNil(site.port); XCTAssertEqual(site.initialPath,".")
        XCTAssertEqual(try Site(host:"[2001:db8::1]").validated().host,"2001:db8::1")
    }
    func testRejectsShellAndOptionInjection() {
        for host in ["-oProxyCommand=evil","server;touch /tmp/a","$(id)","host\nother", "ssh://host"] {
            XCTAssertThrowsError(try Site(host:host).validated(),host)
        }
        XCTAssertThrowsError(try Site(host:"host",user:"-root").validated())
        XCTAssertThrowsError(try Site(host:"host",port:0).validated())
        XCTAssertThrowsError(try Site(host:"host",port:65536).validated())
        XCTAssertThrowsError(try Site(host:"host",identity:"relative-key").validated())
    }
    func testIdentityPathIsNotOpenedOrRequiredToExist() throws {
        let path="/does/not/exist/identity with spaces"
        XCTAssertEqual(try Site(host:"server",identity:path).validated().identity,path)
    }
    func testStoreRoundTripAndPermissions() throws {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:folder)}
        let store=SiteStore(url:folder.appendingPathComponent("config/sites.json"))
        let sites=[Site(name:"Work",host:"work-alias",port:nil,identity:"/tmp/key")]
        try store.save(sites)
        XCTAssertEqual(try store.load(),sites)
        XCTAssertEqual((try FileManager.default.attributesOfItem(atPath:store.url.path)[.posixPermissions] as? NSNumber)?.intValue,0o600)
        let json=try String(contentsOf:store.url,encoding:.utf8)
        XCTAssertFalse(json.contains("password")); XCTAssertFalse(json.contains("privateKey"))
    }
    func testUnknownVersionIsNotSilentlyOverwritten() throws {
        let url=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:url)}
        let original=Data("{\"version\":999,\"sites\":[]}".utf8)
        try original.write(to:url)
        XCTAssertThrowsError(try SiteStore(url:url).load())
        XCTAssertEqual(try Data(contentsOf:url),original)
    }
    func testDiscoveryDoesNotNeedReadableKeyContents() throws {
        let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer {try? FileManager.default.removeItem(at:directory)}
        for name in ["id_ed25519","id_ed25519.pub","config","known_hosts","work.pem"] {
            let url=directory.appendingPathComponent(name)
            FileManager.default.createFile(atPath:url.path,contents:nil,attributes:[.posixPermissions:0o000])
        }
        let paths=try IdentityDiscovery.candidates(in:directory).map(\.lastPathComponent)
        XCTAssertEqual(paths,["id_ed25519","work.pem"])
    }
    func testParentPathsAndUnicodeNames() {
        XCTAssertEqual(RemotePath.parent(of:"/var/www/网站/"),"/var/www")
        XCTAssertEqual(RemotePath.parent(of:"/"),"/")
        XCTAssertEqual(RemotePath.parent(of:"/home"),"/")
        XCTAssertEqual(RemotePath.resolve("../logs/app.log", relativeTo: "/var/www"), "/var/logs/app.log")
        XCTAssertEqual(RemotePath.resolve("/etc/nginx/nginx.conf", relativeTo: "/var/www"), "/etc/nginx/nginx.conf")
        XCTAssertEqual(RemotePath.resolve("../../../../etc", relativeTo: "/var"), "/etc")
        XCTAssertEqual(RemotePath.resolve(".", relativeTo: "/srv/app"), "/srv/app")
    }
    func testRemoteEntryMetadataAndTargetDecoding() throws {
        let json = Data(#"{"name":"current","path":"/var/www/current","size":12,"modified":1700000000,"mode":"Lrwxr-xr-x","kind":"symlink","target":"../releases/v2"}"#.utf8)
        let entry = try JSONDecoder().decode(RemoteEntry.self, from: json)
        XCTAssertEqual(entry.target, "../releases/v2")
        XCTAssertEqual(entry.kindLabel, "符号链接")
        XCTAssertEqual(entry.octalMode, "755")

        let file = RemoteEntry(name: ".env", path: "/app/.env", size: 64, modified: 1700000000, mode: "-rw-------", kind: "file")
        XCTAssertEqual(file.kindLabel, "文件")
        XCTAssertEqual(file.octalMode, "600")
        XCTAssertNil(file.target)
    }
    func testHelperWireFormatDoesNotCoerceEmptyListingToError() throws {
        let data=Data("{\"id\":\"42\",\"ok\":true,\"path\":\"/\"}".utf8)
        let response=try JSONDecoder().decode(HelperResponse.self,from:data)
        XCTAssertTrue(response.ok); XCTAssertEqual(response.path,"/")
        XCTAssertEqual(response.entries ?? [],[])
        XCTAssertNil(response.diagnostic)

        let diagData = Data(#"{"id":"43","ok":false,"error":"连接失败","diagnostic":"Permission denied (publickey)."}"#.utf8)
        let diagResponse = try JSONDecoder().decode(HelperResponse.self, from: diagData)
        XCTAssertFalse(diagResponse.ok)
        XCTAssertEqual(diagResponse.diagnostic, "Permission denied (publickey).")
    }
}

final class RecoveryTests: XCTestCase {
    func testInterruptedWritesAreNeverRequeued() throws {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:folder)}
        let store=JobStore(directory:folder)
        let jobs=["running","cancelling","queued","completed"].map { FileJob(request:HelperRequest(method:"upload",path:"/input"),siteID:UUID(),title:"fixture",state:$0) }
        try store.save(jobs)
        XCTAssertEqual(try store.load().map(\.state),["uncertain","uncertain","cancelled","completed"])
        XCTAssertEqual((try FileManager.default.attributesOfItem(atPath:store.url.path)[.posixPermissions] as? NSNumber)?.intValue,0o600)
    }
    func testArtifactPathsAreRecomputedAndInvalidIDsRejected() throws {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:folder)}
        let store=JobStore(directory:folder)
        var job=FileJob(request:HelperRequest(method:"download"),siteID:nil,title:"fixture")
        job.reportURL=URL(fileURLWithPath:"/outside/secret")
        job.request.recovery="/outside"
        try store.save([job]);let restored=try XCTUnwrap(store.load().first)
        XCTAssertTrue(try XCTUnwrap(restored.reportURL).path.hasPrefix(folder.path+"/"))
        XCTAssertTrue(try XCTUnwrap(restored.request.recovery).hasPrefix(folder.path+"/"))
        XCTAssertThrowsError(try store.folder(for:"../../other"))
    }
    func testCorruptJournalIsPreserved() throws {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:folder)}
        let store=JobStore(directory:folder);try store.save([])
        let bad=Data("{\"version\":9,\"jobs\":[]}".utf8);try bad.write(to:store.url)
        XCTAssertThrowsError(try store.load());XCTAssertEqual(try Data(contentsOf:store.url),bad)
    }

    func testStagingKindAndSafeLocalCleanup() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let localRoot = folder.appendingPathComponent("downloads")
        let outside = folder.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: localRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let store = JobStore(directory: folder.appendingPathComponent("Tasks"))

        let noneJobID = UUID().uuidString
        XCTAssertEqual(store.stagingKind(for: noneJobID), .none)

        // Remote staging manifest (no localRoot)
        let remoteJobID = UUID().uuidString
        let remoteStageDir = try store.folder(for: remoteJobID).appendingPathComponent("Staging")
        try FileManager.default.createDirectory(at: remoteStageDir, withIntermediateDirectories: true)
        let remoteID = String(repeating: "a", count: 32)
        let remoteManifest = """
        {"version":1,"id":"\(remoteID)","path":"/var/www/.filemanager-\(remoteID).part","destination":"/var/www/index.html","created":true}
        """
        try remoteManifest.data(using: .utf8)!.write(to: remoteStageDir.appendingPathComponent("\(remoteID).json"))
        XCTAssertEqual(store.stagingKind(for: remoteJobID), .remote)
        XCTAssertThrowsError(try store.cleanLocalStaging(for: remoteJobID))

        // Valid local staging manifest
        let localJobID = UUID().uuidString
        let localStageDir = try store.folder(for: localJobID).appendingPathComponent("Staging")
        try FileManager.default.createDirectory(at: localStageDir, withIntermediateDirectories: true)
        let localID = String(repeating: "b", count: 32)
        let partURL = localRoot.appendingPathComponent(".filemanager-\(localID).part")
        try Data("partial".utf8).write(to: partURL)
        let localManifest = """
        {"version":1,"id":"\(localID)","path":".filemanager-\(localID).part","destination":"app.log","localRoot":"\(localRoot.path)","created":true}
        """
        try localManifest.data(using: .utf8)!.write(to: localStageDir.appendingPathComponent("\(localID).json"))
        XCTAssertEqual(store.stagingKind(for: localJobID), .local)
        let cleaned = try store.cleanLocalStaging(for: localJobID)
        XCTAssertEqual(cleaned, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: partURL.path))
        XCTAssertEqual(store.stagingKind(for: localJobID), .none)

        // Reject symlink target and traversal
        let badJobID = UUID().uuidString
        let badStageDir = try store.folder(for: badJobID).appendingPathComponent("Staging")
        try FileManager.default.createDirectory(at: badStageDir, withIntermediateDirectories: true)
        let badID = String(repeating: "c", count: 32)
        let protectedURL = outside.appendingPathComponent("secret.txt")
        try Data("keep".utf8).write(to: protectedURL)
        let symlinkPart = localRoot.appendingPathComponent(".filemanager-\(badID).part")
        try FileManager.default.createSymbolicLink(at: symlinkPart, withDestinationURL: protectedURL)
        let badManifest = """
        {"version":1,"id":"\(badID)","path":".filemanager-\(badID).part","destination":"secret.txt","localRoot":"\(localRoot.path)","created":true}
        """
        try badManifest.data(using: .utf8)!.write(to: badStageDir.appendingPathComponent("\(badID).json"))
        XCTAssertThrowsError(try store.cleanLocalStaging(for: badJobID))
        XCTAssertEqual(try Data(contentsOf: protectedURL), Data("keep".utf8))

        let travID = String(repeating: "d", count: 32)
        try FileManager.default.removeItem(at: badStageDir.appendingPathComponent("\(badID).json"))
        let travManifest = """
        {"version":1,"id":"\(travID)","path":"../outside/.filemanager-\(travID).part","destination":"../outside/x","localRoot":"\(localRoot.path)","created":true}
        """
        try travManifest.data(using: .utf8)!.write(to: badStageDir.appendingPathComponent("\(travID).json"))
        XCTAssertThrowsError(try store.cleanLocalStaging(for: badJobID))
    }
}
