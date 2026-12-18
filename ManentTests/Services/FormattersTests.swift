import XCTest
@testable import Manent

final class FormattersTests: XCTestCase {
    func testTimecodeKeepsCountingMinutesPastAnHour() {
        XCTAssertEqual(Formatters.timecode(0), "00:00")
        XCTAssertEqual(Formatters.timecode(65.9), "01:05")
        XCTAssertEqual(Formatters.timecode(4_503), "75:03")
        XCTAssertEqual(Formatters.timecode(65, padMinutes: false), "1:05")
    }

    func testClockAddsHoursFromAnHour() {
        XCTAssertEqual(Formatters.clock(125), "02:05")
        XCTAssertEqual(Formatters.clock(3_665), "1:01:05")
        XCTAssertEqual(Formatters.clock(3_665, padHours: true), "01:01:05")
        XCTAssertEqual(Formatters.clock(65, padHours: true, alwaysShowHours: true), "00:01:05")
        XCTAssertEqual(Formatters.clock(65, padMinutes: false), "1:05")
    }

    func testInvalidTimesShowAsZero() {
        XCTAssertEqual(Formatters.timecode(-5), "00:00")
        XCTAssertEqual(Formatters.timecode(.nan), "00:00")
        XCTAssertEqual(Formatters.clock(.infinity), "00:00")
    }

    func testBytesNeverShowNegativeSizes() {
        XCTAssertEqual(Formatters.bytes(-1), Formatters.bytes(0))
    }

    func testAppInfoAlwaysHasAVersionAndBuild() {
        XCTAssertFalse(AppInfo.version.isEmpty)
        XCTAssertFalse(AppInfo.build.isEmpty)
        XCTAssertEqual(AppInfo.versionAndBuild, "\(AppInfo.version) (\(AppInfo.build))")
    }
}
