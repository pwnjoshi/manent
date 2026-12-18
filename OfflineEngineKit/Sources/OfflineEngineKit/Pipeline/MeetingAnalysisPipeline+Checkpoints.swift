import Foundation

extension MeetingAnalysisPipeline {
    // MARK: - Checkpoint, prepared-window and pre-analysis files

    func checkpointURL(_ id: UUID) throws -> URL {
        let root = try checkpointRoot ?? OfflineModelStore.privateDirectory("MeetingCheckpoints")
        return root.appendingPathComponent(id.uuidString + ".json")
    }

    func preparationDirectory(meetingID: UUID) throws -> URL {
        // v2: chunks written before the decoder prefill fix are ignored.
        // Those checkpoints could cover a recording with no recognized speech.
        let base = try checkpointRoot?.appendingPathComponent("RecordingChunkPreparation-v2", isDirectory: true)
            ?? OfflineModelStore.privateDirectory("RecordingChunkPreparation-v2")
        return base.appendingPathComponent(meetingID.uuidString, isDirectory: true)
    }

    func preAnalysisURL(meetingID: UUID) throws -> URL {
        let base = try checkpointRoot?.appendingPathComponent("RecordingPreAnalysis-v1", isDirectory: true)
            ?? OfflineModelStore.privateDirectory("RecordingPreAnalysis-v1")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent(meetingID.uuidString + ".json")
    }

    func loadPreAnalysis(meetingID: UUID, contextKey: String) -> PreAnalysisStore? {
        guard let url = try? preAnalysisURL(meetingID: meetingID),
              let data = try? Data(contentsOf: url),
              let store = try? JSONDecoder().decode(PreAnalysisStore.self, from: data),
              store.contextKey == contextKey else { return nil }
        return store
    }

    func savePreAnalysis(_ store: PreAnalysisStore, meetingID: UUID) throws {
        try JSONEncoder().encode(store).write(to: try preAnalysisURL(meetingID: meetingID),
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func removePreAnalysis(meetingID: UUID) {
        if let url = try? preAnalysisURL(meetingID: meetingID), FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    func preparationURL(meetingID: UUID, sequence: Int) throws -> URL {
        let root = try preparationDirectory(meetingID: meetingID)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root.appendingPathComponent(String(format: "chunk-%04d.json", sequence))
    }

    func preparedWindows(meetingID: UUID) throws -> [PreparedRecordingChunk] {
        let root = try preparationDirectory(meetingID: meetingID)
        guard FileManager.default.fileExists(atPath: root.path) else { return [] }
        let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        var windows: [PreparedRecordingChunk] = []
        for file in files {
            // A window that cannot be decoded is simply a gap that gets retranscribed.
            if let data = try? Data(contentsOf: file),
               let window = try? JSONDecoder().decode(PreparedRecordingChunk.self, from: data),
               window.decodeVersion == Self.checkpointFormatVersion { windows.append(window) }
        }
        return windows.sorted { $0.sequence < $1.sequence }
    }

    // MARK: - Reading and deleting a meeting's saved work

    /// The saved progress of a meeting's analysis, or nil when there is none or it cannot be read.
    public func savedCheckpoint(meetingID: UUID) -> MeetingAnalysisCheckpoint? {
        guard let url = try? checkpointURL(meetingID),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(MeetingAnalysisCheckpoint.self, from: data)
    }

    /// Deletes everything saved for a meeting: its checkpoint, its prepared recording windows, its recording-time
    /// pre-analysis and its language memory. A run in progress for the same meeting stops at its next save instead of
    /// writing the checkpoint back. Never touches the recording itself.
    public func discardCheckpoint(meetingID: UUID) throws {
        if activeMeetingID == meetingID { discardActiveCheckpoint = true }
        try removeSavedWork(meetingID: meetingID)
        languageMemories[meetingID] = nil
    }

    /// `discardCheckpoint`, then waits for any run or recording-time work on the meeting to stop and deletes again,
    /// so a save that was already in flight cannot leave a file behind. Throws when the work does not stop in time.
    public func discardCheckpointAndWait(meetingID: UUID, timeout: TimeInterval = 30) async throws {
        discardedPreparationMeetingIDs.insert(meetingID)
        try discardCheckpoint(meetingID: meetingID)
        let deadline = Date().addingTimeInterval(timeout)
        while activeMeetingID == meetingID || preAnalyzing || preparingChunks.contains(where: { $0.hasPrefix(meetingID.uuidString + "-") }) {
            guard Date() < deadline else {
                throw OfflineError.unavailable("Analysis is still stopping. Retry deletion after processing has stopped.")
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        // An in-flight save may have completed while cancellation propagated.
        try discardCheckpoint(meetingID: meetingID)
    }

    /// Deletes a meeting's saved analysis files. Refused while any analysis is running.
    public func removeCheckpoint(meetingID: UUID) throws {
        guard !running else { throw OfflineError.unavailable("Wait for the current analysis to finish or pause it first.") }
        try removeSavedWork(meetingID: meetingID)
    }

    /// Removes the checkpoint file, the prepared-window folder and the pre-analysis file, and forgets the meeting's
    /// transcript-reuse summary.
    private func removeSavedWork(meetingID: UUID) throws {
        let url = try checkpointURL(meetingID)
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        let preparation = try preparationDirectory(meetingID: meetingID)
        if FileManager.default.fileExists(atPath: preparation.path) { try FileManager.default.removeItem(at: preparation) }
        removePreAnalysis(meetingID: meetingID)
        TranscriptReuseRegistry.shared.clear(meetingID: meetingID)
    }
}
