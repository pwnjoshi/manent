import Foundation
import SwiftData
import Observation
import AVFoundation

extension MeetingSetupViewModel {
    // MARK: - Meeting Persistence
    public func saveScheduledMeeting() throws -> Meeting {
        guard areDatesValid else {
            throw MeetingValidationError.invalidDateRange("End time must be after start time.")
        }
        
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveTitle: String
        if trimmedTitle.isEmpty {
            effectiveTitle = "Scheduled Meeting - \(startDate.formatted(date: .abbreviated, time: .shortened))"
        } else {
            effectiveTitle = trimmedTitle
        }
        
        let duration = max(0, endDate.timeIntervalSince(startDate))
        let meeting = Meeting(
            title: effectiveTitle,
            createdAt: Date(),
            scheduledStartTime: startDate,
            duration: duration,
            status: .scheduled,
            audioQuality: defaultAudioQuality,
            isFavorite: isImportant,
            templateName: selectedTemplate?.name,
            folder: selectedFolder
        )
        MeetingFollowUpLink.apply(seriesID: scheduledSeriesID, seriesName: scheduledSeriesName, previous: followsUpOn, to: meeting)
        meeting.tags = selectedTags
        meeting.participants = participants
        meeting.agendaText = effectiveAgendaForSave()
        
        if let context = modelContext {
            context.insert(meeting)
            try context.save()
        }
        finalizePreparation(for: meeting)
        
        dismissSheet()
        return meeting
    }
    
    public func quickStartMeeting() -> Meeting {
        let quickTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Quick Meeting - \(Date().formatted(date: .abbreviated, time: .shortened))"
            : title
        let meeting = Meeting(
            id: UUID(),
            title: quickTitle,
            createdAt: Date(),
            scheduledStartTime: Date(),
            duration: 0,
            status: .recording,
            audioQuality: defaultAudioQuality,
            templateName: selectedTemplate?.name,
            folder: selectedFolder
        )
        meeting.tags = selectedTags
        meeting.participants = participants
        
        if let context = modelContext {
            context.insert(meeting)
            context.saveUserEdit("setup.createMeeting")
        }
        
        let meetingId = meeting.id
        onNavigateToRecording?(meetingId)
        dismissSheet()
        return meeting
    }

    // MARK: - Audio Import
    public func isExtensionSupported(_ ext: String) -> Bool {
        let clean = ext.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
        return ["m4a", "mp3", "wav"].contains(clean)
    }

    public func setSimulatedAudioDuration(_ duration: TimeInterval) {
        self.simulatedAudioDuration = duration
    }
    
    public func importAudioFile(from url: URL) throws -> Meeting {
        let isSecurityScoped = url.startAccessingSecurityScopedResource()
        defer {
            if isSecurityScoped {
                url.stopAccessingSecurityScopedResource()
            }
        }

        let ext = url.pathExtension.lowercased()
        guard isExtensionSupported(ext) else {
            hasImportError = true
            importErrorMessage = "Unsupported format"
            throw AudioImportError.unsupportedFormat
        }
        
        guard FileManager.default.fileExists(atPath: url.path) else {
            hasImportError = true
            importErrorMessage = "Audio file not found at: \(url.path)"
            throw AudioImportError.corruptedFile
        }
        
        if shouldSimulateCorruptFile {
            hasImportError = true
            importErrorMessage = "Selected audio file is corrupt or unreadable."
            throw AudioImportError.corruptedFile
        }

        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let fileSize = attrs[.size] as? UInt64, fileSize == 0 {
            hasImportError = true
            importErrorMessage = "Audio file is empty"
            throw AudioImportError.emptyFile
        }
        
        if let simDuration = simulatedAudioDuration, simDuration <= 0 {
            hasImportError = true
            importErrorMessage = "The audio file duration is invalid or zero."
            throw AudioImportError.invalidDuration
        }
        
        // Duration retrieval using AVURLAsset or simulated
        var duration: TimeInterval = simulatedAudioDuration ?? 0.0
        if duration <= 0 {
            let asset = AVURLAsset(url: url)
            let assetDuration = CMTimeGetSeconds(asset.duration)
            if !assetDuration.isNaN && assetDuration > 0 {
                duration = assetDuration
            } else if simulatedAudioDuration != nil {
                hasImportError = true
                importErrorMessage = "The audio file duration is invalid or zero."
                throw AudioImportError.invalidDuration
            } else {
                hasImportError = true
                importErrorMessage = "The audio file could not be read. Choose another recording."
                throw AudioImportError.invalidDuration
            }
        }
        
        guard duration > 0 else {
            hasImportError = true
            importErrorMessage = "The audio file duration is invalid or zero."
            throw AudioImportError.invalidDuration
        }
        
        // Copy audio file to app sandbox directory for persistence
        let docs = URL.documentsDirectory
        let targetURL = docs.appendingPathComponent("\(UUID().uuidString).\(ext)")
        try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: url, to: targetURL)
        do {
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: targetURL.path)
        } catch {
            try? FileManager.default.removeItem(at: targetURL)
            throw error
        }
        let persistentAudioURL = targetURL
        
        let meetingTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? url.deletingPathExtension().lastPathComponent
            : title
        let recordedAt = importedRecordingDate ?? Date()
        
        let meeting = Meeting(
            title: meetingTitle,
            createdAt: recordedAt,
            scheduledStartTime: recordedAt,
            duration: duration,
            status: .processing,
            audioFileURL: persistentAudioURL,
            audioQuality: defaultAudioQuality,
            templateName: selectedTemplate?.name,
            folder: selectedFolder
        )
        meeting.seriesID = importedSeriesID
        meeting.seriesName = importedSeriesID == nil ? nil : importedSeriesName
        meeting.tags = selectedTags
        meeting.participants = participants
        
        if let context = modelContext {
            context.insert(meeting)
            do { try context.save() }
            catch {
                context.delete(meeting)
                try? FileManager.default.removeItem(at: persistentAudioURL)
                throw error
            }
        }
        
        return meeting
    }
    
    public func importAudioFile(at url: URL, title: String? = nil) async throws -> Meeting {
        let isSecurityScoped = url.startAccessingSecurityScopedResource()
        defer {
            if isSecurityScoped {
                url.stopAccessingSecurityScopedResource()
            }
        }

        if let title = title {
            self.title = title
        }
        
        let ext = url.pathExtension.lowercased()
        guard isExtensionSupported(ext) else {
            hasImportError = true
            importErrorMessage = "Unsupported format"
            throw AudioImportError.unsupportedFormat
        }
        
        guard FileManager.default.fileExists(atPath: url.path) else {
            hasImportError = true
            importErrorMessage = "Audio file not found at: \(url.path)"
            throw AudioImportError.corruptedFile
        }
        
        if shouldSimulateCorruptFile {
            hasImportError = true
            importErrorMessage = "Selected audio file is corrupt or unreadable."
            throw AudioImportError.corruptedFile
        }
        
        if let simDuration = simulatedAudioDuration, simDuration <= 0 {
            hasImportError = true
            importErrorMessage = "The audio file duration is invalid or zero."
            throw AudioImportError.invalidDuration
        }

        let meeting = try importAudioFile(from: url)
        
        if let transcriptionService = transcriptionService {
            do {
                let segments = try await transcriptionService.transcribeAudioFile(at: url)
                var domainSegments: [TranscriptSegment] = []
                for seg in segments {
                    let ts = TranscriptSegment(
                        text: seg.text,
                        startTime: seg.startTime,
                        endTime: seg.endTime,
                        confidence: seg.confidence,
                        meeting: meeting
                    )
                    meeting.addTranscriptSegment(ts)
                    domainSegments.append(ts)
                }
                meeting.transcriptSegments = domainSegments
            } catch {
                hasImportError = true
                importErrorMessage = "Selected audio file is corrupt or unreadable."
                throw AudioImportError.corruptedFile
            }
        }
        
        if transcriptionService != nil && !meeting.transcriptSegments.isEmpty {
            meeting.status = .completed
        }
        
        modelContext?.saveLogged("setup.importCompleted")
        return meeting
    }
    
    public func importAudioFile(url: URL) async throws -> Meeting {
        try await importAudioFile(at: url, title: nil)
    }
}
