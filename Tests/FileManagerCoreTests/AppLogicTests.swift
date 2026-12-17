import XCTest
@testable import FileManagerCore

final class AppLogicTests: XCTestCase {
    func testLineFramerHandlesPartialMultiLineAndEmptyLines() {
        var framer = LineFramer()
        XCTAssertEqual(framer.append(Data("{\"id\":\"1\"".utf8)), .lines([]))
        let second = framer.append(Data("}\n\n{\"id\":\"2\",\"name\":\"中文\"}\n{\"id\":\"3\"".utf8))
        XCTAssertEqual(second, .lines([
            Data("{\"id\":\"1\"}".utf8),
            Data("{\"id\":\"2\",\"name\":\"中文\"}".utf8)
        ]))
        XCTAssertEqual(framer.append(Data("}\n".utf8)), .lines([Data("{\"id\":\"3\"}".utf8)]))
    }

    func testLineFramerDetectsOverflowAndResets() {
        var framer = LineFramer(maxBufferBytes: 16)
        XCTAssertEqual(framer.append(Data("0123456789".utf8)), .lines([]))
        XCTAssertEqual(framer.append(Data("abcdefg".utf8)), .overflow)
        XCTAssertEqual(framer.append(Data("ok\n".utf8)), .lines([Data("ok".utf8)]))
    }

    func testFilePermissionsParseOctal() {
        XCTAssertEqual(FilePermissions.parseOctal("644")?.mode, 0o644)
        XCTAssertEqual(FilePermissions.parseOctal("644")?.normalized, "644")
        XCTAssertEqual(FilePermissions.parseOctal(" 0755 \n")?.mode, 0o755)
        XCTAssertEqual(FilePermissions.parseOctal(" 0755 \n")?.normalized, "755")
        XCTAssertEqual(FilePermissions.parseOctal("000")?.mode, 0o000)

        for invalid in ["", "   ", "888", "12", "1644", "00644", "abc", "rwx"] {
            XCTAssertNil(FilePermissions.parseOctal(invalid), "Expected nil for \(invalid)")
        }
    }

    func testEntryListFilteringSortingAndSelectionPruning() {
        let dir = RemoteEntry(name: "src", path: "/app/src", size: 0, modified: 1, mode: "drwxr-xr-x", kind: .directory)
        let hiddenDir = RemoteEntry(name: ".git", path: "/app/.git", size: 0, modified: 1, mode: "drwxr-xr-x", kind: .directory)
        let file = RemoteEntry(name: "app.swift", path: "/app/app.swift", size: 100, modified: 2, mode: "-rw-r--r--", kind: .file)
        let hiddenFile = RemoteEntry(name: ".env", path: "/app/.env", size: 20, modified: 3, mode: "-rw-------", kind: .file)
        let entries = [hiddenFile, file, hiddenDir, dir]
        let sort = [KeyPathComparator(\RemoteEntry.name)]

        let defaultVisible = EntryList.visible(entries: entries, showHidden: false, filter: "", sortOrder: sort)
        XCTAssertEqual(defaultVisible.map(\.name), ["src", "app.swift"])

        let withHidden = EntryList.visible(entries: entries, showHidden: true, filter: "", sortOrder: sort)
        XCTAssertEqual(withHidden.map(\.name), [".git", "src", ".env", "app.swift"])

        let filtered = EntryList.visible(entries: entries, showHidden: true, filter: "app", sortOrder: sort)
        XCTAssertEqual(filtered.map(\.name), ["app.swift"])

        let selection: Set<String> = ["/app/src", "/app/app.swift", "/app/.env"]
        XCTAssertEqual(EntryList.prunedSelection(selection, visibleEntries: filtered), ["/app/app.swift"])
    }

    func testEnumWireDecodingIsResilientToUnknownValues() throws {
        let entryJSON = Data(#"{"name":"fifo","path":"/tmp/fifo","size":0,"modified":1,"mode":"prw-------","kind":"pipe"}"#.utf8)
        let entry = try JSONDecoder().decode(RemoteEntry.self, from: entryJSON)
        XCTAssertEqual(entry.kind, .special)
        XCTAssertEqual(entry.kindLabel, "特殊文件")

        let respJSON = Data(#"{"id":"1","ok":true,"diskStatus":"future_status"}"#.utf8)
        let resp = try JSONDecoder().decode(HelperResponse.self, from: respJSON)
        XCTAssertEqual(resp.diskStatus, .unavailable)

        let jobJSON = Data(#"{"request":{"id":"11111111-1111-1111-1111-111111111111","method":"upload"},"title":"t","state":"future_state","detail":"d","done":0,"total":0,"results":[]}"#.utf8)
        let job = try JSONDecoder().decode(FileJob.self, from: jobJSON)
        XCTAssertEqual(job.state, .uncertain)
    }
}
