import Foundation
import SwiftData

/// Creates the next scheduled occurrence of a repeating meeting.
@MainActor
public enum MeetingOccurrenceScheduler {
    /// Inserts the next occurrence (or returns the one already scheduled for that slot).
    @discardableResult
    public static func scheduleNext(
        after meeting: Meeting,
        recurrence: MeetingRecurrence,
        now: Date = Date(),
        context: ModelContext,
        store: MeetingPrepStore = .shared,
        calendar: Calendar = .current
    ) throws -> Meeting {
        let base = meeting.scheduledStartTime ?? meeting.createdAt
        let nextStart = recurrence.nextOccurrence(after: base, now: now, calendar: calendar)
        let (occurrence, isNew) = try insertOccurrence(of: meeting, startingAt: nextStart, now: now, context: context)
        guard isNew else { return occurrence }
        let coordinator = store.coordinatorID(for: meeting.id)
        store.update(occurrence.id) {
            $0.recurrence = recurrence
            $0.coordinatorID = coordinator
        }
        return occurrence
    }

    /// Saves a scheduled copy of `meeting` at `start` in the same series (creating the series if needed),
    /// or returns the copy already scheduled for that slot. On a failed save nothing is left changed.
    static func insertOccurrence(of meeting: Meeting, startingAt start: Date, now: Date,
                                 context: ModelContext) throws -> (occurrence: Meeting, isNew: Bool) {
        let hadSeries = meeting.seriesID != nil
        let previousName = meeting.seriesName
        let seriesID = meeting.seriesID ?? UUID()
        if !hadSeries {
            meeting.seriesID = seriesID
            meeting.seriesName = meeting.title
        }

        let all = try context.fetch(FetchDescriptor<Meeting>())
        if let existing = all.first(where: { $0.seriesID == seriesID && $0.scheduledStartTime == start && $0.id != meeting.id }) {
            return (existing, false)
        }

        let occurrence = Meeting(
            title: meeting.title,
            createdAt: now,
            scheduledStartTime: start,
            duration: meeting.duration,
            status: .scheduled,
            audioQuality: meeting.audioQuality,
            templateName: meeting.templateName,
            folder: meeting.folder
        )
        occurrence.seriesID = seriesID
        occurrence.seriesName = meeting.seriesName ?? meeting.title
        occurrence.agendaText = PlannedAgenda.planned(meeting) // never the previous meeting's derived topics
        context.insert(occurrence)
        occurrence.participants = meeting.participants
        do {
            try context.save()
        } catch {
            context.delete(occurrence)
            if !hadSeries {
                meeting.seriesID = nil
                meeting.seriesName = previousName
            }
            throw error
        }
        return (occurrence, true)
    }

    /// Generates the next occurrence for every repeating meeting whose slot has started.
    /// Safe to call repeatedly; call it on launch or when a meeting finishes.
    @discardableResult
    public static func generateDueOccurrences(
        now: Date = Date(),
        context: ModelContext,
        store: MeetingPrepStore = .shared
    ) throws -> [Meeting] {
        let ids = Set(store.repeatingMeetingIDs)
        guard !ids.isEmpty else { return [] }
        let all = try context.fetch(FetchDescriptor<Meeting>())
        var created: [Meeting] = []
        for meeting in all where ids.contains(meeting.id) {
            let start = meeting.scheduledStartTime ?? meeting.createdAt
            guard start <= now, let recurrence = store.recurrence(for: meeting.id) else { continue }
            let next = try scheduleNext(after: meeting, recurrence: recurrence, now: now, context: context, store: store)
            if !all.contains(where: { $0.id == next.id }) {
                created.append(next)
            }
        }
        return created
    }
}
