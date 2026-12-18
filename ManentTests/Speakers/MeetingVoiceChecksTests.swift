import XCTest
@testable import Manent

/// Catching a voice that was given the wrong name. Invented names and wording only.
@MainActor
final class MeetingVoiceChecksTests: XCTestCase {
    func testVocatives() {
        XCTAssertEqual(MeetingVoiceChecks.vocative(in: "Iris, where are you with it?"), "Iris")
        XCTAssertEqual(MeetingVoiceChecks.vocative(in: "And Omar, you continue with the pilot."), "Omar")
        XCTAssertEqual(MeetingVoiceChecks.vocative(in: "What about you, Lena?"), "Lena")
        XCTAssertNil(MeetingVoiceChecks.vocative(in: "Okay, so let's start."))
        XCTAssertNil(MeetingVoiceChecks.vocative(in: "Sir, I am looking at the volunteer roster."))
        XCTAssertNil(MeetingVoiceChecks.vocative(in: "The budget is final."))
    }

    func testTheNameUsedJustBeforeAVoiceSpeaksIsSuggested() {
        let lines: [(voice: String?, text: String)] = [
            ("lead", "Then we have Iris with us."),
            ("lead", "Iris, where are you with it?"),
            ("v5", "I have been sketching the plot map."),
            ("lead", "Thanks. What about you, Omar?"),
            ("v4", "I am narrowing down the volunteer roster.")
        ]
        // Voice 5 is wrongly named Omar; the meeting addressed it as Iris.
        XCTAssertEqual(MeetingVoiceChecks.addressedName(voiceKey: "v5", lines: lines, currentName: "Omar"), "Iris")
        // Voice 4 already has the name it was addressed by, so there is nothing to suggest.
        XCTAssertNil(MeetingVoiceChecks.addressedName(voiceKey: "v4", lines: lines, currentName: "Omar Pike"))
        // A voice never addressed by name gets no suggestion.
        XCTAssertNil(MeetingVoiceChecks.addressedName(voiceKey: "lead", lines: lines, currentName: nil))
    }

    func testAReplyCreditedToSomeoneElseIsFound() {
        let lead = UUID(), omar = UUID()
        func line(_ id: UUID?, _ name: String?, _ text: String) -> MeetingVoiceChecks.Line {
            MeetingVoiceChecks.Line(speakerID: id, speakerName: name, text: text)
        }
        let lines = [
            line(lead, "Lena", "Then we have Iris with us."),
            line(nil, nil, "Iris, where are you with it?"),
            line(omar, "Omar", "I have been sketching the plot map."),
            line(omar, "Omar", "Mostly the plot labels."),
            line(lead, "Lena", "Good. What about you, Anya?"),
            line(omar, "Omar", "I am narrowing down the volunteer roster."),
            line(lead, "Lena", "And Omar, you continue the research.")
        ]
        let found = MeetingVoiceChecks.answeredByOther(lines: lines, speakingNames: ["lena", "omar"])
        // Iris is named twice and Omar answered: lines 2 and 3 are offered. "Anya" is named once, so it is not.
        XCTAssertEqual(found.map { $0.name }, ["Iris"])
        XCTAssertEqual(found.first?.speakerName, "Omar")
        XCTAssertEqual(found.first?.indices, [2, 3])
        // Someone who speaks in the meeting answered for themselves elsewhere, so a question to them is not offered.
        XCTAssertTrue(MeetingVoiceChecks.answeredByOther(lines: lines, speakingNames: ["lena", "omar", "iris"]).isEmpty)
    }

    func testDismissedRepliesAreRememberedAndErased() throws {
        let suite = "reply-dismissals-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let meeting = UUID()
        MeetingReplyDismissals.dismiss("iris|x", meetingID: meeting, defaults: defaults)
        XCTAssertTrue(MeetingReplyDismissals.isDismissed("iris|x", meetingID: meeting, defaults: defaults))
        // A mistaken "Not Now" can be undone.
        MeetingReplyDismissals.restore(meetingID: meeting, defaults: defaults)
        XCTAssertFalse(MeetingReplyDismissals.isDismissed("iris|x", meetingID: meeting, defaults: defaults))
        MeetingReplyDismissals.dismiss("iris|x", meetingID: meeting, defaults: defaults)
        MeetingReplyDismissals.eraseAll(defaults: defaults)
        XCTAssertFalse(MeetingReplyDismissals.isDismissed("iris|x", meetingID: meeting, defaults: defaults))
    }
}
