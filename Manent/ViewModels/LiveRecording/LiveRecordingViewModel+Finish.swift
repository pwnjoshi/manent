import Foundation
import SwiftData
import Observation
import OfflineEngineKit

extension LiveRecordingViewModel {
    public func isDurationUnderThreshold(seconds: Double) -> Bool {
        return elapsedDuration < seconds
    }
    
    /// Recordings shorter than this rarely make useful minutes.
    public static let shortRecordingLimit: TimeInterval = 60

    /// Shows the short-recording choice (keep as a voice note, delete, keep recording) when the take is
    /// under `shortRecordingLimit`. Returns false for longer takes, which go to the normal finish confirmation.
    @discardableResult
    public func requestStop() -> Bool {
        guard isDurationUnderThreshold(seconds: Self.shortRecordingLimit) else { return false }
        isShowingShortRecordingAlert = true
        shortRecordingPrompt = Self.shortRecordingTitle(for: elapsedDuration)
        return true
    }

    /// "Only 40 Seconds Recorded".
    public static func shortRecordingTitle(for duration: TimeInterval) -> String {
        let seconds = max(1, Int(duration.rounded()))
        return seconds == 1 ? "Only 1 Second Recorded" : "Only \(seconds) Seconds Recorded"
    }
    
    public func stopSession() async throws -> URL {
        try await finishSession()
    }
    
    public func finishSession() async throws -> URL {
        if recordingState == .saveFailed || recordingState == .stoppedUnsaved {
            return try retrySave()
        }
        if let sessionTask { await sessionTask.value }
        guard let service = recordingService else {
            throw AudioRecordingError.invalidState("No audio recorder is active.")
        }

        let stopStarted = Date()
        elapsedDuration = service.currentDuration
        metricsCollector.recordElapsed(elapsedDuration)
        recordingState = .stopping
        _ = try recoveryStore.transition(meetingID: meetingId, to: .stopping, duration: elapsedDuration)
        preprocessingWorker?.cancel()
        preprocessingWorker = nil

        let url: URL
        do {
            url = try await service.stopRecording()
            pendingAudioURL = url
        } catch {
            pendingAudioURL = destinationAudioURL
            recordingState = .stoppedUnsaved
            try? recoveryStore.recordFailure(meetingID: meetingId, code: "canonical_stop_failed")
            metricsCollector.recordWriteFailure(code: "canonical_stop_failed")
            metricsCollector.recordStopLatency(Date().timeIntervalSince(stopStarted))
            syncMetrics()
            throw error
        }

        meterTask?.cancel()
        clockTask?.cancel()
        speechTask?.cancel()
        interruptionTask?.cancel()
        transcriptionService?.stopLiveTranscription()

        // The pump only waits for buffer-to-disk writes. Its inference consumer
        // was cancelled above and is deliberately not awaited.
        if let chunkPump {
            do {
                let chunks = try await chunkPump.finishAfterSourceEnds()
                preparedAudioChunkCount = chunks.count
            } catch {
                metricsCollector.recordWriteFailure(code: "rolling_chunk_finish_failed")
            }
        }
        preprocessedTranscriptChunkCount = metricsCollector.snapshot.preprocessedChunkCount

        let info: CanonicalRecordingInfo
        do {
            info = try CanonicalRecordingValidator.validate(url)
            elapsedDuration = info.duration
            metricsCollector.recordCanonicalAudio(frameCount: info.frameCount, duration: info.duration)
            _ = try recoveryStore.transition(meetingID: meetingId, to: .validated, duration: info.duration)
        } catch {
            recordingState = .stoppedUnsaved
            let code = canonicalValidationCode(for: error)
            try? recoveryStore.recordFailure(meetingID: meetingId, code: code)
            metricsCollector.recordWriteFailure(code: code)
            metricsCollector.recordStopLatency(Date().timeIntervalSince(stopStarted))
            syncMetrics()
            throw error
        }

        recordingState = .stoppedUnsaved
        do {
            try persistStoppedRecording(url, duration: info.duration)
            try markOwnershipPersistedAndClearJournal(url, duration: info.duration)
            recordingState = .saved
            metricsCollector.recordStopLatency(Date().timeIntervalSince(stopStarted))
            syncMetrics()
            metricsCollector.logSummary()
            return url
        } catch {
            recordingState = .saveFailed
            metricsCollector.recordStopLatency(Date().timeIntervalSince(stopStarted))
            syncMetrics()
            throw RecordingSaveError.persistenceFailed(error.localizedDescription)
        }
    }

    /// Retries only meeting persistence. The recorder is never restarted and
    /// the previously validated canonical URL remains intact.
    public func retrySave() throws -> URL {
        guard let url = pendingAudioURL else {
            throw AudioRecordingError.invalidState("There is no stopped recording to save.")
        }
        recordingState = .stopping
        do {
            let info = try CanonicalRecordingValidator.validate(url)
            elapsedDuration = info.duration
            metricsCollector.recordCanonicalAudio(frameCount: info.frameCount, duration: info.duration)
            _ = try recoveryStore.transition(meetingID: meetingId, to: .validated, duration: info.duration)
            try persistStoppedRecording(url, duration: info.duration)
            try markOwnershipPersistedAndClearJournal(url, duration: info.duration)
            recordingState = .saved
            syncMetrics()
            metricsCollector.logSummary()
            return url
        } catch let error as CanonicalRecordingValidationError {
            recordingState = .stoppedUnsaved
            let code = canonicalValidationCode(for: error)
            try? recoveryStore.recordFailure(meetingID: meetingId, code: code)
            metricsCollector.recordWriteFailure(code: code)
            syncMetrics()
            throw error
        } catch {
            recordingState = .saveFailed
            throw RecordingSaveError.persistenceFailed(error.localizedDescription)
        }
    }

    private func persistStoppedRecording(_ url: URL, duration: TimeInterval) throws {
        guard let meeting else { return }
        let evidence = liveTranscriptChunks.compactMap { chunk -> LiveTranscriptSegment? in
            guard chunk.isFinal, let first = chunk.segments.first, let last = chunk.segments.last,
                  first.startTime.isFinite, last.endTime.isFinite,
                  first.startTime >= 0, last.endTime > first.startTime, last.endTime <= duration else { return nil }
            return LiveTranscriptSegment(text: chunk.text, startTime: first.startTime,
                                         duration: last.endTime - first.startTime)
        }
        meeting.liveCaptionEvidenceData = evidence.isEmpty ? nil : try? JSONEncoder().encode(evidence)
        meeting.setAudioFileURL(url)
        meeting.duration = duration
        meeting.status = .processing
        meeting.analysisPhase = .ready
        if let saver = meetingSaver {
            try saver.saveRecording(meeting: meeting, audioURL: url, duration: duration)
        } else {
            try modelContext?.save()
        }
    }

    private func markOwnershipPersistedAndClearJournal(_ url: URL, duration: TimeInterval) throws {
        // Some protocol-only tests intentionally have no Meeting. Production
        // recording routes always bind one before starting and use this check.
        guard let meeting else { return }
        let expectedRelative = try recoveryStore.relativeAudioPath(for: url)
        let ownsURL = meeting.audioRelativePath == expectedRelative
            || meeting.audioFileURL?.standardizedFileURL == url.standardizedFileURL
        guard ownsURL, meeting.duration == duration, meeting.status == .processing else {
            throw RecordingSaveError.persistenceFailed("Saved recording ownership could not be verified.")
        }
        if let modelContext {
            let id = meeting.id
            var descriptor = FetchDescriptor<Meeting>(predicate: #Predicate { $0.id == id })
            descriptor.fetchLimit = 1
            guard let saved = try modelContext.fetch(descriptor).first else {
                throw RecordingSaveError.persistenceFailed("The saved meeting could not be verified.")
            }
            let savedOwnsURL = saved.audioRelativePath == expectedRelative
                || saved.audioFileURL?.standardizedFileURL == url.standardizedFileURL
            guard savedOwnsURL, saved.duration == duration, saved.status == .processing else {
                throw RecordingSaveError.persistenceFailed("Saved recording ownership could not be verified.")
            }
        }
        _ = try recoveryStore.transition(meetingID: meetingId, to: .persisted, duration: duration)
        try recoveryStore.remove(meetingID: meetingId)
    }

    private func canonicalValidationCode(for error: Error) -> String {
        switch error as? CanonicalRecordingValidationError {
        case .fileMissing: return "canonical_file_missing"
        case .unreadableAudio: return "canonical_file_unreadable"
        case .emptyAudio: return "canonical_file_empty"
        case .invalidDuration: return "canonical_duration_invalid"
        case nil: return "canonical_validation_failed"
        }
    }

    func syncMetrics() {
        recordingMetrics = metricsCollector.snapshot
    }
    
    
    public func requestDiscard() {
        isShowingDiscardAlert = true
    }
    
    public func cancelDiscard() {
        isShowingDiscardAlert = false
    }
    
    public func confirmDiscard(for targetMeeting: Meeting? = nil) {
        sessionTask?.cancel()
        meterTask?.cancel()
        clockTask?.cancel()
        speechTask?.cancel()
        interruptionTask?.cancel()
        preprocessingWorker?.cancel()
        chunkPump?.cancelAndDiscard()
        transcriptionService?.stopLiveTranscription()
        isShowingDiscardAlert = false
        recordingState = .idle
        try? recordingService?.cancelRecording()
        chunkPump = nil
        preprocessingWorker = nil
        pendingAudioURL = nil
        preparedAudioChunkCount = 0
        preprocessedTranscriptChunkCount = 0
        elapsedDuration = 0
        finalTranscriptSegments.removeAll()
        capturedNotes.removeAll()
        sessionCaptures.removeAll()
        bookmarks.removeAll()
        capturedPhotos.removeAll()
        didCompleteDismissal = true
        
        // Deleting is permanent: remove the journaled take and attached photos too.
        let fileManager = FileManager.default
        if let journal = try? recoveryStore.load(meetingID: meetingId) {
            try? recoveryStore.deleteAudioAndJournal(journal)
        } else {
            if let url = destinationAudioURL { try? fileManager.removeItem(at: url) }
            try? recoveryStore.remove(meetingID: meetingId)
        }
        for photoURL in whiteboardPhotos { try? fileManager.removeItem(at: photoURL) }
        if let audioURL = (targetMeeting ?? meeting)?.resolvedAudioFileURL { try? fileManager.removeItem(at: audioURL) }
        whiteboardPhotos.removeAll()

        let toDelete = targetMeeting ?? meeting ?? (modelContext != nil ? try? modelContext?.fetch(FetchDescriptor<Meeting>(predicate: #Predicate { $0.id == meetingId })).first : nil)
        if let m = toDelete {
            modelContext?.delete(m)
            modelContext?.saveUserEdit("recording.discard")
        }
    }
}
