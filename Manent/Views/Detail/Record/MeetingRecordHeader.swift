import SwiftUI

/// Where the minutes stand: draft, finalized, kept private, or handed to Mail or the share sheet.
enum MeetingRecordStatus: Equatable {
    case draft
    case finalized
    case keptPrivate
    /// `people` is the number of distinct recipients the user addressed; 0 when only the share sheet was used.
    case shared(people: Int)
    /// Shared, then people changed; the recipients have an older version.
    case editedSinceShared

    var title: String {
        switch self {
        case .draft: return "Draft \u{00B7} Review before sharing"
        case .finalized: return "Finalized"
        case .keptPrivate: return "Kept private on this iPhone"
        case .shared(let people):
            if people == 0 { return "Shared" }
            return people == 1 ? "Shared with 1 person" : "Shared with \(people) people"
        case .editedSinceShared: return "Shared \u{00B7} Edited since"
        }
    }

    var tint: Color {
        switch self {
        case .draft: return Color.orange
        case .finalized: return Theme.Colors.manentAccent
        case .keptPrivate: return Color.secondary
        case .shared: return Theme.Colors.recordGreen
        case .editedSinceShared: return Color.orange
        }
    }
}

/// The three pages of a meeting record, in the order the segmented control shows them.
enum RecordSection: String, CaseIterable {
    case minutes = "Minutes"
    case actions = "Actions"
    case decisions = "Decisions"
}

/// Title, date line, status and series pills, People card, review banner and the Minutes / Actions / Decisions control.
struct MeetingRecordHeader: View {
    let viewModel: MeetingDetailViewModel
    @Binding var section: RecordSection
    let status: MeetingRecordStatus
    let pendingReviewCount: Int
    let actionCount: Int
    let decisionCount: Int
    let unnamedVoiceCount: Int
    /// People changes made after sharing; when > 0 the "Send Correction" banner shows.
    var correctionCount: Int = 0
    /// How many people received the older version, for the banner text.
    var outdatedRecipientCount: Int = 0
    var onSendCorrection: () -> Void = {}
    let onRename: () -> Void
    let onOpenPeople: () -> Void
    let onNameVoices: () -> Void
    let onReview: () -> Void
    let onError: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Button(action: onRename) {
                    Text(viewModel.headerTitle)
                        .font(.largeTitle.bold())
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isHeader)
                .accessibilityHint("Rename this meeting")
                if let meeting = viewModel.meeting {
                    Text(Self.metaLine(for: meeting))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 4)
            if let meeting = viewModel.meeting {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        statusPill
                        MeetingSeriesMenu(meeting: meeting, onError: onError)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        statusPill
                        MeetingSeriesMenu(meeting: meeting, onError: onError)
                    }
                }
                MeetingPeopleRow(meeting: meeting, openPeople: onOpenPeople)
                if unnamedVoiceCount > 0 { nameVoicesCard }
                if correctionCount > 0 { correctionBanner }
                if pendingReviewCount > 0 { reviewBanner }
            }
            segmentedControl
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    private var statusPill: some View {
        Text(status.title)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(status.tint)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(status.tint.opacity(0.14), in: Capsule())
            .accessibilityLabel("Status: \(status.title)")
    }

    private var reviewBanner: some View {
        RecordNoticeBanner(
            badge: "NEW",
            message: pendingReviewCount == 1 ? "1 action needs your review" : "\(pendingReviewCount) actions need your review",
            buttonTitle: "Review",
            buttonAccessibilityLabel: "Review suggested actions",
            action: onReview
        )
    }

    /// "People changed after sharing. 5 people have the old version." with Send Correction.
    private var correctionBanner: some View {
        RecordNoticeBanner(badge: "EDITED", message: correctionText, buttonTitle: "Send Correction", action: onSendCorrection)
    }

    private var correctionText: String {
        switch outdatedRecipientCount {
        case 0: return "People changed after sharing."
        case 1: return "People changed after sharing. 1 person has the old version."
        default: return "People changed after sharing. \(outdatedRecipientCount) people have the old version."
        }
    }

    private var nameVoicesCard: some View {
        Button(action: onNameVoices) {
            HStack(spacing: 14) {
                Image(systemName: "person.2.fill")
                    .font(.title3)
                    .foregroundStyle(Theme.Colors.manentAccent)
                    .frame(width: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(unnamedVoiceCount == 1 ? "Name the voice" : "Name the \(unnamedVoiceCount) voices")
                        .font(.body)
                        .foregroundStyle(Theme.Colors.manentAccent)
                    Text("So minutes show who decided what")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .recordCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    /// The system segmented control, so switching sections slides, sounds and reads like any iOS app. Counts are
    /// part of the segment title ("Actions 5").
    private var segmentedControl: some View {
        Picker("Section", selection: $section) {
            ForEach(RecordSection.allCases, id: \.self) { section in
                Text(label(for: section)).tag(section)
            }
        }
        .pickerStyle(.segmented)
        .controlSize(.large)
    }

    private func label(for section: RecordSection) -> String {
        switch section {
        case .actions: return actionCount > 0 ? "Actions \(actionCount)" : "Actions"
        case .decisions: return decisionCount > 0 ? "Decisions \(decisionCount)" : "Decisions"
        case .minutes: return section.rawValue
        }
    }

    /// "Thu, 12 Nov 2026 \u{00B7} 9:00 \u{2013} 9:45 AM \u{00B7} 45 min"
    static func metaLine(for meeting: Meeting) -> String {
        let start = meeting.scheduledStartTime ?? meeting.createdAt
        let day = start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year())
        var parts = [day]
        let startText = start.formatted(date: .omitted, time: .shortened)
        if meeting.duration >= 60 {
            let end = start.addingTimeInterval(meeting.duration)
            parts.append("\(startText) \u{2013} \(end.formatted(date: .omitted, time: .shortened))")
            parts.append("\(Int((meeting.duration / 60).rounded())) min")
        } else {
            parts.append(startText)
        }
        return parts.joined(separator: " \u{00B7} ")
    }
}

/// White "People" card with the attendance summary and an avatar stack of who was there.
@MainActor
struct MeetingPeopleRow: View {
    @Environment(\.appEnvironment) private var services
    let meeting: Meeting
    let openPeople: () -> Void

    /// "7 present · 1 on leave".
    private var summary: String {
        MeetingAttendanceBook.summary(for: meeting, record: services.records.record(for: meeting.id),
                                      sidecars: services.momSidecars, studio: services.minutesStudio)
    }

    var body: some View {
        let absentIDs = Set(meeting.absentParticipantIDs ?? [])
        let present = meeting.namedAttendees.filter { !absentIDs.contains($0.id) }
        Button(action: openPeople) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("People").font(.body.weight(.semibold)).foregroundStyle(.primary)
                    Text(summary).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                HStack(spacing: 2) {
                    ForEach(Array(present.prefix(4)), id: \.id) { person in
                        RecordAvatar(initials: person.initials, colorHex: person.avatarColorHex, size: 28)
                            .overlay(Circle().strokeBorder(Color(uiColor: .secondarySystemGroupedBackground), lineWidth: 2))
                    }
                }
                .accessibilityHidden(true)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .recordCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("People, \(summary)")
        .accessibilityHint("Open people")
    }
}

/// A tinted banner on the meeting record: a small badge, one line of text and a button on the right.
struct RecordNoticeBanner: View {
    let badge: String
    let message: String
    let buttonTitle: String
    var buttonAccessibilityLabel: String?
    let action: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles")
                .font(.title3)
                .foregroundStyle(Theme.Colors.manentAccent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(badge)
                    .font(.caption2.bold())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Theme.Colors.manentAccent, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .accessibilityHidden(true)
                Text(message)
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: action) {
                Text(buttonTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Theme.Colors.manentAccent, in: Capsule())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(buttonAccessibilityLabel ?? buttonTitle)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Theme.Colors.manentAccent.opacity(0.1), in: RoundedRectangle(cornerRadius: Spacing.Radius.card, style: .continuous))
    }
}
