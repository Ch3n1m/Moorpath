import XCTest
@testable import FileManagerCore

final class WorkspaceTests: XCTestCase {
    func testLegacySiteAndTaskCompatibility() throws {
        let original = Site(name: "old", host: "vps")
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(Site.self, from: data)
        XCTAssertNil(decoded.workspace); XCTAssertNil(decoded.readOnly)
        var changed = decoded
        changed.workspace = ServerWorkspace(pinned: ["/etc"])
        changed.readOnly = true; changed.name = "Production"
        XCTAssertTrue(changed.sameConnection(as: original))
        changed.host = "different-server"
        XCTAssertFalse(changed.sameConnection(as: original))
    }
    func testVisitsAreBoundedUniqueAndExact() {
        var value = ServerWorkspace(pinned: ["/etc", "/etc", "relative", "/bad\0path", "/目录 with space"])
        for i in 0..<30 { value.visit("/srv/\(i)") }
        value.visit("/srv/25"); value.visit("relative")
        XCTAssertEqual(value.recent.count, 10)
        XCTAssertEqual(value.recent.first, "/srv/25")
        XCTAssertEqual(Set(value.recent).count, 10)
        XCTAssertEqual(value.pinned, ["/etc", "/目录 with space"])
    }
    func testSitePreferencesRoundTripAndIsolation() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = SiteStore(url: folder.appendingPathComponent("sites.json"))
        var first = Site(host: "one"), second = Site(host: "two")
        first.workspace = ServerWorkspace(pinned: ["/srv/one"], recent: ["/etc"])
        first.readOnly = true
        second.workspace = ServerWorkspace(pinned: ["/srv/two"])
        try store.save([first, second])
        XCTAssertEqual(try store.load(), [first, second])
    }
    func testReadOnlyFailsClosedAndSensitivityUsesPathBoundaries() {
        for method in ["upload", "copy", "move", "delete", "mkdir", "create", "chmod", "cleanup", "future-write"] {
            XCTAssertFalse(ServerSafety.allows(method, readOnly: true))
        }
        XCTAssertTrue(ServerSafety.allows("download", readOnly: true))
        for path in ["/app/.env", "/app/.env.production", "/root/.ssh/config", "/etc/ssl/private/server.key", "/etc/shadow"] {
            XCTAssertTrue(ServerSafety.sensitive(path))
        }
        XCTAssertFalse(ServerSafety.sensitive("/app/environment.txt"))
        XCTAssertFalse(ServerSafety.sensitive("/app/key.pub"))
        XCTAssertNil(ServerSafety.context(for: "/etcetera"))
        XCTAssertNotNil(ServerSafety.context(for: "/etc/nginx"))
    }
}
