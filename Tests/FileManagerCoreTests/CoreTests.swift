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
    }
    func testHelperWireFormatDoesNotCoerceEmptyListingToError() throws {
        let data=Data("{\"id\":\"42\",\"ok\":true,\"path\":\"/\"}".utf8)
        let response=try JSONDecoder().decode(HelperResponse.self,from:data)
        XCTAssertTrue(response.ok); XCTAssertEqual(response.path,"/")
        XCTAssertEqual(response.entries ?? [],[])
    }
}
