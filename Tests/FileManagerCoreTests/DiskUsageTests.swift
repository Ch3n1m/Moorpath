import XCTest
@testable import FileManagerCore

final class DiskUsageTests: XCTestCase {
    func testReservedSpaceAndThresholds() {
        let disk = DiskUsage(total:100,used:80,available:5)
        XCTAssertTrue(disk.isValid)
        XCTAssertEqual(disk.fraction,0.8)
        XCTAssertEqual(disk.level,2)
        XCTAssertEqual(DiskUsage(total:100,used:80,available:10).level,1)
        XCTAssertEqual(DiskUsage(total:100,used:80,available:11).level,0)
        XCTAssertEqual(DiskUsage(total:100,used:100,available:0).fraction,1)
    }
    func testInvalidAndLargeCounters() {
        for disk in [DiskUsage(total:0,used:0,available:0), DiskUsage(total:100,used:-1,available:10),
                     DiskUsage(total:100,used:101,available:0), DiskUsage(total:100,used:80,available:21)] {
            XCTAssertFalse(disk.isValid)
        }
        XCTAssertTrue(DiskUsage(total:Int64.max,used:Int64.max-1,available:1).isValid)
    }
    func testWireCompatibility() throws {
        let old = try JSONDecoder().decode(HelperResponse.self,from:Data(#"{"id":"1","ok":true}"#.utf8))
        XCTAssertNil(old.disk)
        let data = Data(#"{"id":"2","ok":true,"disk":{"total":25000000000,"used":18000000000,"available":7000000000},"diskStatus":"available"}"#.utf8)
        let response = try JSONDecoder().decode(HelperResponse.self,from:data)
        XCTAssertEqual(response.disk?.fraction,0.72)
        XCTAssertEqual(response.disk?.label,"18 GB / 25 GB")
    }
}
