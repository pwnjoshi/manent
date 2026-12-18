import XCTest
@testable import Manent

/// Checks that stored analysis states read back as the right phase, so older installs keep routing correctly.
final class MeetingAnalysisPhaseTests: XCTestCase {
    func test_storedValue_ignoresCaseAndSpaces() {
        XCTAssertEqual(MeetingAnalysisPhase(storedValue: " speakerreview\n"), .speakerReview)
        XCTAssertEqual(MeetingAnalysisPhase(storedValue: "COMPLETED"), .completed)
        XCTAssertEqual(MeetingAnalysisPhase(storedValue: "needsmodels"), .needsModels)
    }

    func test_storedValue_unknownOrEmptyIsNil() {
        XCTAssertNil(MeetingAnalysisPhase(storedValue: nil))
        XCTAssertNil(MeetingAnalysisPhase(storedValue: ""))
        XCTAssertNil(MeetingAnalysisPhase(storedValue: "something-new"))
    }

    func test_rawValues_matchStoredStrings() {
        // Existing installs hold these exact strings; renaming a case must not change them.
        XCTAssertEqual(MeetingAnalysisPhase.speakerReview.rawValue, "speakerReview")
        XCTAssertEqual(MeetingAnalysisPhase.ready.rawValue, "ready")
        XCTAssertEqual(MeetingAnalysisPhase.paused.rawValue, "paused")
        XCTAssertEqual(MeetingAnalysisPhase.failed.rawValue, "failed")
        XCTAssertEqual(MeetingAnalysisPhase.completed.rawValue, "completed")
    }

    func test_meetingWrapper_writesRawValue() {
        let meeting = Meeting(title: "Weekly review")
        meeting.analysisPhase = .paused
        XCTAssertEqual(meeting.analysisState, "paused")
        meeting.analysisState = "transcription"
        XCTAssertEqual(meeting.analysisPhase, .transcription)
        meeting.analysisPhase = nil
        XCTAssertNil(meeting.analysisState)
    }
}
