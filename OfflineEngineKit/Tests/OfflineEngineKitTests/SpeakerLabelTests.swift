import XCTest
@testable import OfflineEngineKit

final class SpeakerLabelTests: XCTestCase {
    private let voiceLabels = [
        "S1", "s12", "S 3", "Speaker 2", "speaker_4", "SPEAKER_00", "Speaker-5", "spk_0", "SPK1",
        "Unknown", "Unknown speaker", "unknown_2", " S2 "
    ]
    private let pronounsAndHeadings = ["Note", "notes", "You", "me", " me ", "", "   "]
    private let names = ["Sam", "Asha", "Sunil", "Meera", "Noel", "Yusuf", "Ravi Kumar", "Siddharth", "Unni Krishnan"]

    func testDiarizationLabelsAreVoiceLabelsAndGeneric() {
        for label in voiceLabels {
            XCTAssertTrue(SpeakerLabel.isVoiceLabel(label), "\"\(label)\" should be a voice label")
            XCTAssertTrue(SpeakerLabel.isGeneric(label), "\"\(label)\" should be generic")
        }
    }

    /// Pronouns and note headings name nobody for the assistant, but minutes keep a participant called "You".
    func testPronounsAreGenericButNotVoiceLabels() {
        for label in pronounsAndHeadings {
            XCTAssertTrue(SpeakerLabel.isGeneric(label), "\"\(label)\" should be generic")
            XCTAssertFalse(SpeakerLabel.isVoiceLabel(label), "\"\(label)\" is not a diarization label")
        }
    }

    func testPeoplesNamesAreNeitherVoiceLabelsNorGeneric() {
        for name in names {
            XCTAssertFalse(SpeakerLabel.isVoiceLabel(name), name)
            XCTAssertFalse(SpeakerLabel.isGeneric(name), name)
        }
    }

    /// The minutes and the assistant drop the same diarization labels and keep the same names.
    func testMinutesAndVidurAgreeOnVoiceLabelsAndNames() {
        for label in voiceLabels + names {
            XCTAssertEqual(SpeakerNameInference.isGenericLabel(label), VidurPersonIndex.isGenericLabel(label), label)
        }
        XCTAssertFalse(SpeakerNameInference.isGenericLabel("You"))
        XCTAssertTrue(VidurPersonIndex.isGenericLabel("You"))
    }
}
