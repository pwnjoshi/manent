import SwiftUI
import SwiftData

/// "People" for one meeting.
///
/// Attendance and voices are kept apart: a person can attend without speaking, and a voice can be
/// named later. Unknown voices come first, then who spoke, who attended silently and who was not there.
/// Tapping a person opens `MeetingPersonScreen`; tapping a voice opens `MeetingVoiceSheet`.
@MainActor
struct MeetingPeopleScreen: View {
    let meeting: Meeting
    /// True when shown in a sheet rather than pushed, so the screen needs its own close button.
    var showsCloseButton = false
    @Environment(\.dismiss) private var dismiss
    @Environment(SettingsViewModel.self) private var settings
    @Environment(\.appEnvironment) private var services
    private var store: MeetingRecordStore { services.records }
    @State private var openVoice: MeetingVoiceRow?
    /// Pushed with `navigationDestination(item:)`: the Meetings stack is bound to a typed path,
    /// so value-based links of another type cannot be pushed onto it.
    @State private var openPerson: Speaker?
    @State private var showsAddPeople = false
    /// A reply the person chose to check, pushed to the line picker.
    @State private var openReply: MeetingVoiceChecks.AnsweredByOther?
    /// Bumped when a reply is dismissed or restored, so the list is read again from `MeetingReplyDismissals`.
    @State private var dismissalVersion = 0

    private var directory: MeetingPeopleDirectory {
        MeetingPeopleDirectory(meeting: meeting, record: store.record(for: meeting.id),
                               sidecars: services.momSidecars, studio: services.minutesStudio)
    }

    var body: some View {
        let directory = self.directory
        let allReplies = MeetingVoiceChecks.answeredByOther(in: meeting)
        let _ = dismissalVersion
        let replies = allReplies.filter { !MeetingReplyDismissals.isDismissed($0.id, meetingID: meeting.id) }
        let hiddenCount = allReplies.count - replies.count
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                header
                ForEach(replies) { reply in
                    replyBanner(reply)
                }
                if !directory.unknownVoices.isEmpty {
                    unnamedBanner(count: directory.unknownVoices.count, first: directory.unknownVoices[0])
                    PeopleSectionTitle(text: directory.unknownVoices.count == 1 ? "Unknown voice" : "Unknown voices")
                    PeopleCard {
                        ForEach(Array(directory.unknownVoices.enumerated()), id: \.element.id) { index, row in
                            if index > 0 { PeopleRowDivider() }
                            Button { openVoice = row } label: {
                                MeetingPersonRow(initials: "?", colorHex: "#8E8E93", name: row.label,
                                                 detail: voiceSummary(row, in: meeting),
                                                 trailing: "Name", trailingIsAction: true)
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("Name this voice")
                        }
                    }
                }
                group("Spoke", directory.spoke)
                group("Attended, didn\u{2019}t speak", directory.silent)
                group("Not there", directory.away)
                if meeting.namedAttendees.isEmpty && directory.unknownVoices.isEmpty {
                    Text("No one added yet. Add the people who were there, even if they did not speak.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }
                if hiddenCount > 0 {
                    // "Not Now" can be undone: a mistaken tap must not hide the suggestion for good.
                    Button(hiddenCount == 1 ? "Show 1 hidden suggestion" : "Show \(hiddenCount) hidden suggestions") {
                        MeetingReplyDismissals.restore(meetingID: meeting.id)
                        dismissalVersion += 1
                    }
                    .font(.subheadline)
                    .frame(minHeight: 44)
                    .padding(.horizontal, 4)
                }
                Text("Attendance and voices are separate: someone can be here without speaking, and a voice can be named later.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsCloseButton {
                ToolbarItem(placement: .cancellationAction) {
                    PrepCloseButton { dismiss() }
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Add People", systemImage: "plus") { showsAddPeople = true }
                    .labelStyle(.iconOnly)
            }
        }
        .navigationDestination(item: $openPerson) { person in
            MeetingPersonScreen(meeting: meeting, person: person)
        }
        .navigationDestination(item: $openReply) { reply in
            MeetingVoiceSplitScreen(meeting: meeting, row: replyRow(reply), suggestedName: reply.addressedName,
                                    initiallyTicked: reply.segmentIDs) {
                openReply = nil
            }
        }
        .sheet(item: $openVoice) { row in
            MeetingVoiceSheet(meeting: meeting, row: row)
        }
        .sheet(isPresented: $showsAddPeople) {
            MeetingAddPersonSheet(meeting: meeting)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("People")
                .font(.largeTitle.bold())
                .accessibilityAddTraits(.isHeader)
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 4)
    }

    /// "Design review · Thu 12 Nov · 45 min".
    private var subtitle: String {
        var parts = [meeting.title, meeting.createdAt.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))]
        if meeting.duration >= 30 { parts.append("\(max(1, Int((meeting.duration / 60).rounded()))) min") }
        return parts.joined(separator: " \u{00B7} ")
    }

    private func unnamedBanner(count: Int, first: MeetingVoiceRow) -> some View {
        Button { openVoice = first } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(count == 1 ? "1 voice isn\u{2019}t named yet" : "\(count) voices aren\u{2019}t named yet")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("Name it so the minutes show who said what.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Theme.Colors.manentAccent.opacity(0.09),
                        in: RoundedRectangle(cornerRadius: Spacing.Radius.card, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    /// "Iris was asked, Omar answered": the reply to someone addressed by name is credited to someone else.
    private func replyBanner(_ reply: MeetingVoiceChecks.AnsweredByOther) -> some View {
        let asked = reply.addressedName
        let answered = MeetingRecordFormatting.firstName(reply.answeredByName)
        return VStack(alignment: .leading, spacing: 12) {
            // The whole message opens the line picker, so the main action is the largest target.
            Button { openReply = reply } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "person.2.wave.2")
                        .font(.title3)
                        .foregroundStyle(.orange)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(asked) was asked, \(answered) answered")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text("Were some of \(answered)\u{2019}s lines \(asked)\u{2019}s? Listen and move the ones that are.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the lines to check")
            // Two full-size buttons with room between them, so one is not pressed for the other.
            HStack(spacing: 12) {
                Button { openReply = reply } label: {
                    Text("Check Lines").frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                Button {
                    MeetingReplyDismissals.dismiss(reply.id, meetingID: meeting.id)
                    dismissalVersion += 1
                } label: {
                    Text("Not Now").frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .tint(.secondary)
            }
            .buttonBorderShape(.capsule)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: Spacing.Radius.card, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    /// The reply as a voice row for the line picker: the answering person's lines, starting with the reply.
    private func replyRow(_ reply: MeetingVoiceChecks.AnsweredByOther) -> MeetingVoiceRow {
        let own = meeting.orderedTranscriptSegments.filter { $0.speaker?.id == reply.answeredByID }
        let start = own.firstIndex { $0.id == reply.segmentIDs.first } ?? 0
        let lines = Array(own[start...].prefix(MeetingVoiceChecks.maxReplyLines * 2))
        return MeetingVoiceRow(id: "reply-" + reply.id, label: reply.answeredByName, sampleText: lines.first?.text ?? "",
                               startTime: lines.first?.startTime ?? 0, segmentIDs: lines.map(\.id),
                               assignedPersonID: reply.answeredByID)
    }

    @ViewBuilder
    private func group(_ title: String, _ people: [MeetingPeopleDirectory.Person]) -> some View {
        if !people.isEmpty {
            PeopleSectionTitle(text: "\(title) \u{00B7} \(people.count)")
            PeopleCard {
                ForEach(Array(people.enumerated()), id: \.element.id) { index, person in
                    if index > 0 { PeopleRowDivider() }
                    Button { openPerson = person.speaker } label: {
                        personRow(person)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func personRow(_ person: MeetingPeopleDirectory.Person) -> some View {
        let record = store.record(for: meeting.id)
        let wantsMinutes = record.receivesMinutes(person.id)
        let missingEmail = wantsMinutes && person.attendance.isPresent
            && (person.speaker.email ?? "").trimmingCharacters(in: .whitespaces).isEmpty
            && person.speaker.name != settings.userProfile?.name
        return MeetingPersonRow(initials: person.speaker.initials, colorHex: person.speaker.avatarColorHex,
                                name: person.speaker.name, detail: person.detail,
                                trailing: missingEmail ? "No email" : person.talkTimeText,
                                trailingIsWarning: missingEmail)
    }
}
