import Foundation
import SwiftData
import OfflineEngineKit

/// A task proposed by offline analysis that the person has not yet accepted or dismissed.
public struct MeetingTaskSuggestion: Identifiable {
    public let id: String
    public let task: SuggestedTask
}

extension Meeting {
    public var offlineAnalysis: MeetingAnalysisCheckpoint? {
        guard let data = offlineAnalysisData else { return nil }
        return try? JSONDecoder().decode(MeetingAnalysisCheckpoint.self, from: data)
    }

    public var reviewedTaskIDs: Set<String> {
        get {
            guard let data = reviewedTaskIDsData else { return [] }
            return (try? JSONDecoder().decode(Set<String>.self, from: data)) ?? []
        }
        set { reviewedTaskIDsData = try? JSONEncoder().encode(newValue) }
    }

    public var pendingTaskSuggestions: [MeetingTaskSuggestion] {
        guard let result = offlineAnalysis else { return [] }
        var seen = reviewedTaskIDs
        return result.analysis.flatMap(\.tasks).compactMap { task in
            // Chunk overlap may produce the same task with a different quote.
            // Review identity is independent of its category/priority/evidence.
            let identity = [task.title, task.owner ?? ""].map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            }.joined(separator: "\u{0}")
            let data = Data(identity.utf8)
            let id = data.sha256Hex
            guard seen.insert(id).inserted,
                  !actionItems.contains(where: { $0.sourceSuggestionID == id }) else { return nil }
            return MeetingTaskSuggestion(id: id, task: task)
        }
    }

    @MainActor
    public func reviewTask(_ suggestion: MeetingTaskSuggestion, title: String, owner: String,
                           category: String, priority: String, dueDate: Date?,
                           accept: Bool, context: ModelContext) throws {
        guard pendingTaskSuggestions.contains(where: { $0.id == suggestion.id }) else { return }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !accept || !trimmed.isEmpty else { throw MeetingError.emptyTitle }
        guard !accept || (["Follow-up", "Research", "Create/Update", "Review/Approve", "Coordination", "Other"].contains(category)
            && (priority.isEmpty || ActionPriority(rawValue: priority) != nil)) else {
            throw OfflineError.unavailable("Choose a valid category and priority before confirming the task.")
        }
        let previousIDs = reviewedTaskIDsData
        var inserted: ActionItem?
        var newSpeaker: Speaker?
        if accept {
            let name = owner.trimmingCharacters(in: .whitespacesAndNewlines)
            let speaker: Speaker?
            if name.isEmpty { speaker = nil }
            else if let existing = participants.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) { speaker = existing }
            else if let known = MeetingPeopleEditor.knownSpeaker(named: name, context: context) { speaker = known }
            else {
                let created = Speaker(name: name)
                context.insert(created)
                newSpeaker = created
                speaker = created
            }
            let evidence = suggestion.task.evidence.map { source in
                let turn = offlineAnalysis?.turns.first { $0.id == source.turnID }
                let seconds = Int(turn?.start ?? 0)
                return String(format: "[%02d:%02d] ", seconds / 60, seconds % 60) + source.quote
            }.joined(separator: "\n")
            let item = ActionItem(title: trimmed, taskDescription: evidence,
                priority: ActionPriority(rawValue: priority) ?? .medium, dueDate: dueDate,
                assignee: speaker, meeting: self)
            item.priorityRaw = priority
            item.category = category
            item.sourceEvidence = evidence
            item.sourceSuggestionID = suggestion.id
            context.insert(item)
            addActionItem(item)
            inserted = item
        }
        var reviewed = reviewedTaskIDs
        reviewed.insert(suggestion.id)
        reviewedTaskIDs = reviewed
        do { try context.save() }
        catch {
            reviewedTaskIDsData = previousIDs
            if let inserted {
                actionItems.removeAll { $0.id == inserted.id }
                context.delete(inserted)
            }
            if let newSpeaker { context.delete(newSpeaker) }
            throw error
        }
    }
}
