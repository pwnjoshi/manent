import SwiftUI

/// Whether a meeting shows draft minutes that later minutes passes are still improving.
enum DraftMinutesState {
    /// Draft minutes exist while the meeting is still in the minutes stage. Paused, failed and finished meetings
    /// are not improving, so the line goes away with them.
    static func isImproving(status: MeetingStatus, phase: MeetingAnalysisPhase?, hasSummary: Bool) -> Bool {
        guard status == .processing, hasSummary else { return false }
        switch phase {
        case .analysis, .saving, .processing: return true
        default: return false
        }
    }

    /// Also true while Reprocess Minutes rewrites a completed meeting's minutes through drafts.
    @MainActor
    static func isImproving(_ meeting: Meeting) -> Bool {
        isImproving(meeting, reprocessing: MinutesReprocessing.shared)
    }

    @MainActor
    static func isImproving(_ meeting: Meeting, reprocessing: MinutesReprocessing) -> Bool {
        if reprocessing.contains(meeting.id), meeting.summary != nil { return true }
        return isImproving(status: meeting.status, phase: meeting.analysisPhase, hasSummary: meeting.summary != nil)
    }
}

/// "Improving minutes…" with a small spinner, shown while draft minutes are refined in place.
struct ImprovingMinutesLine: View {
    var detail: String?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ProgressView()
                .controlSize(.small)
            VStack(alignment: .leading, spacing: 2) {
                Text("Improving minutes\u{2026}")
                    .font(.subheadline.weight(.semibold))
                if let detail {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
