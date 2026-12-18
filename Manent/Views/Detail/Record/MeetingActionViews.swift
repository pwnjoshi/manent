import SwiftUI
import SwiftData
import OfflineEngineKit

/// Identifies the action being edited, or a new one when `item` is nil.
struct ActionEditTarget: Identifiable {
    let id = UUID()
    let item: ActionItem?
}

/// Context line for an action or suggestion ("For the launch checklist"), taken from the saved minutes.
enum MeetingActionContext {
    static func line(for title: String, in result: MeetingAnalysisCheckpoint?) -> String? {
        let key = MeetingEvidence.normalized(title)
        guard let action = result?.minutes?.actions.first(where: { MeetingEvidence.normalized($0.title) == key }) else {
            return nil
        }
        let topic = action.topic?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return topic.isEmpty ? nil : "For \(topic)"
    }
}

/// "Actions" segment: suggested actions that need review, then the accepted actions with a checkbox,
/// context line, owner and due date, and Add Action. All changes go through `MeetingRecordEditor`.
@MainActor
struct MeetingActionsList: View {
    let viewModel: MeetingDetailViewModel
    let onSyncReminders: () -> Void
    @Environment(\.modelContext) private var context
    @State private var target: ActionEditTarget?
    @State private var errorMessage: String?
    /// A check mark tap waiting for confirmation (see ActionCompletionConfirmation).
    @State private var completionRequest: ActionCompletionRequest?

    var body: some View {
        if let meeting = viewModel.meeting, let content = viewModel.minutesContent {
            page(meeting: meeting, content: content)
        }
    }

    private func page(meeting: Meeting, content: MeetingMinutesContent) -> some View {
        let analysis = meeting.offlineAnalysis
        return VStack(alignment: .leading, spacing: 20) {
            if !content.suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    sectionHeader("Suggested from the meeting",
                                  count: "\(content.suggestions.count) to review")
                    ForEach(content.suggestions) { suggestion in
                        SuggestedActionCard(
                            meeting: meeting,
                            suggestion: suggestion,
                            contextLine: MeetingActionContext.line(for: suggestion.title, in: analysis)
                        )
                    }
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                if !content.suggestions.isEmpty || !content.actions.isEmpty {
                    sectionHeader("Actions", count: content.actions.isEmpty ? nil : "\(content.actions.count)")
                }
                if content.actions.isEmpty && content.suggestions.isEmpty {
                    Text("No actions were found in this meeting.")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .recordCardBackground()
                }
                if !content.actions.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(content.actions.enumerated()), id: \.element.id) { entry in
                            actionRow(entry.element, meeting: meeting, analysis: analysis)
                            if entry.offset < content.actions.count - 1 {
                                Divider().padding(.leading, 52)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .recordCardBackground()
                }
                Button {
                    target = ActionEditTarget(item: nil)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "plus")
                            .font(.title3.weight(.medium))
                            .accessibilityHidden(true)
                        Text("Add Action")
                            .font(.body.weight(.medium))
                    }
                    .foregroundStyle(Theme.Colors.manentAccent)
                    .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                    .padding(.horizontal, 16)
                    .recordCardBackground()
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if !content.actions.isEmpty {
                Button(action: onSyncReminders) {
                    Label("Sync to Apple Reminders", systemImage: "arrow.triangle.2.circlepath")
                        .font(.subheadline)
                        .frame(minHeight: 44, alignment: .leading)
                }
                .padding(.horizontal, 4)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
        .sheet(item: $target) { current in
            MeetingActionEditSheet(meeting: meeting, item: current.item)
        }
        .recordErrorAlert("Could Not Update Action", message: $errorMessage)
        .confirmsActionCompletion($completionRequest, place: .meetingRecord)
    }

    /// "Actions  1": a title-3 header with the count in secondary text.
    private func sectionHeader(_ title: String, count: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.title3.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            if let count {
                Text(count).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 4)
    }

    private func ownerColor(_ name: String?, in meeting: Meeting) -> String {
        guard let name else { return "#8E8E93" }
        return meeting.participants.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame })?
            .avatarColorHex ?? "#8E8E93"
    }

    private func isDueSoon(_ action: MeetingMinutesContent.ActionLine) -> Bool {
        guard !action.isCompleted, let due = action.due else { return false }
        let calendar = Calendar.current
        return calendar.isDateInToday(due) || due < calendar.startOfDay(for: Date())
    }

    private func dueText(_ action: MeetingMinutesContent.ActionLine) -> String? {
        guard let text = action.dueText else { return nil }
        if !action.isCompleted, let due = action.due, due < Calendar.current.startOfDay(for: Date()) {
            return "Overdue \(text)"
        }
        return "Due \(text)"
    }

    private func actionRow(_ action: MeetingMinutesContent.ActionLine, meeting: Meeting,
                           analysis: MeetingAnalysisCheckpoint?) -> some View {
        let item = meeting.actionItems.first(where: { $0.id == action.id })
        let contextLine = MeetingActionContext.line(for: action.title, in: analysis)
        let due = dueText(action)
        return HStack(alignment: .top, spacing: 0) {
            Button { toggle(item) } label: {
                Image(systemName: action.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(action.isCompleted ? Theme.Colors.manentAccent : Color(uiColor: .systemGray3))
                    .frame(width: 52, height: 52)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(action.isCompleted ? "Mark \(action.title) not done" : "Mark \(action.title) done")
            Button {
                if let item { target = ActionEditTarget(item: item) }
            } label: {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(action.title)
                            .font(.body.weight(.semibold))
                            .strikethrough(action.isCompleted)
                            .foregroundStyle(action.isCompleted ? Color.secondary : Color.primary)
                            .multilineTextAlignment(.leading)
                        if let contextLine {
                            Text(contextLine).font(.footnote).foregroundStyle(.secondary)
                        }
                        HStack(spacing: 6) {
                            if action.owner != nil {
                                RecordAvatar(initials: RecordAvatar.initials(from: action.ownerName),
                                             colorHex: ownerColor(action.owner, in: meeting), size: 18)
                            }
                            HStack(spacing: 0) {
                                Text(action.ownerName)
                                if let due {
                                    Text(" \u{00B7} ")
                                    Text(due)
                                        .fontWeight(.semibold)
                                        .foregroundStyle(isDueSoon(action) ? Color.orange : Color.secondary)
                                }
                            }
                            .font(.footnote)
                        }
                        .padding(.top, 2)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .padding(.top, 6)
                        .accessibilityHidden(true)
                }
                .padding(.vertical, 12)
                .padding(.trailing, 16)
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Edit this action")
        }
    }

    /// Every check mark asks first; the confirmation then offers Undo.
    private func toggle(_ item: ActionItem?) {
        guard let item else { return }
        completionRequest = .toggle(item)
    }
}
