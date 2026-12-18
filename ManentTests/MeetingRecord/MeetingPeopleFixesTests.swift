import XCTest
import Foundation
import SwiftData
@testable import Manent

/// The People screens' fixes (Figma 08b): attendance, splitting and removing voices, removing lines,
/// renaming in one meeting, moving work, the minutes opt-out and the "changed since sharing" log.
/// All names and lines are invented test data.
@MainActor
final class MeetingPeopleFixesTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private var store: MeetingRecordStore!

    override func setUp() async throws {
        try await super.setUp()
        let schema = Schema([
            Meeting.self, TranscriptSegment.self, Speaker.self, Summary.self,
            ActionItem.self, Note.self, Tag.self, Folder.self
        ])
        container = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        context = ModelContext(container)
        store = MeetingRecordStore(fileURL: nil)
    }

    override func tearDown() async throws {
        store = nil
        context = nil
        container = nil
        try await super.tearDown()
    }

    // MARK: Fixture

    /// A meeting where "Speaker 1" said three lines and Lena said one.
    private func makeMeeting() throws -> (meeting: Meeting, voice: Speaker, lena: Speaker, omar: Speaker) {
        let meeting = Meeting(title: "Garden club", status: .completed)
        context.insert(meeting)
        let voice = Speaker(name: "Speaker 1")
        voice.recordingVoiceLabel = "Speaker 1"
        let lena = Speaker(name: "Lena Fox", email: "lena@example.com")
        let omar = Speaker(name: "Omar Pike")
        for speaker in [voice, lena, omar] {
            context.insert(speaker)
            meeting.addParticipant(speaker)
        }
        let lines: [(String, Speaker)] = [
            ("We plant on Saturday.", voice), ("Bring the seed trays.", voice),
            ("I can bring the trays.", voice), ("Sounds good.", lena)
        ]
        for (index, line) in lines.enumerated() {
            let segment = TranscriptSegment(text: line.0, startTime: Double(index * 10), endTime: Double(index * 10 + 5),
                                            speaker: line.1, meeting: meeting, sequenceIndex: index)
            meeting.addTranscriptSegment(segment)
        }
        try context.save()
        return (meeting, voice, lena, omar)
    }

    // MARK: Attendance

    func testAttendanceSetMirrorsAbsenceIntoTheMeeting() throws {
        let fixture = try makeMeeting()
        try MeetingAttendanceBook.set(.leaveGranted, for: fixture.omar, in: fixture.meeting, context: context, store: store)

        let record = store.record(for: fixture.meeting.id)
        XCTAssertEqual(MeetingAttendanceBook.status(of: fixture.omar, in: fixture.meeting, record: record), .leaveGranted)
        XCTAssertEqual(fixture.meeting.absentParticipantIDs, [fixture.omar.id])

        try MeetingAttendanceBook.set(.video, for: fixture.omar, in: fixture.meeting, context: context, store: store)
        XCTAssertEqual(fixture.meeting.absentParticipantIDs, [])
        XCTAssertEqual(MeetingAttendanceBook.status(of: fixture.omar, in: fixture.meeting,
                                                    record: store.record(for: fixture.meeting.id)), .video)
    }

    func testAttendanceFallsBackToOlderAbsenceList() throws {
        let fixture = try makeMeeting()
        fixture.meeting.absentParticipantIDs = [fixture.omar.id]
        let status = MeetingAttendanceBook.status(of: fixture.omar, in: fixture.meeting, record: MeetingRecordData())
        XCTAssertFalse(status.isPresent)
    }

    func testAttendanceSummaryCountsLeaveSeparately() throws {
        let fixture = try makeMeeting()
        try MeetingAttendanceBook.set(.leaveGranted, for: fixture.omar, in: fixture.meeting, context: context, store: store)
        let summary = MeetingAttendanceBook.summary(for: fixture.meeting, record: store.record(for: fixture.meeting.id))
        XCTAssertEqual(summary, "1 present \u{00B7} 1 on leave")
    }

    // MARK: Record file compatibility

    func testOldRecordFileWithoutNewFieldsStillLoads() throws {
        let json = #"{"deciderIDs":["x"],"keptPrivate":true,"shares":[],"voiceAssignments":[]}"#
        let record = try JSONDecoder().decode(MeetingRecordData.self, from: Data(json.utf8))
        XCTAssertEqual(record.deciderIDs, ["x"])
        XCTAssertTrue(record.keptPrivate)
        XCTAssertTrue(record.attendance.isEmpty)
        XCTAssertTrue(record.changesSinceShare.isEmpty)
    }

    // MARK: Voices

    func testSplitMovesOnlyTheTickedLines() throws {
        let fixture = try makeMeeting()
        let row = try XCTUnwrap(MeetingPeopleEditor.voices(in: fixture.meeting, record: store.record(for: fixture.meeting.id)).first)
        let lastLine = row.segmentIDs[2]
        try MeetingPeopleEditor.split([lastLine], of: row, to: fixture.omar, meeting: fixture.meeting,
                                      context: context, store: store)
        XCTAssertEqual(MeetingPeopleEditor.segments(of: fixture.omar, in: fixture.meeting).map(\.id), [lastLine])
        XCTAssertEqual(MeetingPeopleEditor.segments(of: fixture.voice, in: fixture.meeting).count, 2)
    }

    func testRemoveVoiceTakesItsLinesOutOfTheTranscript() throws {
        let fixture = try makeMeeting()
        let row = try XCTUnwrap(MeetingPeopleEditor.voices(in: fixture.meeting, record: store.record(for: fixture.meeting.id)).first)
        try MeetingPeopleEditor.removeVoice(row, meeting: fixture.meeting, context: context, store: store)
        XCTAssertEqual(fixture.meeting.orderedTranscriptSegments.map(\.text), ["Sounds good."])
    }

    func testRedactReplacesEveryLineOfThePerson() throws {
        let fixture = try makeMeeting()
        try MeetingPeopleEditor.redactLines(of: fixture.lena, meeting: fixture.meeting, context: context, store: store)
        XCTAssertEqual(MeetingPeopleEditor.segments(of: fixture.lena, in: fixture.meeting).map(\.text),
                       [MeetingPeopleEditor.redactedLineText])
    }

    // MARK: People

    func testRenameInThisMeetingKeepsTheContactName() throws {
        let fixture = try makeMeeting()
        let copy = try MeetingPeopleEditor.renameInThisMeeting(fixture.lena, to: "Lena F.", meeting: fixture.meeting,
                                                                context: context, store: store)
        XCTAssertEqual(fixture.lena.name, "Lena Fox")
        XCTAssertEqual(copy.name, "Lena F.")
        XCTAssertEqual(copy.email, "lena@example.com")
        XCTAssertEqual(MeetingPeopleEditor.segments(of: copy, in: fixture.meeting).count, 1)
        XCTAssertFalse(fixture.meeting.participants.contains { $0.id == fixture.lena.id })
    }

    func testOwnershipBlocksRemovalUntilWorkIsReassigned() throws {
        let fixture = try makeMeeting()
        fixture.meeting.addActionItem(ActionItem(title: "Buy compost", assignee: fixture.omar, meeting: fixture.meeting))
        try context.save()
        var ownership = MeetingPeopleEditor.ownership(of: fixture.omar, in: fixture.meeting,
                                                      record: store.record(for: fixture.meeting.id))
        XCTAssertEqual(ownership.actions, 1)
        XCTAssertEqual(ownership.sentence, "1 action")

        try MeetingPeopleEditor.reassignWork(from: fixture.omar, to: fixture.lena, meeting: fixture.meeting,
                                             context: context, store: store)
        ownership = MeetingPeopleEditor.ownership(of: fixture.omar, in: fixture.meeting,
                                                  record: store.record(for: fixture.meeting.id))
        XCTAssertTrue(ownership.isEmpty)
    }

    func testMinutesOptOut() throws {
        let fixture = try makeMeeting()
        try MeetingPeopleEditor.setReceivesMinutes(false, person: fixture.lena, meeting: fixture.meeting, store: store)
        XCTAssertFalse(store.record(for: fixture.meeting.id).receivesMinutes(fixture.lena.id))
        try MeetingPeopleEditor.setReceivesMinutes(true, person: fixture.lena, meeting: fixture.meeting, store: store)
        XCTAssertTrue(store.record(for: fixture.meeting.id).receivesMinutes(fixture.lena.id))
    }

    // MARK: Changes since sharing

    func testChangesAreLoggedOnlyAfterTheFirstShare() throws {
        let fixture = try makeMeeting()
        MeetingPeopleEditor.logChange("Before sharing", meeting: fixture.meeting, store: store)
        XCTAssertTrue(store.record(for: fixture.meeting.id).changesSinceShare.isEmpty)
        XCTAssertNil(MinutesCorrection.preface(for: store.record(for: fixture.meeting.id)))

        try store.update(fixture.meeting.id) {
            $0.shares.append(SharedMinutesEntry(channel: .mail, recipients: [], subject: "Garden club", bodyText: "Minutes"))
        }
        MeetingPeopleEditor.logChange("Omar Pike marked absent", meeting: fixture.meeting, store: store)
        let record = store.record(for: fixture.meeting.id)
        XCTAssertEqual(record.changesSinceShare, ["Omar Pike marked absent"])
        XCTAssertTrue(MinutesCorrection.apply(to: "Minutes", record: record).hasPrefix("Corrected minutes."))
    }
}
