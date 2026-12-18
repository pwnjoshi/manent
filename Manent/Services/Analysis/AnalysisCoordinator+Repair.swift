import Foundation
import SwiftData
import OfflineEngineKit

/// The one-time launch repair of minutes that earlier prompt versions let an example leak into.
extension AnalysisCoordinator {
    /// True when the one-time prompt-example repair has not run yet.
    public static var needsPromptExampleRepair: Bool {
        !UserDefaults.standard.bool(forKey: promptExampleRepairKey)
    }
    private static let promptExampleRepairKey = PersistenceKeys.promptExampleRepair

    /// Earlier prompt versions let the model copy an example decision ("The Pune vendor is
    /// engaged") into real minutes. Re-sanitizes each saved chunk result against its own
    /// transcript and refreshes the minutes text of meetings where something was removed.
    ///
    /// Runs at most once: the flag is set before any work, so a failure can never turn into
    /// a crash on every launch. Only stored text changes; no summary object is deleted or
    /// created, and a meeting's review, finalized or shared state is left as it is.
    public func repairPromptExampleLeaks() {
        guard Self.needsPromptExampleRepair else { return }
        UserDefaults.standard.set(true, forKey: Self.promptExampleRepairKey)
        guard let meetings = try? context.fetch(FetchDescriptor<Meeting>()) else { return }
        func itemCount(_ result: LocalAnalysisResult) -> Int {
            result.discussion.count + result.decisions.count + result.tasks.count + result.openIssues.count
        }
        var changedAny = false
        for meeting in meetings where !meeting.isDeleted {
            guard let data = meeting.offlineAnalysisData,
                  var checkpoint = try? JSONDecoder().decode(MeetingAnalysisCheckpoint.self, from: data),
                  checkpoint.stage == .completed else { continue }
            let byID = Dictionary(checkpoint.turns.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var changed = false
            for index in checkpoint.analysis.indices {
                var chunk = checkpoint.turns
                if let plan = checkpoint.chunkTurnIDs, index < plan.count {
                    let planned = plan[index].compactMap { byID[$0] }
                    if !planned.isEmpty { chunk = planned }
                }
                let clean = checkpoint.analysis[index].sanitized(against: chunk)
                if itemCount(clean) != itemCount(checkpoint.analysis[index]) {
                    checkpoint.analysis[index] = clean
                    changed = true
                }
            }
            guard changed else { continue }
            let previousDerivedAgenda = PlannedAgenda.derivedAgenda(meeting)
            checkpoint.minutes = nil
            let fields = minutesFields(checkpoint, for: meeting)
            guard let encoded = try? JSONEncoder().encode(fields.reduced.checkpoint) else { continue }
            meeting.offlineAnalysisData = encoded
            if let summary = meeting.summary, !summary.isDeleted, summary.modelContext != nil {
                summary.executiveSummary = fields.overview
                summary.keyPoints = fields.points
                summary.keyDecisions = fields.decisions
            }
            // An agenda the minutes filled in is refreshed; an agenda the person wrote is kept.
            let currentAgenda = PlannedAgenda.normalized(meeting.agendaText ?? "")
            if let previousDerivedAgenda, PlannedAgenda.normalized(previousDerivedAgenda) == currentAgenda,
               !fields.topicAgenda.isEmpty {
                meeting.agendaText = fields.topicAgenda
            }
            changedAny = true
        }
        if changedAny { context.saveLogged("analysis.minutesFields") }
    }
}
