import XCTest
@testable import Manent

final class NameSpeakerSuggestionTests: XCTestCase {
    func testParsesSuggestedAttendeesFromMinutes() throws {
        let json: [String: Any] = [
            "minutes": [
                "suggestedAttendees": [
                    ["name": "Lena Fox", "reason": "Addressed by Omar", "evidence": [["turnID": 3, "quote": "Lena, can you"]]],
                    ["name": "  Omar Pike ", "reason": ""],
                    ["name": "lena fox", "reason": "duplicate"],
                    ["name": "   ", "reason": "blank"]
                ]
            ]
        ]
        let data = try JSONSerialization.data(withJSONObject: json)
        let result = NameSpeakerSuggestion.parse(data)
        XCTAssertEqual(result.map(\.name), ["Lena Fox", "Omar Pike"])
        XCTAssertEqual(result.first?.reason, "Addressed by Omar")
    }

    func testMissingOrMalformedDataYieldsNoSuggestions() throws {
        XCTAssertTrue(NameSpeakerSuggestion.parse(nil).isEmpty)
        XCTAssertTrue(NameSpeakerSuggestion.parse(Data("not json".utf8)).isEmpty)
        let noMinutes = try JSONSerialization.data(withJSONObject: ["other": 1])
        XCTAssertTrue(NameSpeakerSuggestion.parse(noMinutes).isEmpty)
    }
}
