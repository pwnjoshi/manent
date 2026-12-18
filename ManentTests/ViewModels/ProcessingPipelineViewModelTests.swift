//
//  ProcessingPipelineViewModelTests.swift
//  ManentTests
//
//  Created by Manent Test Automation.
//

import XCTest
import Foundation
import SwiftData
import AVFoundation
import OfflineEngineKit
@testable import Manent

/// Comprehensive test suite covering Post-Recording Synthesis HUD,
/// Multi-Stage Progression (Audio Finalization -> Speech Diarization -> AI Summarization -> Action Extraction),
/// Progress Interpolation, Stage Retries, Error Fallbacks, and Completion Routing.
/// Corresponds to Feature 39.
@MainActor
final class ProcessingPipelineViewModelTests: XCTestCase {
    
    // MARK: - Test Infrastructure & Fixtures
    
    private var modelContainer: ModelContainer!
    private var context: ModelContext!
    private var sut: ProcessingPipelineViewModel!
    private var initialMeeting: Meeting!
    private var targetMeetingId: UUID!
    
    @MainActor
    override func setUp() async throws {
        try await super.setUp()
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        modelContainer = try ModelContainer(for: ModelContainerFactory.schema, configurations: [configuration])
        context = ModelContext(modelContainer)
        
        targetMeetingId = UUID()
        initialMeeting = Meeting(
            id: targetMeetingId,
            title: "Sprint Retrospective Synthesis",
            createdAt: Date(),
            scheduledStartTime: nil,
            duration: 1200,
            status: .processing,
            isFavorite: false
        )
        context.insert(initialMeeting)
        try? context.save()
        
        sut = ProcessingPipelineViewModel(meeting: initialMeeting, modelContext: context)
    }
    
    @MainActor
    override func tearDown() async throws {
        sut = nil
        initialMeeting = nil
        context = nil
        modelContainer = nil
        try await super.tearDown()
    }
    
    private func fetchMeeting(id: UUID) -> Meeting? {
        var descriptor = FetchDescriptor<Meeting>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }
    
    // MARK: - Offline pipeline driven through an injected runner

    private func preparedRunner() throws -> FakeAnalysisRunner {
        let runner = FakeAnalysisRunner()
        try sut.prepareForProduction(context: context, runner: runner)
        return runner
    }

    func testPipelineStartsIdleWithFourStages() {
        XCTAssertEqual(sut.stages.count, 4)
        XCTAssertEqual(sut.stages.map(\.iconName), ["waveform", "person.2.wave.2", "sparkles", "checklist"])
        XCTAssertEqual(sut.currentStageIndex, 0)
        XCTAssertEqual(sut.overallProgress, 0.0)
        XCTAssertEqual(sut.pipelineStatus, .idle)
        XCTAssertTrue(sut.estimatedRemainingTimeText.contains("min"))
    }

    func testStartWithoutPreparationFailsInEveryBuildConfiguration() async {
        do {
            try await sut.startPipeline()
            XCTFail("An unprepared pipeline must not run")
        } catch {
            XCTAssertEqual(sut.pipelineStatus, .idle)
        }
    }

    func testCompletedRunMarksEveryStageAndNavigatesToDetail() async throws {
        let runner = try preparedRunner()
        var reportedStages: [MeetingAnalysisStage] = []
        var navigatedID: UUID?
        sut.onOfflineStageChanged = { reportedStages.append($0) }
        sut.onNavigateToDetail = { navigatedID = $0 }

        try await sut.startPipeline()

        XCTAssertEqual(runner.runCount, 1)
        XCTAssertEqual(runner.lastStopAfterSpeakers, false)
        XCTAssertEqual(reportedStages, [.transcription, .speakers, .analysis, .completed])
        XCTAssertTrue(sut.stages.allSatisfy { $0.state == .completed })
        XCTAssertEqual(sut.overallProgress, 1.0)
        XCTAssertEqual(sut.pipelineStatus, .completed)
        XCTAssertEqual(sut.currentStep, .completed)
        XCTAssertEqual(sut.estimatedRemainingTimeText, "Complete")
        XCTAssertEqual(navigatedID, targetMeetingId)
        XCTAssertEqual(fetchMeeting(id: targetMeetingId)?.analysisState, MeetingAnalysisStage.completed.rawValue)
    }

    func testSpeakerReviewStopsAfterSpeakersWithoutNavigating() async throws {
        let runner = try preparedRunner()
        runner.stages = [.transcription, .speakers]
        var navigated = false
        sut.onNavigateToDetail = { _ in navigated = true }

        try await sut.prepareSpeakerReview()

        XCTAssertEqual(runner.lastStopAfterSpeakers, true)
        XCTAssertEqual(sut.pipelineStatus, .idle)
        XCTAssertFalse(navigated)
    }

    func testFailureShowsTheStoredFailureMessageOnTheCurrentStage() async throws {
        let runner = try preparedRunner()
        runner.stages = [.transcription, .speakers, .analysis]
        runner.error = AnalysisCoordinatorError.failed(.stable(.audioUnreadable))
        runner.failure = .stable(.audioUnreadable)

        do {
            try await sut.startPipeline()
            XCTFail("The runner error must propagate")
        } catch {}

        let expected = AnalysisFailure.stable(.audioUnreadable).message
        XCTAssertEqual(sut.pipelineStatus, .failed)
        XCTAssertEqual(sut.errorMessage, expected)
        XCTAssertEqual(sut.stages[2].state, .failed)
        XCTAssertEqual(sut.stages[2].errorMessage, expected)
        XCTAssertTrue(sut.hasError)
    }

    func testCancellationPausesAndKeepsCompletedSteps() async throws {
        let runner = try preparedRunner()
        runner.stages = [.transcription]
        runner.error = CancellationError()

        do {
            try await sut.startPipeline()
            XCTFail("Cancellation must propagate")
        } catch is CancellationError {}

        XCTAssertEqual(sut.pipelineStatus, .cancelled)
        XCTAssertTrue(sut.isCancelled)
        XCTAssertNotNil(sut.errorMessage)
    }

    func testAnalysisJobPersistsAndRejectsConcurrentClaim() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("jobs.json")
        let store = AnalysisJobStore(fileURL: url)
        let id = UUID()
        let record = AnalysisJobRecord(meetingID: id, sourceFingerprint: "digest",
            checkpointVersion: "asr-prefill-v2", requiredModels: [])
        _ = try await store.enqueue(record)
        let lease = try await store.claim(id, owner: .foreground)
        do {
            _ = try await store.claim(id, owner: .background)
            XCTFail("A second live owner must not acquire the job")
        } catch {
            XCTAssertEqual(error as? AnalysisJobStoreError, .leaseConflict)
        }
        do {
            _ = try await store.enqueue(record)
            XCTFail("Enqueue must not clear a live execution lease")
        } catch {
            XCTAssertEqual(error as? AnalysisJobStoreError, .leaseConflict)
        }
        try await store.release(lease)
        let reopened = AnalysisJobStore(fileURL: url)
        let reopenedRecord = try await reopened.get(id)
        XCTAssertEqual(reopenedRecord?.sourceFingerprint, "digest")
    }

    func testAnalysisJobRecoversStaleLeaseAndReportsCorruptJSON() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("jobs.json")
        let store = AnalysisJobStore(fileURL: url)
        let id = UUID()
        _ = try await store.enqueue(AnalysisJobRecord(meetingID: id, sourceFingerprint: "digest",
            checkpointVersion: "asr-prefill-v2", requiredModels: []))
        _ = try await store.claim(id, owner: .foreground)
        let recovered = try await store.claim(id, owner: .background, staleAfter: -1)
        XCTAssertEqual(recovered.owner, .background)
        let recoveredRecord = try await store.get(id)
        XCTAssertEqual(recoveredRecord?.attemptCount, 2)

        try Data("not-json".utf8).write(to: url, options: .atomic)
        do {
            _ = try await AnalysisJobStore(fileURL: url).all()
            XCTFail("Corruption must not be treated as an empty queue")
        } catch {
            XCTAssertEqual(error as? AnalysisJobStoreError, .corrupt)
            XCTAssertEqual(error.localizedDescription, AnalysisFailure.stable(.jobStoreCorrupt).message)
        }
    }

    func testCoordinatorPersistsStableSourceFailureWithoutPrivateText() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AnalysisJobStore(fileURL: root.appendingPathComponent("jobs.json"))
        let meeting = Meeting(id: UUID(), title: "Private board acquisition", status: .processing)
        context.insert(meeting)
        try context.save()
        let profiles = Self.emptyProfiles()
        let coordinator = AnalysisCoordinator(context: context, jobs: store,
            pipeline: CoordinatorTestPipeline(), models: OfflineModelStore(rootDirectory: root.appendingPathComponent("models")),
            profilesProvider: { profiles })
        do {
            _ = try await coordinator.prepare(meetingID: meeting.id, languageCode: "hi", model: .fast)
            XCTFail("Missing audio must fail")
        } catch { }
        let failedRecord = try await AnalysisJobStore(fileURL: root.appendingPathComponent("jobs.json")).get(meeting.id)
        let failure = try XCTUnwrap(failedRecord?.failure)
        XCTAssertEqual(failure.code, .sourceUnavailable)
        XCTAssertFalse(failure.message.contains(meeting.title))
        XCTAssertFalse(failure.message.contains(root.path))
    }

    func testCoordinatorRetryUsesTranscriptCheckpointAndCompletes() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let audio = try Self.audioFixture(in: root)
        let profiles = Self.emptyProfiles()
        let modelStore = OfflineModelStore(rootDirectory: root.appendingPathComponent("models"))
        let source = root.appendingPathComponent("model-source")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        for profile in profiles { try await modelStore.repair(profile, fromVerifiedDirectory: source) }

        let meeting = Meeting(id: UUID(), title: "Checkpoint", status: .processing, audioFileURL: audio)
        context.insert(meeting)
        try context.save()
        let jobStore = AnalysisJobStore(fileURL: root.appendingPathComponent("jobs.json"))
        let pipeline = CoordinatorTestPipeline()
        let coordinator = AnalysisCoordinator(context: context, jobs: jobStore, pipeline: pipeline,
                                               models: modelStore, profilesProvider: { profiles })
        do {
            _ = try await coordinator.run(meetingID: meeting.id, languageCode: "hi",
                                          model: .fast, owner: .foreground)
            XCTFail("The first minutes pass is injected to fail")
        } catch { }
        XCTAssertFalse(meeting.transcriptSegments.isEmpty)
        let failedJob = try await jobStore.get(meeting.id)
        XCTAssertEqual(failedJob?.state, .failed)

        let completed = try await coordinator.run(meetingID: meeting.id, languageCode: "hi",
                                                  model: .fast, owner: .foreground)
        XCTAssertEqual(completed.state, .completed)
        XCTAssertEqual(completed.attemptCount, 2)
        XCTAssertNotNil(meeting.summary)
        let transcriptionCount = await pipeline.transcriptionCount
        XCTAssertEqual(transcriptionCount, 1)
    }

    func testBackgroundLegacyQueueCompatibilityReadsExistingIDs() throws {
        let suite = "AnalysisLegacyQueueTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let id = UUID()
        defaults.set([id.uuidString, "invalid"], forKey: "Manent.pendingOfflineAnalysisIDs")
        XCTAssertEqual(OfflineAnalysisBackgroundScheduler.legacyMeetingIDs(in: defaults), [id])
    }

    private static func emptyProfiles() -> [ModelProfile] {
        ["whisper-large", "diarization", VidurModel.fast.rawValue].map {
            ModelProfile(id: $0, name: $0, revision: "test-r1", files: [])
        }
    }

    private static func audioFixture(in root: URL) throws -> URL {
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


private actor CoordinatorTestPipeline: AnalysisPipelineRunning {
    private var checkpoint: MeetingAnalysisCheckpoint?
    private var runCount = 0
    private(set) var transcriptionCount = 0

    func run(meetingID: UUID, audio: URL, meetingDate: Date, timezone: String,
             languageCode: String?, model: VidurModel, stopAfterSpeakers: Bool,
             reviewedTurns: [AnalysisTurn],
             progress: @Sendable (MeetingAnalysisStage) async -> Void) async throws -> MeetingAnalysisCheckpoint {
        runCount += 1
        let turn = AnalysisTurn(id: "turn-1", text: "A saved checkpoint sentence.", start: 0, end: 1, speaker: nil)
        if checkpoint == nil {
            transcriptionCount += 1
            await progress(.transcription)
            checkpoint = MeetingAnalysisCheckpoint(sourceSignature: "fixture", stage: .speakers,
                turns: [turn], speakers: [], analysis: [], analyzedChunks: 0)
            await progress(.speakers)
            throw OfflineError.unavailable("Injected private implementation detail")
        }
        await progress(.analysis)
        let completed = MeetingAnalysisCheckpoint(sourceSignature: "fixture", stage: .completed,
            turns: [turn], speakers: [], analysis: [], analyzedChunks: 0, chunkTurnIDs: [[turn.id]])
        checkpoint = completed
        await progress(.completed)
        return completed
    }

    func savedCheckpoint(meetingID: UUID) async -> MeetingAnalysisCheckpoint? { checkpoint }
    func speakerWarning() async -> String? { nil }
}

/// Replays offline-analysis stages without models or audio, so the view model's real path is tested.
@MainActor
private final class FakeAnalysisRunner: MeetingAnalysisRunning {
    var stages: [MeetingAnalysisStage] = [.transcription, .speakers, .analysis, .completed]
    var error: Error?
    var failure: AnalysisFailure?
    private(set) var runCount = 0
    private(set) var lastStopAfterSpeakers: Bool?
    private var record: AnalysisJobRecord?

    func run(meetingID: UUID, languageCode: String?, model: VidurModel, owner: AnalysisExecutionOwner,
             stopAfterSpeakers: Bool,
             progress: (@MainActor @Sendable (MeetingAnalysisStage) -> Void)?) async throws -> AnalysisJobRecord {
        runCount += 1
        lastStopAfterSpeakers = stopAfterSpeakers
        var job = AnalysisJobRecord(meetingID: meetingID, sourceFingerprint: "fake", checkpointVersion: "test",
                                    requiredModels: [])
        job.failure = failure
        record = job
        for stage in stages { progress?(stage) }
        if let error { throw error }
        return job
    }

    func snapshot(meetingID: UUID) async throws -> AnalysisJobRecord? { record }
}
