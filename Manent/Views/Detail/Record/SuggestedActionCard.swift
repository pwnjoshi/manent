import SwiftUI
import SwiftData
import OfflineEngineKit

/// A suggested action with Accept, Dismiss and Edit. Accepting turns it into an action item and so into the minutes;
/// dismissing removes it for good.
@MainActor
struct SuggestedActionCard: View {
    let meeting: Meeting
    let suggestion: MeetingMinutesContent.Suggestion
    let contextLine: String?
    @Environment(\.modelContext) private var modelContext
    @State private var editing: MeetingTaskSuggestion?
    @State private var errorMessage: String?

    private var ownerColor: String {
        guard let owner = suggestion.owner else { return "#8E8E93" }
        return meeting.participants.first(where: { $0.name.caseInsensitiveCompare(owner) == .orderedSame })?.avatarColorHex
            ?? "#8E8E93"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // The design has no Edit button: tapping the suggestion opens it for editing.
            Button { editing = pending() } label: {
                VStack(alignment: .leading, spacing: 10) {
                    Text(suggestion.title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                    Text(contextLine ?? suggestion.category)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        if let owner = suggestion.owner {
                            RecordAvatar(initials: RecordAvatar.initials(from: owner), colorHex: ownerColor, size: 24)
                            Text(owner).font(.subheadline.weight(.medium)).foregroundStyle(.primary)
                        } else {
                            Image(systemName: "person.crop.circle.badge.questionmark")
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                            Text("No owner").font(.subheadline).foregroundStyle(.secondary)
                        }
                        if let due = suggestion.deadlineText, !due.isEmpty {
                            Text("Due \(due)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color(uiColor: .systemGray))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 3)
                                .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                        }
                        Spacer(minLength: 0)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Edit this suggested action")
            HStack(spacing: 8) {
                Button { accept() } label: {
                    Text("Accept")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .frame(minHeight: 36)
                        .background(Theme.Colors.manentAccent, in: Capsule())
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Accept suggested action \(suggestion.title)")
                Button { discard() } label: {
                    Text("Dismiss")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 18)
                        .frame(minHeight: 36)
                        .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Dismiss suggested action \(suggestion.title)")
            }
            .buttonStyle(.plain)
        }
        .recordCard()
        .sheet(item: $editing) { target in
            NavigationStack {
                SuggestedTaskEditor(meeting: meeting, suggestion: target)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel", systemImage: "xmark") { editing = nil }.labelStyle(.iconOnly)
                        }
                    }
            }
        }
        .recordErrorAlert("Could Not Update Action", message: $errorMessage)
    }

    private func pending() -> MeetingTaskSuggestion? {
        meeting.pendingTaskSuggestions.first(where: { $0.id == suggestion.id })
    }

    private func accept() {
        guard let target = pending() else { return }
        do { try MeetingRecordEditor.acceptSuggestion(target, meeting: meeting, context: modelContext) }
        catch { errorMessage = error.localizedDescription }
    }

    private func discard() {
        guard let target = pending() else { return }
        do { try MeetingRecordEditor.discardSuggestion(target, meeting: meeting, context: modelContext) }
        catch { errorMessage = error.localizedDescription }
    }
}
