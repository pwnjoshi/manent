import Foundation
import SwiftData
import Observation
import AVFoundation

extension MeetingSetupViewModel {
    // MARK: - Preparation

    /// Stable fingerprint of everything the user can edit on the Meeting details form.
    public var draftSignature: String {
        let people = participants.map { $0.id.uuidString }.sorted().joined(separator: ",")
        let parts: [String] = [
            title,
            agendaText,
            String(Int(startDate.timeIntervalSince1970)),
            String(Int(endDate.timeIntervalSince1970)),
            scheduledSeriesID?.uuidString ?? "",
            scheduledSeriesName ?? "",
            followsUpOn?.id.uuidString ?? "",
            isImportant ? "important" : "normal",
            recurrence.map { "\($0.unit.rawValue)/\($0.interval)" } ?? "never",
            coordinatorID?.uuidString ?? "",
            carryOverOpenActions ? "carry" : "nocarry",
            people
        ]
        return parts.joined(separator: "\u{1F}")
    }

    /// True when the form differs from the state captured by `captureDraftBaseline()`.
    public var hasUnsavedChanges: Bool {
        guard let baseline = baselineSignature else { return false }
        return baseline != draftSignature
    }

    public func captureDraftBaseline() {
        baselineSignature = draftSignature
    }

    /// Clears any legacy template agenda, links a follow-up draft to its source meeting, then records the baseline.
    public func prepareForEditing() {
        if baselineSignature == nil {
            if agendaText == MeetingTemplateType.general.defaultAgenda {
                agendaText = ""
            }
            if followsUpOn == nil, let source = followUpSource {
                if scheduledSeriesID == nil {
                    setFollowsUp(source)
                } else {
                    followsUpOn = source
                }
            }
            captureDraftBaseline()
        }
    }

    /// Chooses the earlier meeting this one follows up on (nil for "None").
    /// Joins that meeting's series, or starts a new one named after it. The earlier meeting is only
    /// changed when this meeting is saved.
    public func setFollowsUp(_ previous: Meeting?) {
        followsUpOn = previous
        guard let previous else {
            scheduledSeriesID = nil
            scheduledSeriesName = nil
            return
        }
        let series = MeetingFollowUpLink.series(joining: previous)
        scheduledSeriesID = series.id
        scheduledSeriesName = series.name
    }

    /// Moves the start while keeping the meeting length.
    public func setStart(_ newStart: Date) {
        let length = max(900, endDate.timeIntervalSince(startDate))
        startDate = newStart
        endDate = newStart.addingTimeInterval(length)
    }

    /// Unfinished actions of the source meeting that a follow-up can carry over.
    public var openActionsToCarry: [ActionItem] {
        guard let source = followUpSource else { return [] }
        return source.actionItems.filter { !$0.isCompleted }
    }

    /// The agenda exactly as the person wrote it. Open actions of a followed-up meeting are shown
    /// separately ("Open From Last Time") and are never written into the agenda text.
    func effectiveAgendaForSave() -> String {
        agendaText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Persists recurrence/coordinator, generates the next occurrence and writes calendar events.
    func finalizePreparation(for meeting: Meeting) {
        let chosenRecurrence = recurrence
        let chosenCoordinator = coordinatorID
        if chosenRecurrence != nil || chosenCoordinator != nil {
            prepStore.update(meeting.id) {
                $0.recurrence = chosenRecurrence
                $0.coordinatorID = chosenCoordinator
            }
        }
        var toSync: [Meeting] = [meeting]
        if let chosenRecurrence, let context = modelContext {
            if let next = try? MeetingOccurrenceScheduler.scheduleNext(after: meeting, recurrence: chosenRecurrence, context: context, store: prepStore) {
                toSync.append(next)
            }
        }
        calendarSyncMessage = nil
        guard calendarService.isConnected else { return }
        for item in toSync {
            do {
                let existing = prepStore.record(for: item.id).calendarEventID
                let identifier = try calendarService.upsertEvent(for: item, existingIdentifier: existing)
                prepStore.update(item.id) { $0.calendarEventID = identifier }
            } catch {
                calendarSyncMessage = "The meeting was saved but could not be added to Apple Calendar."
            }
        }
    }
}
