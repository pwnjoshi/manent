import XCTest
@testable import Manent

/// The development-only launch that opens or reprocesses a meeting by title. Invented titles only.
@MainActor
final class DiagnosticMeetingLauncherTests: XCTestCase {
    func testRequestNeedsATitleAndADiagnosticsBuild() {
        XCTAssertEqual(DiagnosticMeetingLauncher.request(environment: ["MANENT_DIAG_MEETING": " Garden club ",
                                                                       "MANENT_DIAG_REPROCESS": "1"], isAvailable: true),
                       .init(titleFragment: "Garden club", reprocess: true))
        XCTAssertEqual(DiagnosticMeetingLauncher.request(environment: ["MANENT_DIAG_MEETING": "Garden"], isAvailable: true),
                       .init(titleFragment: "Garden", reprocess: false))
        XCTAssertNil(DiagnosticMeetingLauncher.request(environment: ["MANENT_DIAG_MEETING": "Garden"], isAvailable: false))
        XCTAssertNil(DiagnosticMeetingLauncher.request(environment: ["MANENT_DIAG_MEETING": "  "], isAvailable: true))
    }

    func testTheNewestMatchingMeetingIsChosen() {
        let older = Meeting(title: "Garden club planning", createdAt: Date(timeIntervalSince1970: 1_000))
        let newer = Meeting(title: "garden CLUB review", createdAt: Date(timeIntervalSince1970: 2_000))
        let other = Meeting(title: "Budget review", createdAt: Date(timeIntervalSince1970: 3_000))
        XCTAssertEqual(DiagnosticMeetingLauncher.newestMeeting(matching: "Garden club", in: [older, newer, other])?.id,
                       newer.id)
        XCTAssertNil(DiagnosticMeetingLauncher.newestMeeting(matching: "Lisbon", in: [older, newer, other]))
    }

    func testReprocessingPicksTheRecordedCopyOfARepeatingMeeting() {
        let recorded = Meeting(title: "Garden club", createdAt: Date(timeIntervalSince1970: 1_000), status: .completed)
        recorded.addTranscriptSegment(TranscriptSegment(text: "The seed swap is on Saturday.", startTime: 0, endTime: 3))
        let scheduled = Meeting(title: "Garden club", createdAt: Date(timeIntervalSince1970: 2_000), status: .scheduled)
        XCTAssertEqual(DiagnosticMeetingLauncher.newestMeeting(matching: "Garden club", in: [recorded, scheduled])?.id,
                       scheduled.id)
        XCTAssertEqual(DiagnosticMeetingLauncher.newestMeeting(matching: "Garden club", in: [recorded, scheduled],
                                                              recordedOnly: true)?.id, recorded.id)
    }
}
