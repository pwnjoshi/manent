import Foundation
import SwiftData
import Observation
import AVFoundation

extension MeetingSetupViewModel {
    // MARK: - Templates
    /// Picks a built-in template. It names the meeting but never fills in an agenda:
    /// agenda points are always written by the person scheduling the meeting.
    public func selectTemplate(_ templateType: MeetingTemplateType) {
        selectedTemplate = templateType
        title = templateType.name
    }
    
    /// Picks a template from the list. Built-in templates only set the title; a template the user
    /// created themselves also brings its own sections.
    public func selectTemplate(_ template: MeetingTemplate) {
        title = template.name
        if let match = MeetingTemplateType.allCases.first(where: { $0.name == template.name }) {
            selectedTemplate = match
        } else {
            agendaText = template.defaultAgenda
        }
    }
    
    public func applyTemplate(_ templateType: MeetingTemplateType) {
        selectTemplate(templateType)
    }
    
    /// Asks first when switching would replace a title the user typed themselves.
    public func attemptTemplateSwitch(to templateType: MeetingTemplateType) {
        let typedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let isTemplateTitle = MeetingTemplateType.allCases.contains { $0.name == typedTitle }
        if !typedTitle.isEmpty && !isTemplateTitle {
            pendingTemplateSwitch = templateType
            isShowingTemplateOverwriteConfirmation = true
        } else {
            selectTemplate(templateType)
        }
    }
    
    public func attemptTemplateSwitch(to template: MeetingTemplate) {
        if let match = MeetingTemplateType.allCases.first(where: { $0.name == template.name }) {
            attemptTemplateSwitch(to: match)
        } else {
            selectTemplate(template)
        }
    }
    
    public func confirmTemplateSwitch() {
        if let templateType = pendingTemplateSwitch {
            selectTemplate(templateType)
            pendingTemplateSwitch = nil
        }
        isShowingTemplateOverwriteConfirmation = false
    }
    
    public func cancelTemplateSwitch() {
        pendingTemplateSwitch = nil
        isShowingTemplateOverwriteConfirmation = false
    }
    
    public func applyCustomTemplate(title: String, sections: [String]) {
        if sections.isEmpty {
            selectTemplate(.general)
            return
        }
        self.title = title
        self.agendaText = sections.joined(separator: "\n")
    }
    
    public func applyCustomTemplate(named name: String) {
        if let custom = availableTemplates.first(where: { $0.name == name }) {
            self.title = custom.name
            self.agendaText = custom.defaultAgenda
        } else {
            selectTemplate(.general)
        }
    }
    
    
    public func resetTemplateSelection() {
        selectedTemplate = .general
    }
    
    // MARK: - Participants
    @discardableResult
    public func addParticipant(name: String, email: String? = nil, role: String? = nil) -> Bool {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return false }
        
        if let email = email, !email.isEmpty {
            if let existingIndex = participants.firstIndex(where: {
                $0.email?.localizedCaseInsensitiveCompare(email) == .orderedSame
            }) {
                participants[existingIndex].name = trimmedName
                if let role = role, !role.isEmpty {
                    participants[existingIndex].role = role
                }
                return true
            }
        }
        
        guard participants.count < 50 else {
            return false
        }
        
        let colors = ["#3B82F6", "#10B981", "#8B5CF6", "#F59E0B", "#EF4444"]
        let colorHex = colors[participants.count % colors.count]
        let speaker = Speaker(
            name: trimmedName,
            email: email,
            role: role,
            avatarColorHex: colorHex
        )
        participants.append(speaker)
        return true
    }
    
    public func addParticipant(_ speaker: Speaker) {
        guard participants.count < 50 else { return }
        guard !participants.contains(where: {
            $0.id == speaker.id || ($0.email != nil && speaker.email != nil && $0.email?.lowercased() == speaker.email?.lowercased())
        }) else { return }
        participants.append(speaker)
    }
    
    public func removeParticipant(id: UUID) {
        participants.removeAll { $0.id == id }
    }
    
    public func removeParticipant(at index: Int) {
        if participants.indices.contains(index) {
            participants.remove(at: index)
        }
    }
    
    public func removeParticipant(_ speaker: Speaker) {
        participants.removeAll { $0.id == speaker.id }
    }
    
    public func updateParticipantRole(id: UUID, newRole: String) {
        if let idx = participants.firstIndex(where: { $0.id == id }) {
            participants[idx].role = newRole
        }
    }
    
    // MARK: - Folders & Tags
    public func selectFolder(_ folder: Folder?) {
        selectedFolder = folder
    }
    
    
    public func detachFolder(for meeting: Meeting) {
        meeting.folder = nil
        modelContext?.saveUserEdit("setup.detachFolder")
    }
    
    public func addTag(_ tag: Tag) {
        if !selectedTags.contains(where: { $0.id == tag.id }) {
            selectedTags.append(tag)
        }
    }
    
    public func removeTag(_ tag: Tag) {
        selectedTags.removeAll { $0.id == tag.id }
    }
    
    
    @discardableResult
    public func createTag(name: String, colorHex: String) -> Tag {
        if let existing = selectedTags.first(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
            return existing
        }
        let tag = Tag(name: name, colorHex: colorHex)
        if let context = modelContext {
            context.insert(tag)
            context.saveUserEdit("setup.createTag")
        }
        selectedTags.append(tag)
        return tag
    }
}
