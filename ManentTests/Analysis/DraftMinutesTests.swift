import XCTest
import SwiftData
import AVFoundation
import OfflineEngineKit
@testable import Manent

/// Draft minutes appear after each minutes pass while the meeting stays in processing, and the screen is kept
/// awake while a run holds the wake lock.
@MainActor
final class DraftMinutesTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!

    override func setUp() async throws {
        try await super.setUp()
        container = try ModelContainer(for: ModelContainerFactory.schema,
                                       configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        context = ModelContext(container)
    }

    override func tearDown() async throws {
        context = nil
        container = nil
        try await super.tearDown()
    }

    // MARK: Draft commits

    func testDraftsShowWhileProcessingAndTheFinalCommitCompletesTheMeeting() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let audio = try Self.silentAudio(in: root)
        let profiles = ["whisper-large", "diarization", VidurModel.fast.rawValue].map {
            ModelProfile(id: $0, name: $0, revision: "test-r1", files: [])
        }
        let models = OfflineModelStore(rootDirectory: root.appendingPathComponent("models"))
        let source = root.appendingPathComponent("model-source")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        for profile in profiles { try await models.repair(profile, fromVerifiedDirectory: source) }

        let meeting = Meeting(id: UUID(), title: "Garden club planning", status: .processing, audioFileURL: audio)
        meeting.minutesNeedFinalization = false
        context.insert(meeting)
        try context.save()
        let recorder = DraftRecorder(meeting: meeting)
        let pipeline = DraftingTestPipeline { step in recorder.record(step) }
        let coordinator = AnalysisCoordinator(context: context,
            jobs: AnalysisJobStore(fileURL: root.appendingPathComponent("jobs.json")),
            pipeline: pipeline, models: models, profilesProvider: { profiles })

        let job = try await coordinator.run(meetingID: meeting.id, languageCode: "en", model: .fast, owner: .foreground)

        XCTAssertEqual(job.state, .completed)
        XCTAssertEqual(recorder.snapshots.map(\.step), [.transcript, .tasks, .summary])
        for snapshot in recorder.snapshots {
            XCTAssertTrue(snapshot.hasSummary, "\(snapshot.step) should leave minutes to show")
            XCTAssertTrue(snapshot.hasAnalysis, "\(snapshot.step) should store the draft analysis")
            XCTAssertEqual(snapshot.status, .processing, "a draft must not mark the meeting finished")
            XCTAssertEqual(snapshot.phase, .analysis)
            XCTAssertFalse(snapshot.needsFinalization, "only the final commit asks for review")
            XCTAssertNil(snapshot.agenda, "only the final commit fills the agenda")
            XCTAssertTrue(snapshot.improving)
            XCTAssertTrue(snapshot.wakeHeld, "the run keeps the screen awake")
        }
        XCTAssertEqual(meeting.status, .completed)
        XCTAssertEqual(meeting.analysisPhase, .completed)
        XCTAssertEqual(meeting.minutesNeedFinalization, true)
        XCTAssertFalse(DraftMinutesState.isImproving(meeting))
        XCTAssertFalse(ScreenWakeLock.shared.isHeld, "the run releases the wake lock when it ends")
    }

    func testFailedRunReleasesTheWakeLockAndKeepsTheMeetingOutOfReview() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let audio = try Self.silentAudio(in: root)
        let profiles = ["whisper-large", "diarization", VidurModel.fast.rawValue].map {
            ModelProfile(id: $0, name: $0, revision: "test-r1", files: [])
        }
        let models = OfflineModelStore(rootDirectory: root.appendingPathComponent("models"))
        let source = root.appendingPathComponent("model-source")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        for profile in profiles { try await models.repair(profile, fromVerifiedDirectory: source) }

        let meeting = Meeting(id: UUID(), title: "Bake sale follow-up", status: .processing, audioFileURL: audio)
        context.insert(meeting)
        try context.save()
        let pipeline = DraftingTestPipeline(failsAfterFirstDraft: true) { _ in }
        let coordinator = AnalysisCoordinator(context: context,
            jobs: AnalysisJobStore(fileURL: root.appendingPathComponent("jobs.json")),
            pipeline: pipeline, models: models, profilesProvider: { profiles })

        do {
            _ = try await coordinator.run(meetingID: meeting.id, languageCode: "en", model: .fast, owner: .foreground)
            XCTFail("The fake pipeline fails after its first draft")
        } catch { }

        XCTAssertFalse(ScreenWakeLock.shared.isHeld)
        XCTAssertNotNil(meeting.summary, "the draft stays readable after a failure")
        XCTAssertEqual(meeting.status, .processing)
        XCTAssertEqual(meeting.analysisPhase, .failed)
        XCTAssertFalse(DraftMinutesState.isImproving(meeting), "a failed run is not improving anything")
    }

    func testRunFailsAndFreesTheClaimedJobWhenTheMeetingIsGoneAfterTheClaim() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let audio = try Self.silentAudio(in: root)
        let profiles = ["whisper-large", "diarization", VidurModel.fast.rawValue].map {
            ModelProfile(id: $0, name: $0, revision: "test-r1", files: [])
        }
        let models = OfflineModelStore(rootDirectory: root.appendingPathComponent("models"))
        let source = root.appendingPathComponent("model-source")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        for profile in profiles { try await models.repair(profile, fromVerifiedDirectory: source) }

        let meeting = Meeting(id: UUID(), title: "Library volunteer rota", status: .processing, audioFileURL: audio)
        context.insert(meeting)
        try context.save()
        let meetingID = meeting.id
        // Preparation reads the profiles once and the model check a second time, just before the job is
        // claimed; the meeting is deleted then, so the run finds it missing only after holding the lease.
        let remover = MeetingRemover(context: context, meetingID: meetingID, onCall: 2)
        let jobs = AnalysisJobStore(fileURL: root.appendingPathComponent("jobs.json"))
        let coordinator = AnalysisCoordinator(context: context, jobs: jobs,
            pipeline: DraftingTestPipeline { _ in }, models: models,
            profilesProvider: { remover.profilesRead(profiles) })

        do {
            _ = try await coordinator.run(meetingID: meetingID, languageCode: "en", model: .fast, owner: .foreground)
            XCTFail("The meeting was deleted before the run could read it")
        } catch AnalysisCoordinatorError.failed(let failure) {
            XCTAssertEqual(failure.code, .sourceUnavailable)
        }

        XCTAssertTrue(remover.removed, "the meeting must disappear after preparation for this test to mean anything")
        let stored = try await jobs.get(meetingID)
        let job = try XCTUnwrap(stored)
        XCTAssertEqual(job.state, .failed)
        XCTAssertEqual(job.failure?.code, .sourceUnavailable)
        XCTAssertNil(job.leaseID, "the lease is given up, so the job does not look busy")
        XCTAssertNil(job.owner)
        _ = try await jobs.claim(meetingID, owner: .foreground)
    }

    func testEngineErrorsMapToTheirFailureByTypeNotByWording() async throws {
        let cases: [(OfflineError, AnalysisFailureCode)] = [
            (.noSpeech, .noSpeech),
            (.tooWarm("Any wording at all"), .resourceConstrained),
            (.checkpointInvalid("Any wording at all"), .checkpointCorrupt),
            // Text that mentions memory is no longer read as a resource problem.
            (.unavailable("The memory of the last meeting is invalid"), .processingFailed)
        ]
        for (error, expected) in cases {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let audio = try Self.silentAudio(in: root)
            let profiles = ["whisper-large", "diarization", VidurModel.fast.rawValue].map {
                ModelProfile(id: $0, name: $0, revision: "test-r1", files: [])
            }
            let models = OfflineModelStore(rootDirectory: root.appendingPathComponent("models"))
            let source = root.appendingPathComponent("model-source")
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
            for profile in profiles { try await models.repair(profile, fromVerifiedDirectory: source) }
            let meeting = Meeting(id: UUID(), title: "Choir rota", status: .processing, audioFileURL: audio)
            context.insert(meeting)
            try context.save()
            let coordinator = AnalysisCoordinator(context: context,
                jobs: AnalysisJobStore(fileURL: root.appendingPathComponent("jobs.json")),
                pipeline: DraftingTestPipeline(failsAfterFirstDraft: true, injectedError: error) { _ in },
                models: models, profilesProvider: { profiles })

            do {
                _ = try await coordinator.run(meetingID: meeting.id, languageCode: "en", model: .fast, owner: .foreground)
                XCTFail("The fake pipeline fails after its first draft")
            } catch AnalysisCoordinatorError.failed(let failure) {
                XCTAssertEqual(failure.code, expected, "\(error)")
            }
        }
    }

    // MARK: Improving line

    func testImprovingOnlyWhileTheMinutesStageRunsWithADraft() {
        XCTAssertTrue(DraftMinutesState.isImproving(status: .processing, phase: .analysis, hasSummary: true))
        XCTAssertTrue(DraftMinutesState.isImproving(status: .processing, phase: .saving, hasSummary: true))
        XCTAssertFalse(DraftMinutesState.isImproving(status: .processing, phase: .analysis, hasSummary: false))
        XCTAssertFalse(DraftMinutesState.isImproving(status: .processing, phase: .transcription, hasSummary: true))
        XCTAssertFalse(DraftMinutesState.isImproving(status: .processing, phase: .paused, hasSummary: true))
        XCTAssertFalse(DraftMinutesState.isImproving(status: .processing, phase: .failed, hasSummary: true))
        XCTAssertFalse(DraftMinutesState.isImproving(status: .completed, phase: .completed, hasSummary: true))
    }

    func testACompletedMeetingIsImprovingOnlyWhileItIsReprocessed() throws {
        let meeting = Meeting(id: UUID(), title: "Choir rota", status: .completed)
        context.insert(meeting)
        meeting.analysisPhase = .completed
        let reprocessing = MinutesReprocessing()
        XCTAssertFalse(DraftMinutesState.isImproving(meeting, reprocessing: reprocessing))
        reprocessing.begin(meeting.id)
        XCTAssertFalse(DraftMinutesState.isImproving(meeting, reprocessing: reprocessing),
                       "nothing to show until there are minutes")
        meeting.summary = Summary(executiveSummary: "The choir agreed a new rota.", meeting: meeting)
        XCTAssertTrue(DraftMinutesState.isImproving(meeting, reprocessing: reprocessing))
        reprocessing.end(meeting.id)
        XCTAssertFalse(DraftMinutesState.isImproving(meeting, reprocessing: reprocessing))
    }

    // MARK: Wake lock

    func testWakeLockStaysOnUntilTheLastHoldIsReleased() {
        var applied: [Bool] = []
        let lock = ScreenWakeLock { applied.append($0) }
        let first = lock.hold()
        let second = lock.hold()
        first.release()
        XCTAssertTrue(lock.isHeld)
        XCTAssertEqual(applied.last, true)
        second.release()
        XCTAssertFalse(lock.isHeld)
        XCTAssertEqual(applied.last, false)
    }

    func testReleasingAHoldTwiceDoesNotReleaseAnotherRun() {
        var applied: [Bool] = []
        let lock = ScreenWakeLock { applied.append($0) }
        let first = lock.hold()
        let second = lock.hold()
        first.release()
        first.release()
        XCTAssertTrue(lock.isHeld)
        XCTAssertEqual(applied.last, true)
        second.release()
        XCTAssertEqual(applied.last, false)
    }

    func testAnotherScreenAllowingSleepDoesNotTurnOffARunsWake() {
        var applied: [Bool] = []
        let lock = ScreenWakeLock { applied.append($0) }
        lock.allowSleep()
        XCTAssertEqual(applied.last, false)
        let hold = lock.hold()
        lock.allowSleep()
        XCTAssertEqual(applied.last, true)
        applied.append(false) // another screen wrote false directly
        lock.reassert()
        XCTAssertEqual(applied.last, true)
        hold.release()
        let count = applied.count
        lock.reassert()
        XCTAssertEqual(applied.count, count, "reassert does nothing when no run holds the lock")
    }

    private static func silentAudio(in root: URL) throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent("audio.caf")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1_600))
        buffer.frameLength = 1_600
        buffer.floatChannelData?[0].update(repeating: 0, count: 1_600)
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
        return url
    }
}

/// Captures the meeting as each draft lands, while the run is still going.
@MainActor
private final class DraftRecorder {
    struct Snapshot {
        let step: MinutesDraftStep
        let status: MeetingStatus
        let phase: MeetingAnalysisPhase?
        let hasSummary: Bool
        let hasAnalysis: Bool
        let needsFinalization: Bool
        let agenda: String?
        let improving: Bool
        let wakeHeld: Bool
    }

    private let meeting: Meeting
    private(set) var snapshots: [Snapshot] = []

    init(meeting: Meeting) { self.meeting = meeting }

    func record(_ step: MinutesDraftStep) {
        snapshots.append(Snapshot(step: step, status: meeting.status, phase: meeting.analysisPhase,
                                  hasSummary: meeting.summary != nil, hasAnalysis: meeting.offlineAnalysisData != nil,
                                  needsFinalization: meeting.minutesNeedFinalization ?? false,
                                  agenda: meeting.agendaText, improving: DraftMinutesState.isImproving(meeting),
                                  wakeHeld: ScreenWakeLock.shared.isHeld))
    }
}

/// Deletes a meeting from inside the coordinator's profile lookup, on the given call.
private final class MeetingRemover: @unchecked Sendable {
    private let context: ModelContext
    private let meetingID: UUID
    private let onCall: Int
    private var calls = 0
    private(set) var removed = false

    init(context: ModelContext, meetingID: UUID, onCall: Int) {
        self.context = context
        self.meetingID = meetingID
        self.onCall = onCall
    }

    func profilesRead(_ profiles: [ModelProfile]) -> [ModelProfile] {
        calls += 1
        guard calls == onCall else { return profiles }
        let id = meetingID
        let descriptor = FetchDescriptor<Meeting>(predicate: #Predicate { $0.id == id })
        if let meeting = try? context.fetch(descriptor).first {
            context.delete(meeting)
            try? context.save()
            removed = true
        }
        return profiles
    }
}

/// Plays the stages and hands over drafts the way the real pipeline does, without models.
private actor DraftingTestPipeline: AnalysisPipelineRunning {
    private let failsAfterFirstDraft: Bool
    private let injectedError: OfflineError
    private let onDraft: @MainActor @Sendable (MinutesDraftStep) -> Void
    private var checkpoint: MeetingAnalysisCheckpoint?

    init(failsAfterFirstDraft: Bool = false,
         injectedError: OfflineError = .unavailable("Injected failure after the first draft"),
         onDraft: @escaping @MainActor @Sendable (MinutesDraftStep) -> Void) {
        self.failsAfterFirstDraft = failsAfterFirstDraft
        self.injectedError = injectedError
        self.onDraft = onDraft
    }

    func run(meetingID: UUID, audio: URL, meetingDate: Date, timezone: String,
             languageCode: String?, model: VidurModel, stopAfterSpeakers: Bool,
             reviewedTurns: [AnalysisTurn],
             progress: @Sendable (MeetingAnalysisStage) async -> Void) async throws -> MeetingAnalysisCheckpoint {
        try await run(meetingID: meetingID, audio: audio, meetingDate: meetingDate, timezone: timezone,
                      languageCode: languageCode, model: model, stopAfterSpeakers: stopAfterSpeakers,
                      reviewedTurns: reviewedTurns, participants: [], agenda: nil, liveCaptionEvidence: [],
                      progress: progress, draftReady: { _, _ in })
    }

    func run(meetingID: UUID, audio: URL, meetingDate: Date, timezone: String, languageCode: String?,
             model: VidurModel, stopAfterSpeakers: Bool, reviewedTurns: [AnalysisTurn],
             participants: [String], agenda: String?, liveCaptionEvidence: [AnalysisTurn],
             progress: @Sendable (MeetingAnalysisStage) async -> Void,
             draftReady: @Sendable (MeetingAnalysisCheckpoint, MinutesDraftStep) async -> Void)
        async throws -> MeetingAnalysisCheckpoint {
        let turns = [
            AnalysisTurn(id: "t1", text: "Let us pick the seed order for the spring beds.", start: 0, end: 3,
                         speaker: "S1"),
            AnalysisTurn(id: "t2", text: "I will send the seed list to everyone by Friday.", start: 3, end: 6,
                         speaker: "S2")
        ]
        await progress(.transcription)
        await progress(.speakers)
        var draft = MeetingAnalysisCheckpoint(sourceSignature: "fixture", stage: .analysis, turns: turns,
                                              speakers: [], analysis: [], analyzedChunks: 0)
        checkpoint = draft
        await progress(.analysis)
        await draftReady(draft, .transcript)
        await onDraft(.transcript)
        if failsAfterFirstDraft { throw injectedError }
        draft.chunkTurnIDs = [turns.map(\.id)]
        draft.analysis = [LocalAnalysisResult(discussion: [], decisions: [], tasks: [])]
        draft.analyzedChunks = 1
        await draftReady(draft, .tasks)
        await onDraft(.tasks)
        await draftReady(draft, .summary)
        await onDraft(.summary)
        draft.stage = .completed
        checkpoint = draft
        await progress(.completed)
        return draft
    }

    func savedCheckpoint(meetingID: UUID) async -> MeetingAnalysisCheckpoint? { checkpoint }
    func speakerWarning() async -> String? { nil }
}
