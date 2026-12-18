import Foundation
import SwiftData
import Observation
import OfflineEngineKit

extension MeetingDetailViewModel {
    public func reassignSpeaker(from oldName: String, to newName: String) {
        let newSpeaker = Speaker(name: newName)
        if let context = modelContext {
            context.insert(newSpeaker)
        }
        for segment in transcriptSegments where segment.speakerName == oldName || segment.speaker?.name == oldName {
            segment.speaker = newSpeaker
            segment.isEdited = true
        }
        modelContext?.saveUserEdit("detail.renameSpeaker")
    }
    
    public func reassignSpeaker(from oldSpeaker: Speaker, to newSpeaker: Speaker) {
        for segment in transcriptSegments where segment.speaker?.id == oldSpeaker.id {
            segment.speaker = newSpeaker
            segment.isEdited = true
        }
        modelContext?.saveUserEdit("detail.reassignSpeaker")
    }
    
    public func reassignSpeaker(segment: TranscriptSegment, newSpeaker: Speaker) throws {
        guard segment.speaker?.id != newSpeaker.id else { return }
        let previous = (segment.speaker, segment.isEdited)
        segment.speaker = newSpeaker
        segment.isEdited = true
        do { try modelContext?.save() }
        catch {
            (segment.speaker, segment.isEdited) = previous
            throw error
        }
    }
    
    public func setTranscriptSegments(_ segments: [TranscriptSegment]) {
        for seg in segments {
            if seg.speaker == nil {
                seg.speaker = Speaker(name: "Speaker 1")
            }
        }
        self.transcriptSegments = segments
        self.meeting?.transcriptSegments = segments
        modelContext?.saveLogged("detail.setTranscriptSegments")
    }
}
