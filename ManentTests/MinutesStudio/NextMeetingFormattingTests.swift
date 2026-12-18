import XCTest
@testable import Manent

/// The Next meeting line on the Minutes tab: a resolved date instead of "tomorrow", and a tidy clock time.
final class NextMeetingFormattingTests: XCTestCase {
    private let us = Locale(identifier: "en_US")
    private let utc = TimeZone(identifier: "UTC") ?? .current

    func testAResolvedDateReplacesTheSpokenDay() {
        let text = NextMeetingFormatting.text(dateText: "tomorrow", timeText: "11am", isoDate: "2026-11-26",
                                              fallback: "Next meeting on tomorrow at 11am.", locale: us, timeZone: utc)
        XCTAssertFalse(text.lowercased().contains("tomorrow"), text)
        XCTAssertTrue(text.contains("Thu"), text)
        XCTAssertTrue(text.contains("26"), text)
        XCTAssertTrue(text.contains("Nov"), text)
        XCTAssertTrue(text.contains("11:00"), text)
    }

    func testTheSpokenDayStaysWhenNoDateWasResolved() {
        let text = NextMeetingFormatting.text(dateText: "next sprint", timeText: nil, isoDate: nil,
                                              fallback: "", locale: us, timeZone: utc)
        XCTAssertEqual(text, "next sprint")
        XCTAssertEqual(NextMeetingFormatting.text(dateText: nil, timeText: nil, isoDate: nil, fallback: " ",
                                                  locale: us, timeZone: utc), "Not set")
    }

    func testClockTimes() {
        XCTAssertTrue(NextMeetingFormatting.clockTime("4:30 pm", locale: us)?.contains("4:30") == true)
        XCTAssertTrue(NextMeetingFormatting.clockTime("11 a.m.", locale: us)?.contains("11:00") == true)
        XCTAssertNil(NextMeetingFormatting.clockTime("noon", locale: us))
        XCTAssertNil(NextMeetingFormatting.clockTime("13pm", locale: us))
    }
}
