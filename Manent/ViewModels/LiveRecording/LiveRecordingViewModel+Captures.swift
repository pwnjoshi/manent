import Foundation
import SwiftData
import Observation
import OfflineEngineKit

extension LiveRecordingViewModel {
    public func openNoteDock() {
        noteCaptureTimestamp = elapsedDuration
        isNoteSheetPresented = true
    }
    
    public func saveNote(text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            isNoteSheetPresented = false
            return
        }
        isNoteSheetPresented = false
        let noteID = UUID()
        let noteItem = NoteItem(id: noteID, text: text, timestamp: noteCaptureTimestamp, isFlagged: false)
        capturedNotes.append(noteItem)
        sessionCaptures.append(LiveCaptureItem(id: noteID, kind: .note, text: trimmed, timestamp: noteCaptureTimestamp))
        
        if let meeting = meeting {
            let note = Note(id: noteID, content: text, timestamp: noteCaptureTimestamp, meeting: meeting)
            meeting.addNote(note)
            modelContext?.saveUserEdit("recording.addNote")
        }
    }
    
    public func addLiveNote(text: String) {
        noteCaptureTimestamp = elapsedDuration
        saveNote(text: text)
    }

    public func addBookmark() {
        if bookmarks.count >= 100 {
            isBookmarkLimitReached = true
            return
        }
        if let lastTime = lastBookmarkTimestamp, abs(elapsedDuration - lastTime) < 1.0 {
            return
        }
        lastBookmarkTimestamp = elapsedDuration
        let b = BookmarkItem(timestamp: elapsedDuration)
        bookmarks.append(b)
        bookmarks.sort { $0.timestamp < $1.timestamp }
        isBookmarkButtonHighlighted = true
        
        if let meeting = meeting {
            let note = Note(content: "Bookmark", timestamp: elapsedDuration, isBookmark: true, meeting: meeting)
            meeting.addNote(note)
            modelContext?.saveUserEdit("recording.addBookmark")
        }
    }

    public func resetBookmarkHighlight() {
        isBookmarkButtonHighlighted = false
    }
    
    public func switchSpeaker(to name: String) {
        activeSpeaker = Speaker(name: name)
        if !availableSpeakers.contains(where: { $0.name == name }) {
            availableSpeakers.append(SpeakerItem(name: name))
        }
    }
    
    public func clearActiveSpeaker() {
        activeSpeaker = nil
    }
    
    public func addNewSpeaker(name: String, colorHex: String = "#3B82F6") {
        let speaker = SpeakerItem(name: name, colorHex: colorHex)
        availableSpeakers.append(speaker)
        activeSpeaker = Speaker(name: name, avatarColorHex: colorHex)
    }
    
    public func attachPhoto(url: URL, originalSizeBytes: Int? = nil, caption: String = "") {
        let isCompressed = (originalSizeBytes ?? 0) > 10 * 1024 * 1024
        let photoID = UUID()
        let trimmedCaption = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        let item = PhotoAttachmentItem(id: photoID, url: url, timestamp: elapsedDuration, isCompressed: isCompressed)
        capturedPhotos.append(item)
        whiteboardPhotos.append(url)
        sessionCaptures.append(LiveCaptureItem(id: photoID, kind: .photo, text: trimmedCaption,
                                               timestamp: elapsedDuration, photoURL: url))
        if let meeting = meeting {
            let content = trimmedCaption.isEmpty ? "Whiteboard photo: \(url.lastPathComponent)" : trimmedCaption
            let note = Note(id: photoID, content: content, timestamp: elapsedDuration, imageAttachmentPath: url.path, meeting: meeting)
            meeting.addNote(note)
            modelContext?.saveUserEdit("recording.addPhoto")
        }
    }
    
    public func captureWhiteboardPhoto(data: Data, caption: String = "") {
        let filename = "whiteboard_\(UUID().uuidString).jpg"
        do {
            let directory = URL.documentsDirectory
                .appendingPathComponent("Attachments", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent(filename)
            try data.write(to: url, options: .atomic)
            attachPhoto(url: url, originalSizeBytes: data.count, caption: caption)
        } catch { errorMessage = error.localizedDescription }
    }
    
    /// Edits the text of a note, or the caption of a photo, captured in this recording.
    public func updateCapture(id: UUID, text: String) {
        guard let index = sessionCaptures.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let item = sessionCaptures[index]
        if item.kind == .note && trimmed.isEmpty { return }
        sessionCaptures[index].text = trimmed
        if let noteIndex = capturedNotes.firstIndex(where: { $0.id == id }) {
            let old = capturedNotes[noteIndex]
            capturedNotes[noteIndex] = NoteItem(id: old.id, text: trimmed, timestamp: old.timestamp, isFlagged: old.isFlagged)
        }
        if let note = meeting?.notes.first(where: { $0.id == id }) {
            if item.kind == .photo && trimmed.isEmpty, let url = item.photoURL {
                note.content = "Whiteboard photo: \(url.lastPathComponent)"
            } else {
                note.content = trimmed
            }
            modelContext?.saveUserEdit("recording.editCapture")
        }
    }

    /// Removes a note or photo captured in this recording, including the photo file.
    public func deleteCapture(id: UUID) {
        guard let item = sessionCaptures.first(where: { $0.id == id }) else { return }
        sessionCaptures.removeAll { $0.id == id }
        capturedNotes.removeAll { $0.id == id }
        if let url = item.photoURL {
            capturedPhotos.removeAll { $0.id == id }
            whiteboardPhotos.removeAll { $0 == url }
            try? FileManager.default.removeItem(at: url)
        }
        if let meeting, let note = meeting.notes.first(where: { $0.id == id }) {
            meeting.notes.removeAll { $0.id == id }
            modelContext?.delete(note)
            modelContext?.saveUserEdit("recording.deleteCapture")
        }
    }

    public func handleCameraPermissionDenied() {
        isShowingCameraPermissionAlert = true
        cameraAlertMessage = "Camera access is required to capture whiteboards."
    }
}
