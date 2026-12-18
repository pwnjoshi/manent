import XCTest
@testable import OfflineEngineKit

/// Deleting a meeting's saved analysis needs no model: these tests place the files by hand.
final class CheckpointDiscardTests: XCTestCase {
    /// The files the pipeline keeps for one meeting under a checkpoint root.
    private struct SavedWork {
        let root: URL
        let id: UUID
        var checkpoint: URL { root.appendingPathComponent(id.uuidString + ".json") }
        var preparation: URL { root.appendingPathComponent("RecordingChunkPreparation-v2/\(id.uuidString)", isDirectory: true) }
        var preAnalysis: URL { root.appendingPathComponent("RecordingPreAnalysis-v1/\(id.uuidString).json") }
        var all: [URL] { [checkpoint, preparation, preAnalysis] }

        /// Writes a checkpoint, one prepared window and a pre-analysis file, and records a reuse summary.
        func write() throws {
            let saved = MeetingAnalysisCheckpoint(sourceSignature: "synthetic", stage: .analysis,
                turns: [AnalysisTurn(id: "t1", text: "The budget sheet goes out on Monday.", start: 0, end: 2, speaker: "S1")],
                speakers: [], analysis: [], analyzedChunks: 0)
            try JSONEncoder().encode(saved).write(to: checkpoint)
            try FileManager.default.createDirectory(at: preparation, withIntermediateDirectories: true)
            try Data("{}".utf8).write(to: preparation.appendingPathComponent("chunk-0000.json"))
            try FileManager.default.createDirectory(at: preAnalysis.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try Data("{}".utf8).write(to: preAnalysis)
            TranscriptReuseRegistry.shared.record(
                TranscriptReuseSummary(totalSeconds: 30, reusedSeconds: 30, transcribedSeconds: 0), for: id)
        }
    }

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func makePipeline(root: URL) -> MeetingAnalysisPipeline {
        MeetingAnalysisPipeline(backend: NoModelBackend(), checkpointRoot: root, resourceGate: { false })
    }

    private func assertGone(_ work: SavedWork, file: StaticString = #filePath, line: UInt = #line) {
        for url in work.all {
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), url.lastPathComponent, file: file, line: line)
        }
        XCTAssertNil(TranscriptReuseRegistry.shared.summary(for: work.id), file: file, line: line)
    }

    func testDiscardRemovesOnlyThatMeetingsSavedWork() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let pipeline = makePipeline(root: root)
        let discarded = SavedWork(root: root, id: UUID()), kept = SavedWork(root: root, id: UUID())
        try discarded.write()
        try kept.write()
        let saved = await pipeline.savedCheckpoint(meetingID: discarded.id)
        XCTAssertEqual(saved?.turns.first?.id, "t1")

        try await pipeline.discardCheckpoint(meetingID: discarded.id)

        assertGone(discarded)
        let gone = await pipeline.savedCheckpoint(meetingID: discarded.id)
        XCTAssertNil(gone)
        for url in kept.all {
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), url.lastPathComponent)
        }
        XCTAssertNotNil(TranscriptReuseRegistry.shared.summary(for: kept.id))
        TranscriptReuseRegistry.shared.clear(meetingID: kept.id)
    }

    func testDiscardWithNothingSavedSucceeds() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let pipeline = makePipeline(root: root)
        let work = SavedWork(root: root, id: UUID())
        try await pipeline.discardCheckpoint(meetingID: work.id)
        try await pipeline.discardCheckpoint(meetingID: work.id)
        assertGone(work)
    }

    func testRemoveCheckpointDeletesTheSameFilesAsDiscard() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let pipeline = makePipeline(root: root)
        let work = SavedWork(root: root, id: UUID())
        try work.write()
        try await pipeline.removeCheckpoint(meetingID: work.id)
        assertGone(work)
    }

    func testDiscardAndWaitReturnsWhenNothingIsRunning() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let pipeline = makePipeline(root: root)
        let work = SavedWork(root: root, id: UUID())
        try work.write()
        try await pipeline.discardCheckpointAndWait(meetingID: work.id, timeout: 1)
        assertGone(work)
    }
}

/// A backend for tests that must never reach a model.
private struct NoModelBackend: MeetingAnalysisBackend {
    func verifiedFolder(_ profile: ModelProfile) async throws -> URL {
        throw OfflineError.unavailable("No model in this test.")
    }
    func transcribe(audio: URL, folder: URL, languageCode: String?) async throws -> [AnalysisTurn] { [] }
    func diarize(audio: URL, folder: URL) async throws -> [SpeakerSpan] { [] }
    func makeSession(folder: URL, configuration: LocalModelConfiguration) throws -> any MeetingAnalysisSession {
        throw OfflineError.unavailable("No model in this test.")
    }
}
