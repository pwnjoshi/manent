import Foundation

extension MeetingAnalysisPipeline {
    // MARK: - Voice enrolment

    /// Revision of the installed diarization model. Voice profiles are valid only for one revision.
    public func diarizationModelRevision() -> String? {
        (try? OfflineModelStore.profiles())?.first { $0.id == "diarization" }?.revision
    }

    /// Embeds a short enrolment recording (a person's voice sample) with the diarization embedding
    /// model. Refused while a meeting is being analyzed, so two large models never load at once.
    public func embedVoiceSample(_ audio: URL) async throws -> (embedding: [Float], modelRevision: String)? {
        guard audio.isFileURL else { throw OfflineError.unavailable("Choose a voice sample saved on this iPhone.") }
        guard !running else { return nil }
        running = true
        defer { running = false }
        try await waitForRecordingWork()
        OfflineProcessingGate.begin()
        defer { OfflineProcessingGate.end() }
        try checkConditions()
        guard let profile = try OfflineModelStore.profiles().first(where: { $0.id == "diarization" }) else {
            throw OfflineError.unavailable("Required offline model is missing from the manifest.")
        }
        let folder = try await backend.verifiedFolder(profile)
        guard let embedding = try await backend.embedVoiceSample(audio: audio, folder: folder) else { return nil }
        return (embedding, profile.revision)
    }
}
